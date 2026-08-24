import Foundation

// Claude names a project directory after the session's working directory with
// every "/" replaced by "-": /Users/me/orders-service → -Users-me-orders-service.
//
// The encoding is lossy in one direction only. Encoding is what Claude itself
// does and is exact; decoding is a guess, because a path component that already
// contains a dash is indistinguishable from a separator — `-Users-me-orders-service`
// reads back as /Users/me/orders/service. Half of this machine's project dirs
// have a hyphen in the last component, so this is the common case, not an edge.
//
// Newer Claude Code builds also normalize dot-prefixed components in worktree
// paths (`/.claude/` becomes `--claude-`), so even re-encoding a decoded cwd is
// no longer guaranteed to recover the directory name. Session discovery must
// retain the exact transcript path it observed; this decoder is only a display
// placeholder until deepScan reads the authoritative cwd from the transcript.
//
// This lived hand-written in six places, four encoding and two decoding. One
// home makes the asymmetry above statable in exactly one comment instead of
// none.
// nonisolated: the target defaults to MainActor isolation, and every caller
// here is a background pass (rebuildShallow, the chart's scan body).
nonisolated enum ClaudeProjectPath {
    // cwd → project directory name. Exact.
    static func encode(_ cwd: String) -> String {
        cwd.replacingOccurrences(of: "/", with: "-")
    }

    // Project directory name → best-effort cwd. Lossy on hyphens (see above).
    // Prefer SessionIndexEntry.cwd whenever an entry is at hand; this is for
    // the discovery pass, which meets the directory before it meets the entry.
    static func decode(_ directoryName: String) -> String {
        "/" + directoryName.split(separator: "-").joined(separator: "/")
    }

    // The transcript of one session under a projects root.
    static func transcript(sessionId: String, cwd: String, in root: URL) -> URL {
        root
            .appending(path: encode(cwd), directoryHint: .isDirectory)
            .appending(path: "\(sessionId).jsonl")
    }
}
