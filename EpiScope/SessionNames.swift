import Foundation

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
