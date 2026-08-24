import Foundation

// Remcode drives Claude through the SDK, whose transcript only says
// `entrypoint: sdk-cli`. That value is shared with unrelated automation, so it
// is not sufficient provenance for an app deep link. Remcode's own catalog is
// authoritative for persisted sessions; a newly-created/ephemeral session can
// appear only in the append-only agent log, so inspect a bounded tail as the
// short-lived fallback. One shared snapshot serves table icons and app routes.
nonisolated enum RemcodeSessionCatalog {
    private final class Snapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var expiresAt = Date.distantPast
        private var sessionIds: Set<String> = []

        func contains(_ sessionId: String, reload: () -> Set<String>) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if Date() >= expiresAt {
                sessionIds = reload()
                // One table repaint can ask about every visible row. Share one
                // bounded scan, while still noticing newly spawned tasks soon.
                expiresAt = Date().addingTimeInterval(10)
            }
            return sessionIds.contains(sessionId)
        }
    }

    private static let snapshot = Snapshot()

    private static var defaultSessionRoots: [URL] {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return ["rem-code", "rem-agent-py"].map {
            support.appending(path: $0, directoryHint: .isDirectory)
                .appending(path: ".sessions", directoryHint: .isDirectory)
        }
    }

    private static var defaultLogURLs: [URL] {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return [
            support.appending(path: "rem-code/rem-code.log"),
            support.appending(path: "rem-agent-py/rem-agent-py.log"),
        ]
    }

    static func contains(
        sessionId: String,
        sessionRoots: [URL]? = nil,
        logURLs: [URL]? = nil
    ) -> Bool {
        guard SessionID.isValid(sessionId) else { return false }
        if sessionRoots == nil, logURLs == nil {
            return snapshot.contains(sessionId) {
                loadSessionIds(sessionRoots: defaultSessionRoots, logURLs: defaultLogURLs)
            }
        }
        return loadSessionIds(
            sessionRoots: sessionRoots ?? defaultSessionRoots,
            logURLs: logURLs ?? defaultLogURLs).contains(sessionId)
    }

    private static func loadSessionIds(sessionRoots: [URL], logURLs: [URL]) -> Set<String> {
        let fm = FileManager.default
        let suffixes = [".meta.json", ".jsonl", ".pending.jsonl", ".interrupted.json"]
        var ids: Set<String> = []
        for root in sessionRoots {
            guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { continue }
            for name in names {
                guard let suffix = suffixes.first(where: { name.hasSuffix($0) }) else { continue }
                let id = String(name.dropLast(suffix.count))
                if SessionID.isValid(id) { ids.insert(id) }
            }
        }

        for url in logURLs {
            guard let tail = logTail(url) else { continue }
            for line in tail.split(separator: 0x0A) {
                guard let marker = line.range(of: Data("] spawning claude (".utf8)),
                      let open = line[..<marker.lowerBound].lastIndex(of: 0x5B)
                else { continue }
                let start = line.index(after: open)
                let id = String(decoding: line[start..<marker.lowerBound], as: UTF8.self)
                if SessionID.isValid(id) { ids.insert(id) }
            }
        }
        return ids
    }

    private static func logTail(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        // Recent sessions that have not reached the durable catalog yet are
        // necessarily near the end. Keep route resolution bounded even when
        // Remcode's verbose stream log grows into hundreds of megabytes.
        let window: UInt64 = 8 * 1024 * 1024
        try? handle.seek(toOffset: size > window ? size - window : 0)
        return try? handle.readToEnd()
    }

    // Small targeted helper retained for tests and diagnostics where loading a
    // synthetic log as a complete catalog would obscure the exact signature.
    static func logContainsSpawn(_ url: URL, sessionId: String) -> Bool {
        guard SessionID.isValid(sessionId), let tail = logTail(url) else { return false }
        let marker = Data(("[" + sessionId + "] spawning claude (").utf8)
        return tail.range(of: marker) != nil
    }
}

// Session ids come out of files other tools write — ~/.claude/sessions/<pid>.json,
// transcript filenames — and we then use them as path components
// (~/.claude/state/sig-<id>, which we also delete) and as arguments of a shell
// command we put on the clipboard. Real ids are uuids, with a local_ prefix in
// the Claude desktop store, so anything carrying a separator or a quote is a
// forgery rather than a session and gets dropped before it can name a file.
nonisolated enum SessionID {
    static func isValid(_ sid: String) -> Bool {
        guard !sid.isEmpty, sid.count <= 128 else { return false }
        return sid.utf8.allSatisfy { c in
            (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A)
                || (c >= 0x61 && c <= 0x7A) || c == 0x2D || c == 0x5F || c == 0x2E
        }
    }
}

nonisolated struct SessionInfo: Decodable, Equatable {
    let pid: Int
    let sessionId: String
    let cwd: String

    // status / waitingFor / updatedAt are only written by the regular
    // `cli` entrypoint. SDK-CLI sessions (--permission-prompt-tool stdio)
    // omit them entirely, and the monitor synthesises them from the
    // session jsonl tail.
    var status: String?
    var waitingFor: String?
    var updatedAt: Int64?
    // Epoch-ms when `status` last changed — used to time how long a session
    // has been busy ("thinking" elapsed).
    var statusUpdatedAt: Int64?
    var entrypoint: String?
    // Technical runtime label from ~/.claude/sessions/<pid>.json (e.g. a
    // worktree slug). Claude sets the terminal tab title to it, so it is useful
    // for disambiguating several sessions sharing one cwd in Ghostty, but it is
    // not a user-facing task description.
    var name: String?

    // Ctrl-B parks a session: the conversation moves into a background job that
    // gets a session id — and a transcript — of its own, while the foreground
    // record stays behind pointing at it. The two are matched on the *job* id,
    // which is what both fields carry: `parkedJobId` on the session that was
    // parked, `jobId` on the job that took it over. Neither is a session id.
    var jobId: String?
    var parkedJobId: String?

    // User-opened overlays (currently `/btw`) temporarily publish
    // `waiting / dialog open` even though the main turn keeps running. They are
    // not permission/question requests and must not enter the attention path.
    var isEphemeralDialogOpen: Bool {
        status == "waiting" && waitingFor == "dialog open"
    }
    var isWaiting: Bool { status == "waiting" && !isEphemeralDialogOpen }
    var attentionStatus: String? { isEphemeralDialogOpen ? nil : status }
    var isSdkCli: Bool { entrypoint == "sdk-cli" }

    var folderName: String {
        URL(fileURLWithPath: cwd).lastPathComponent
    }

    // Exact for regular CLI sessions; updatedAt is the provider fallback for
    // Codex and SDK-driven sessions that do not publish statusUpdatedAt.
    var statusChangedAtDate: Date? {
        guard let ms = statusUpdatedAt ?? updatedAt else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
    }
}

// Process ownership discovered by TerminalTracker. Unlike SessionInfo this
// carries the pid/cwd join plus the minimal rollout lifecycle that Codex does
// not publish anywhere else. A Codex Desktop helper can own several of these
// records at once — one per open task, all sharing the same pid.
nonisolated struct TrackedLiveProcess: Equatable, Sendable {
    let pid: Int
    let sessionId: String
    let cwd: String
    let provider: SessionProvider
    let status: String?
    let statusUpdatedAt: Int64?
    let rolloutPath: String?
}
