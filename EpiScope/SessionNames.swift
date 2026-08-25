import Foundation
import Darwin

// User-owned aliases are deliberately separate from provider transcripts.
// Claude and Codex use different mutable metadata formats, and external source
// snapshots may be read-only or temporarily unavailable. A local map keyed by
// the globally unique session id gives every provider identical behaviour and
// survives reindexing.
@MainActor
final class SessionNameStore {
    static let shared = SessionNameStore()

    private(set) var names: [String: String] = [:]
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask).first!
            let directory = base.appending(path: "EpiScope", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            self.fileURL = directory.appending(path: "session-names.json")
        }
        load()
    }

    func name(for sessionId: String) -> String? { names[sessionId] }

    @discardableResult
    func setName(_ raw: String?, for sessionId: String) -> String? {
        guard SessionID.isValid(sessionId) else { return names[sessionId] }
        let value = raw.flatMap(Self.normalized)
        if let value {
            names[sessionId] = value
        } else {
            names.removeValue(forKey: sessionId)
        }
        save()
        return value
    }

    // Inline fields are single-line, but pasted text can still contain tabs or
    // newlines. Store what the table can faithfully show and cap pathological
    // input without imposing a short UI-oriented title limit.
    nonisolated static func normalized(_ raw: String) -> String? {
        let oneLine = raw.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !oneLine.isEmpty else { return nil }
        return String(oneLine.prefix(240))
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode([String: String].self, from: data)
        else { return }
        names = stored.reduce(into: [:]) { result, pair in
            guard SessionID.isValid(pair.key), let value = Self.normalized(pair.value) else { return }
            result[pair.key] = value
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(names) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// Writes the provider-owned title, so the rename is visible in Claude/Codex
// themselves rather than existing only as an EpiScope presentation override.
// Active JSONL files are opened with O_APPEND and written in one syscall: a
// seek-then-write FileHandle can overwrite bytes appended by the agent between
// those two operations.
nonisolated enum NativeSessionNameWriter {
    enum RenameError: LocalizedError {
        case emptyName
        case unsupported
        case missingSession
        case unsafePath
        case invalidMetadata
        case writeFailed(String, Int32)

        var errorDescription: String? {
            switch self {
            case .emptyName:
                return "Enter a non-empty session name."
            case .unsupported:
                return "This session source does not support native renaming."
            case .missingSession:
                return "The original session file is no longer available."
            case .unsafePath:
                return "EpiScope refused to write outside the provider's session directory."
            case .invalidMetadata:
                return "The provider's session metadata is not valid JSON."
            case .writeFailed(let path, let code):
                let reason = String(cString: strerror(code))
                return "Could not update \(URL(fileURLWithPath: path).lastPathComponent): \(reason)."
            }
        }
    }

    static func canRename(_ entry: SessionIndexEntry) -> Bool {
        guard !entry.isExternalSource, !entry.isRemcodeSession else { return false }
        return true
    }

    @discardableResult
    static func rename(_ raw: String, entry: SessionIndexEntry) throws -> String {
        guard canRename(entry) else { throw RenameError.unsupported }
        guard let name = SessionNameStore.normalized(raw) else { throw RenameError.emptyName }

        switch entry.provider {
        case .claude:
            guard let transcript = SessionIndexer.transcriptURL(for: entry) else {
                throw RenameError.missingSession
            }
            try appendClaudeTitle(
                name, sessionId: entry.sessionId, transcript: transcript,
                root: SessionProvider.claude.watchRoot)
        case .codex:
            let root = SessionProvider.codex.watchRoot.deletingLastPathComponent()
            try appendCodexTitle(
                name, sessionId: entry.sessionId,
                catalog: root.appendingPathComponent("session_index.jsonl"), root: root)
            // The catalog is provider-owned persistence, but a running Codex
            // Desktop keeps its task list in memory. Ask its local IPC router
            // to refetch that list so the native UI sees the rename now.
            CodexDesktopNotifier.invalidateTaskList(codexRoot: root)
        case .claudeDesktop:
            guard let audit = SessionIndexer.transcriptURL(for: entry) else {
                throw RenameError.missingSession
            }
            let meta = audit.deletingLastPathComponent().appendingPathExtension("json")
            try updateClaudeDesktopTitle(
                name, sessionId: entry.sessionId, metadata: meta,
                root: SessionProvider.claudeDesktop.watchRoot)
        }
        return name
    }

    static func appendClaudeTitle(
        _ name: String, sessionId: String, transcript: URL, root: URL
    ) throws {
        guard transcript.lastPathComponent == "\(sessionId).jsonl" else {
            throw RenameError.unsafePath
        }
        let target = try validated(transcript, inside: root)
        let record: [String: Any] = [
            "type": "custom-title",
            "customTitle": name,
            "sessionId": sessionId,
        ]
        try appendJSON(record, to: target, create: false)
    }

    static func appendCodexTitle(
        _ name: String, sessionId: String, catalog: URL, root: URL
    ) throws {
        guard catalog.lastPathComponent == "session_index.jsonl" else {
            throw RenameError.unsafePath
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let record: [String: Any] = [
            "id": sessionId,
            "thread_name": name,
            "updated_at": formatter.string(from: Date()),
        ]
        try appendJSON(record, to: try validated(catalog, inside: root), create: true)
    }

    static func updateClaudeDesktopTitle(
        _ name: String, sessionId: String, metadata: URL, root: URL
    ) throws {
        guard metadata.lastPathComponent == "\(sessionId).json" else {
            throw RenameError.unsafePath
        }
        let target = try validated(metadata, inside: root)
        guard let data = try? Data(contentsOf: target),
              var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["sessionId"] as? String == sessionId
        else { throw RenameError.invalidMetadata }
        object["title"] = name
        let updated = try JSONSerialization.data(
            withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        do {
            try updated.write(to: target, options: .atomic)
        } catch {
            throw RenameError.writeFailed(target.path, errno)
        }
    }

    private static func validated(_ url: URL, inside root: URL) throws -> URL {
        let safeRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
        let target = url.resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(safeRoot + "/") else { throw RenameError.unsafePath }
        return target
    }

    private static func appendJSON(
        _ object: [String: Any], to url: URL, create: Bool
    ) throws {
        var data = try JSONSerialization.data(
            withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        // Native titles are capped at 240 characters, so the whole record fits
        // comfortably in one write and cannot interleave with an agent append.
        guard data.count < 4_096 else { throw RenameError.invalidMetadata }
        var flags = O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW
        if create { flags |= O_CREAT }
        let descriptor = open(url.path, flags, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw RenameError.writeFailed(url.path, errno) }
        defer { close(descriptor) }
        let written = data.withUnsafeBytes { bytes in
            Darwin.write(descriptor, bytes.baseAddress, bytes.count)
        }
        guard written == data.count else { throw RenameError.writeFailed(url.path, errno) }
        if fsync(descriptor) != 0 { throw RenameError.writeFailed(url.path, errno) }
    }
}

// Codex Desktop's cross-window router uses a four-byte little-endian length
// followed by one JSON object. This is deliberately a best-effort notification:
// the provider-owned catalog above remains authoritative if Codex is closed or
// a future Desktop build changes its IPC protocol.
nonisolated enum CodexDesktopNotifier {
    static func taskListInvalidationFrame() -> Data? {
        let message: [String: Any] = [
            "type": "broadcast",
            "method": "query-cache-invalidate",
            "sourceClientId": "episcope",
            "version": 0,
            "params": ["queryKey": ["tasks"]],
        ]
        guard let payload = try? JSONSerialization.data(
            withJSONObject: message, options: [.sortedKeys, .withoutEscapingSlashes]),
              payload.count <= Int(UInt32.max)
        else { return nil }
        var length = UInt32(payload.count).littleEndian
        var frame = withUnsafeBytes(of: &length) { Data($0) }
        frame.append(payload)
        return frame
    }

    static func invalidateTaskList(codexRoot: URL) {
        let socketURL = codexRoot.appendingPathComponent("ipc/ipc.sock")
        guard isSecureSocket(socketURL) else { return }
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        var noSignal: Int32 = 1
        guard setsockopt(
            descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal,
            socklen_t(MemoryLayout<Int32>.size)) == 0
        else { return }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = socketURL.path.utf8CString
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.count <= capacity else { return }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            destination.initializeMemory(as: UInt8.self, repeating: 0)
            path.withUnsafeBytes { source in
                destination.copyBytes(from: source.prefix(path.count))
            }
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(
                    descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0, let frame = taskListInvalidationFrame() else { return }
        _ = frame.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return 0 }
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(
                    descriptor, base.advanced(by: sent), bytes.count - sent)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                sent += count
            }
            return sent
        }
    }

    private static func isSecureSocket(_ socket: URL) -> Bool {
        var directoryInfo = stat()
        var socketInfo = stat()
        let directory = socket.deletingLastPathComponent().path
        guard lstat(directory, &directoryInfo) == 0,
              lstat(socket.path, &socketInfo) == 0,
              directoryInfo.st_uid == geteuid(), socketInfo.st_uid == geteuid(),
              directoryInfo.st_mode & S_IFMT == S_IFDIR,
              socketInfo.st_mode & S_IFMT == S_IFSOCK,
              directoryInfo.st_mode & 0o022 == 0
        else { return false }
        return true
    }
}
