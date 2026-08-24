import XCTest
@testable import EpiScope

final class AgentHooksTests: XCTestCase {
    private var sourceRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func canonical(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    func testMigrationReplacesOnlyLegacyEpiScopeHandlersAndIsIdempotent() throws {
        let foreignCommand = "/usr/local/bin/my-hook"
        let original: [String: Any] = [
            "theme": "dark",
            "hooks": [
                "PostToolUse": [[
                    "matcher": ".*",
                    "hooks": [
                        ["type": "command", "command": "~/.claude/hooks/tab-state.sh thinking",
                         "async": true],
                        ["type": "command", "command": foreignCommand],
                    ],
                ]],
                "Stop": [[
                    "matcher": "",
                    "hooks": [["type": "command",
                               "command": "~/.claude/hooks/tab-state.sh done"]],
                ]],
                "Notification": [[
                    "matcher": "idle_prompt",
                    "hooks": [["type": "command", "command": "/usr/local/bin/notify"]],
                ]],
            ],
            "statusLine": ["type": "command", "command": "/usr/local/bin/my-status"],
        ]

        let migrated = ClaudeHooks.migratedSettings(original)
        let hooks = try XCTUnwrap(migrated["hooks"] as? [String: Any])
        let commands = hooks.values.flatMap { value -> [String] in
            let groups = value as? [[String: Any]] ?? []
            return groups.flatMap { group in
                (group["hooks"] as? [[String: Any]] ?? []).compactMap {
                    $0["command"] as? String
                }
            }
        }
        XCTAssertTrue(commands.contains(foreignCommand))
        XCTAssertTrue(commands.contains("/usr/local/bin/notify"))
        XCTAssertFalse(commands.contains { $0.contains("/tab-state.sh ") })
        XCTAssertEqual(Set(commands.filter { $0.hasPrefix(ClaudeHooks.stateCommand) }),
                       Set(ClaudeHooks.specs.map(\.command)))
        XCTAssertEqual((migrated["statusLine"] as? [String: Any])?["command"] as? String,
                       "/usr/local/bin/my-status")
        XCTAssertEqual(migrated["theme"] as? String, "dark")
        XCTAssertEqual(try canonical(migrated),
                       try canonical(ClaudeHooks.migratedSettings(migrated)))
    }

    func testMigrationAddsManagedStatusLineOnlyWhenMissing() {
        let migrated = ClaudeHooks.migratedSettings([:])
        XCTAssertEqual((migrated["statusLine"] as? [String: Any])?["command"] as? String,
                       ClaudeHooks.statusLineCommand)
    }

    func testCodexMigrationPreservesForeignHooksAndIsIdempotent() throws {
        let foreign = "'/Users/me/.vibe-island/bin/bridge' --source codex"
        let original: [String: Any] = [
            "description": "user hooks",
            "hooks": [
                "PermissionRequest": [[
                    "hooks": [["type": "command", "command": foreign, "timeout": 7200]],
                ]],
                "Stop": [[
                    "hooks": [["type": "command", "command": "/usr/local/bin/stop"]],
                ]],
            ],
        ]

        let migrated = CodexHooks.migratedSettings(original)
        let hooks = try XCTUnwrap(migrated["hooks"] as? [String: Any])
        let commands = hooks.values.flatMap { value -> [String] in
            (value as? [[String: Any]] ?? []).flatMap { group in
                (group["hooks"] as? [[String: Any]] ?? []).compactMap {
                    $0["command"] as? String
                }
            }
        }
        XCTAssertTrue(commands.contains(foreign))
        XCTAssertTrue(commands.contains("/usr/local/bin/stop"))
        XCTAssertEqual(Set(commands.filter { $0.hasPrefix(CodexHooks.stateCommand) }),
                       Set(CodexHooks.specs.map(\.command)))
        XCTAssertEqual(migrated["description"] as? String, "user hooks")
        XCTAssertEqual(try canonical(migrated),
                       try canonical(CodexHooks.migratedSettings(migrated)))

        // A user can add another trusted group after EpiScope's. A later app
        // launch must not move that group to a different trust index.
        var withLaterHook = migrated
        var laterHooks = try XCTUnwrap(withLaterHook["hooks"] as? [String: Any])
        var stopGroups = try XCTUnwrap(laterHooks["Stop"] as? [[String: Any]])
        stopGroups.append([
            "hooks": [["type": "command", "command": "/usr/local/bin/later"]],
        ])
        laterHooks["Stop"] = stopGroups
        withLaterHook["hooks"] = laterHooks
        XCTAssertEqual(try canonical(withLaterHook),
                       try canonical(CodexHooks.migratedSettings(withLaterHook)))
    }

    func testCodexDisabledFeatureParsingIsSectionScoped() {
        XCTAssertTrue(CodexHooks.hooksDisabled(in: "[features]\nhooks = false\n"))
        XCTAssertTrue(CodexHooks.hooksDisabled(
            in: "allow_managed_hooks_only = true\n[features]\nhooks = true\n"))
        XCTAssertFalse(CodexHooks.hooksDisabled(
            in: "[other]\nhooks = false\n[features]\nhooks = true\n"))
    }

    func testStateScriptPublishesAtomicallyAndDoesNotFollowSignalSymlink() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let victim = directory.appendingPathComponent("victim")
        let signal = directory.appendingPathComponent("sig-test-session")
        try Data("keep".utf8).write(to: victim)
        try FileManager.default.createSymbolicLink(at: signal, withDestinationURL: victim)

        let script = sourceRoot.appendingPathComponent("EpiScope/episcope-state.sh")
        _ = try runScript(script, arguments: ["error", "--state-dir", directory.path],
                          input: #"{"session_id":"test-session"}"#)

        XCTAssertEqual(try String(contentsOf: victim, encoding: .utf8), "keep")
        XCTAssertEqual(try String(contentsOf: signal, encoding: .utf8), "error\n")
        let type = try FileManager.default.attributesOfItem(atPath: signal.path)[.type]
            as? FileAttributeType
        XCTAssertEqual(type, .typeRegular)

        _ = try runScript(script, arguments: ["idle", "--state-dir", directory.path],
                          input: #"{"session_id":"test-session"}"#)
        XCTAssertFalse(FileManager.default.fileExists(atPath: signal.path))
    }

    func testStateScriptRejectsInvalidSessionId() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = sourceRoot.appendingPathComponent("EpiScope/episcope-state.sh")
        _ = try runScript(script, arguments: ["done", "--state-dir", directory.path],
                          input: #"{"session_id":"../../escape"}"#)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testThinkingSignalStartsFreshAttentionCycle() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let attended = directory.appendingPathComponent("attended-test-session")
        try Data().write(to: attended)
        let script = sourceRoot.appendingPathComponent("EpiScope/episcope-state.sh")

        _ = try runScript(script, arguments: ["thinking", "--state-dir", directory.path],
                          input: #"{"session_id":"test-session"}"#)

        XCTAssertFalse(FileManager.default.fileExists(atPath: attended.path))
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent(
            "sig-test-session"), encoding: .utf8), "thinking\n")
    }

    func testStatusLineStoresLimitsAndPreservesThemWhenPayloadOmitsRates() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = sourceRoot.appendingPathComponent("EpiScope/episcope-statusline.sh")
        let payload = #"{"workspace":{"current_dir":"/tmp/project"},"model":{"display_name":"Opus"},"rate_limits":{"five_hour":{"used_percentage":12,"resets_at":1800000000},"seven_day":{"used_percentage":34,"resets_at":1800003600}}}"#
        let output = try runScript(
            script, arguments: ["--state-dir", directory.path], input: payload)
        XCTAssertEqual(output, "project  ·  Opus  ·  5h 12% 7d 34%")

        let file = directory.appendingPathComponent("cc-rate-limits.json")
        let before = try Data(contentsOf: file)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: before) as? [String: Any])
        XCTAssertEqual(object["five_hour"] as? Int, 12)
        XCTAssertEqual(object["seven_day"] as? Int, 34)

        _ = try runScript(script, arguments: ["--state-dir", directory.path],
                          input: #"{"model":{"display_name":"Opus"}}"#)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testReducerUnderstandsHookErrorAndFallbackOutcome() {
        XCTAssertEqual(TerminalTracker.reducedHookState(
            signal: "error", status: "idle", turnErrored: false,
            located: true, attended: false), "error")
        XCTAssertEqual(TerminalTracker.reducedHookState(
            signal: "error", status: "idle", turnErrored: false,
            located: true, attended: true), "error_attended")
        XCTAssertEqual(TerminalTracker.reducedHookState(
            signal: "thinking", status: "idle", turnErrored: true,
            located: false, attended: false), "error")
        XCTAssertEqual(TerminalTracker.reducedHookState(
            signal: "done", status: "", turnErrored: false,
            located: false, attended: false), "done")
        XCTAssertEqual(TerminalTracker.reducedCodexState(
            signal: "thinking", status: "busy", turnErrored: true,
            attended: false), "error")
        XCTAssertEqual(TerminalTracker.reducedCodexState(
            signal: "needs_permission", status: "waiting", turnErrored: true,
            attended: false), "needs_permission")
    }

    private func runScript(_ url: URL, arguments: [String], input: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [url.path] + arguments
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        let error = String(data: stderr.fileHandleForReading.readDataToEndOfFile(),
                           encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, error)
        return String(data: stdout.fileHandleForReading.readDataToEndOfFile(),
                      encoding: .utf8) ?? ""
    }
}

final class SessionControlTests: XCTestCase {
    func testProviderNameInUnrelatedArgumentDoesNotValidateProcess() {
        XCTAssertFalse(SessionControl.commandRuns(
            arguments: ["/usr/bin/python3", "/tmp/codex", "--serve"],
            executablePath: "/usr/bin/python3", provider: .codex))
        XCTAssertFalse(SessionControl.commandRuns(
            arguments: ["/usr/local/bin/node", "server.js", "/tmp/claude"],
            executablePath: "/usr/local/bin/node", provider: .claude))
        XCTAssertFalse(SessionControl.commandRuns(
            arguments: ["/tmp/codex", "resume", "abc"],
            executablePath: "/usr/bin/python3", provider: .codex))
    }

    func testNativeAndSupportedNodeEntrypointsValidate() {
        XCTAssertTrue(SessionControl.commandRuns(
            arguments: ["/opt/homebrew/bin/codex", "resume", "abc"],
            executablePath: "/opt/homebrew/bin/codex", provider: .codex))
        XCTAssertTrue(SessionControl.commandRuns(
            arguments: ["/opt/homebrew/bin/node", "/Users/me/.local/bin/claude", "--resume"],
            executablePath: "/opt/homebrew/bin/node", provider: .claude))
    }

    func testVersionNamedClaudeExecutableRequiresTrustedLauncherTarget() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appendingPathComponent("2.1.223")
        let launcher = root.appendingPathComponent("claude")
        try Data([0]).write(to: executable)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try FileManager.default.createSymbolicLink(
            at: launcher, withDestinationURL: executable)

        XCTAssertTrue(SessionControl.commandRuns(
            arguments: ["claude"], executablePath: executable.path,
            provider: .claude, claudeLauncherPaths: [launcher.path]))
        XCTAssertFalse(SessionControl.commandRuns(
            arguments: ["claude"], executablePath: root.appendingPathComponent("unrelated").path,
            provider: .claude, claudeLauncherPaths: [launcher.path]))
        XCTAssertFalse(SessionControl.commandRuns(
            arguments: ["unrelated"], executablePath: executable.path,
            provider: .claude, claudeLauncherPaths: [launcher.path]))
    }
}

final class SessionIndexParsingTests: XCTestCase {
    func testFullSearchResultsAreSortedNewestFirstWithSessionFallback() {
        let old = MessageHit(
            sessionId: "old", provider: .claude, role: "user",
            timestamp: Date(timeIntervalSince1970: 100), marked: "old", locator: "old")
        let undatedRecent = MessageHit(
            sessionId: "recent", provider: .codex, role: "assistant",
            timestamp: nil, marked: "recent", locator: "recent")
        let newest = MessageHit(
            sessionId: "newest", provider: .claudeDesktop, role: "user",
            timestamp: Date(timeIntervalSince1970: 300), marked: "newest", locator: "newest")

        let sorted = SearchViewController.sortedByRecency(
            [old, undatedRecent, newest],
            fallbackActivity: ["recent": Date(timeIntervalSince1970: 200)])

        XCTAssertEqual(sorted.map(\.sessionId), ["newest", "recent", "old"])
    }

    func testClaudeWorktreeUsesObservedTranscriptPath() {
        let sessionId = "1f0c3a44-2b57-4d61-9e08-7c5a2d9b4e13"
        let observed = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects")
            .appendingPathComponent(
                "-Users-me-projects-quotes-bridge--claude-worktrees-retry-budget-review")
            .appendingPathComponent("\(sessionId).jsonl")
        let entry = SessionIndexEntry(
            sessionId: sessionId,
            cwd: "/Users/me/projects/quotes-bridge/.claude/worktrees/retry-budget-review",
            provider: .claude,
            title: nil, name: nil, model: nil,
            transcriptPath: observed.path,
            userMessageCount: 0, lastGitBranch: nil,
            fileModified: .distantPast, fileSize: 1)

        XCTAssertEqual(SessionIndexer.transcriptURL(for: entry)?.path, observed.path)
        XCTAssertEqual(
            SessionIndexer.transcriptURL(
                provider: .claude, sessionId: sessionId, cwd: entry.cwd,
                transcriptPath: observed.path)?.path,
            observed.path)
    }

    func testUnparsedStubIsNotAFullCacheHit() {
        let mtime = Date(timeIntervalSince1970: 1_786_955_457)
        var entry = SessionIndexEntry(
            sessionId: "stub", cwd: "/tmp/project", provider: .claude,
            title: nil, name: nil, model: nil,
            userMessageCount: 0, lastGitBranch: nil,
            fileModified: mtime, fileSize: 1_370_664, lastParsedSize: 0)

        XCTAssertFalse(SessionIndexer.isFullyCached(
            entry, mtime: mtime, size: entry.fileSize))
        entry.lastParsedSize = entry.fileSize
        XCTAssertTrue(SessionIndexer.isFullyCached(
            entry, mtime: mtime, size: entry.fileSize))
    }

    func testClearRequiresTheExactAttachmentShape() throws {
        let real = Data(#"{"type":"attachment","attachment":{"type":"hook_success","hookEvent":"SessionStart","hookName":"SessionStart:clear"}}"#.utf8)
        let nested = Data(#"{"type":"user","toolUseResult":{"hookName":"SessionStart:clear"}}"#.utf8)
        let quoted = Data(#"{"type":"user","message":{"content":"{\"hookName\":\"SessionStart:clear\"}"}}"#.utf8)
        XCTAssertTrue(SessionIndexer.isClearStartRecord(real))
        XCTAssertFalse(SessionIndexer.isClearStartRecord(nested))
        XCTAssertFalse(SessionIndexer.isClearStartRecord(quoted))
    }

    func testPromptPreviewRejectsUnknownMachineEnvelope() {
        let wrapper = Data(#"{"type":"user","userType":"external","message":{"content":"<future-provider-wrapper>machine text</future-provider-wrapper>"}}"#.utf8)
        let typed = Data(#"{"type":"user","userType":"external","promptSource":"typed","message":{"content":"  Fix the totals row\nplease  "}}"#.utf8)
        XCTAssertNil(SessionIndexer.promptPreview(in: wrapper))
        XCTAssertEqual(SessionIndexer.promptPreview(in: typed), "Fix the totals row please")
    }

    func testHeadUuidPastFormer256KBoundaryIsFound() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let prelude = #"{"type":"attachment","attachment":{"content":""#
            + String(repeating: "x", count: 300_000) + #""}}"# + "\n"
        let user = #"{"type":"user","uuid":"head-uuid","message":{"content":"hello"}}"# + "\n"
        try Data((prelude + user).utf8).write(to: url)
        XCTAssertEqual(SessionIndexer.readHeadUuid(at: url.path), "head-uuid")
    }

    func testForkUsageIncludesMessagesAndPatchLines() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let records = [
            #"{"type":"assistant","uuid":"a1","requestId":"r1","message":{"usage":{"input_tokens":10,"cache_creation_input_tokens":2,"cache_read_input_tokens":3,"output_tokens":4}}}"#,
            #"{"type":"user","uuid":"u1","message":{"content":"hello"}}"#,
            #"{"type":"user","uuid":"p1","toolUseResult":{"type":"update","structuredPatch":[{"lines":["+one","-two"," same"]}]}}"#,
        ].joined(separator: "\n") + "\n"
        try Data(records.utf8).write(to: url)

        let usage = SessionIndexer.forkUsage(at: url.path)
        XCTAssertEqual(usage["a:r1"]?.input, 10)
        XCTAssertEqual(usage["a:r1"]?.turns, 1)
        XCTAssertEqual(usage["u:u1"]?.userMessages, 1)
        XCTAssertEqual(usage["u:p1"]?.linesAdded, 1)
        XCTAssertEqual(usage["u:p1"]?.linesRemoved, 1)
    }

    func testForkUsageDoesNotCountToolResultAsHumanMessage() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let record = #"{"type":"user","uuid":"tool-result","message":{"content":[{"type":"tool_result","tool_use_id":"call-1","content":"ok"}]}}"# + "\n"
        try Data(record.utf8).write(to: url)

        XCTAssertNil(SessionIndexer.forkUsage(at: url.path)["u:tool-result"])
    }

    func testDeepScanCollectsForkUsageInThePrimaryPass() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let records = [
            #"{"type":"user","uuid":"u1","message":{"content":"hello"}}"#,
            #"{"type":"assistant","uuid":"a1","requestId":"r1","message":{"model":"claude-opus-4-1","usage":{"input_tokens":10,"output_tokens":4}}}"#,
            #"{"type":"user","uuid":"p1","toolUseResult":{"type":"update","structuredPatch":[{"lines":["+one","-two"]}]}}"#,
        ].joined(separator: "\n") + "\n"
        try Data(records.utf8).write(to: url)
        let entry = SessionIndexEntry(
            sessionId: "scan", cwd: "/tmp/project", provider: .claude,
            title: nil, name: nil, model: nil, userMessageCount: 0,
            lastGitBranch: nil, fileModified: .distantPast,
            fileSize: Int64(records.utf8.count), lastParsedSize: 0)

        let result = try XCTUnwrap(SessionIndexer.deepScanWithForkUsage(
            entry: entry, fileURL: url))

        XCTAssertEqual(result.entry.inputTokens, 10)
        XCTAssertEqual(result.forkUsage["a:r1"]?.input, 10)
        XCTAssertEqual(result.forkUsage["u:u1"]?.userMessages, 1)
        XCTAssertEqual(result.forkUsage["u:p1"]?.linesAdded, 1)
        XCTAssertEqual(result.forkUsage["u:p1"]?.linesRemoved, 1)
    }

    func testIncrementalDeepScanDoesNotExposePartialForkUsage() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let prefix = #"{"type":"user","uuid":"u1","message":{"content":"hello"}}"# + "\n"
        let suffix = #"{"type":"assistant","uuid":"a1","requestId":"r1","message":{"model":"claude-opus-4-1","usage":{"input_tokens":10,"output_tokens":4}}}"# + "\n"
        let records = prefix + suffix
        try Data(records.utf8).write(to: url)
        let entry = SessionIndexEntry(
            sessionId: "scan", cwd: "/tmp/project", provider: .claude,
            title: nil, name: nil, model: nil, userMessageCount: 1,
            lastGitBranch: nil, fileModified: .distantPast,
            fileSize: Int64(records.utf8.count),
            lastParsedSize: Int64(prefix.utf8.count))

        let result = try XCTUnwrap(SessionIndexer.deepScanWithForkUsage(
            entry: entry, fileURL: url))

        XCTAssertEqual(result.entry.inputTokens, 10)
        XCTAssertTrue(result.forkUsage.isEmpty)
    }

    func testOldInheritedUsageDecodesWithoutNewCounters() throws {
        let old = Data(#"{"familyKey":"a,b","from":"a","input":1,"cacheCreation":2,"cacheRead":3,"output":4,"turns":1}"#.utf8)
        let usage = try JSONDecoder().decode(InheritedUsage.self, from: old)
        XCTAssertEqual(usage.userMessages ?? 0, 0)
        XCTAssertEqual(usage.linesAdded ?? 0, 0)
        XCTAssertEqual(usage.linesRemoved ?? 0, 0)
    }

    func testOldIndexKeepsRealCodexRowsVisibleWhileRebuilding() throws {
        let conversation = SessionIndexEntry(
            sessionId: "conversation", cwd: "/tmp/project", provider: .codex,
            title: nil, name: nil, model: "openai-gpt-5", inputTokens: 1,
            userMessageCount: 1, lastGitBranch: nil,
            fileModified: .distantPast, fileSize: 10)
        let metadata = SessionIndexEntry(
            sessionId: "metadata", cwd: "/tmp/project", provider: .codex,
            title: nil, name: nil, model: nil, userMessageCount: 0,
            lastGitBranch: nil, fileModified: .distantPast, fileSize: 10)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let data = try encoder.encode(
            SessionIndex(version: 22, entries: [conversation, metadata]))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let decoded = try decoder.decode(SessionIndex.self, from: data)
        let loaded = SessionIndexer.prepareLoadedIndex(decoded)

        XCTAssertEqual(loaded.migration, .rebuildAll)
        XCTAssertEqual(loaded.entries[0].codexContentState, .conversation)
        XCTAssertFalse(loaded.entries[0].isMetadataOnlyCodex)
        XCTAssertEqual(loaded.entries[1].codexContentState, .metadataOnly)
        XCTAssertTrue(loaded.entries[1].isMetadataOnlyCodex)
    }

    func testV23IndexUsesTargetedCodexMetadataMigration() {
        let claude = SessionIndexEntry(
            sessionId: "claude", cwd: "/tmp/project", provider: .claude,
            title: "Keep me", name: nil, model: "claude-opus-4-1",
            inputTokens: 123, userMessageCount: 2, lastGitBranch: nil,
            fileModified: .distantPast, fileSize: 456, lastParsedSize: 456)
        let codex = SessionIndexEntry(
            sessionId: "01a01027-30a8-7921-8aa0-bdb64f32f66d",
            cwd: "/tmp/project", provider: .codex,
            title: "Keep Codex", name: nil, model: "openai-gpt-5",
            inputTokens: 789, userMessageCount: 3, lastGitBranch: nil,
            fileModified: .distantPast, fileSize: 900, lastParsedSize: 900,
            codexContentState: .conversation)

        let loaded = SessionIndexer.prepareLoadedIndex(
            SessionIndex(version: 23, entries: [claude, codex]))

        XCTAssertEqual(loaded.migration, .codexMetadata)
        XCTAssertEqual(loaded.entries, [claude, codex])
    }

    func testTargetedCodexMetadataMigrationPreservesAggregates() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let parent = "01a01026-61a0-7a73-908c-d27ae1a35ecb"
        let records = [
            #"{"timestamp":"2026-08-17T14:36:38.000Z","type":"session_meta","payload":{"timestamp":"2026-08-17T14:36:38.000Z","cwd":"/Users/me/project","originator":"Codex Desktop","thread_source":"subagent","parent_thread_id":"\#(parent)"}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count"}}"#,
        ].joined(separator: "\n") + "\n"
        try Data(records.utf8).write(to: url)
        let entry = SessionIndexEntry(
            sessionId: "01a01027-30a8-7921-8aa0-bdb64f32f66d", cwd: "/old",
            provider: .codex, title: "Existing", name: nil, model: "openai-gpt-5",
            inputTokens: 1234, cacheReadTokens: 567, outputTokens: 89,
            userMessageCount: 4, turns: 3, lastGitBranch: nil,
            fileModified: .distantPast, fileSize: Int64(records.utf8.count),
            lastParsedSize: Int64(records.utf8.count),
            codexContentState: .conversation)

        let migrated = SessionIndexer.refreshingCodexMetadata(in: entry, at: url)

        XCTAssertEqual(migrated.cwd, "/Users/me/project")
        XCTAssertTrue(migrated.isCodexDesktop)
        XCTAssertEqual(migrated.codexThreadSource, "subagent")
        XCTAssertEqual(migrated.codexParentSessionId, parent)
        XCTAssertEqual(migrated.inputTokens, entry.inputTokens)
        XCTAssertEqual(migrated.cacheReadTokens, entry.cacheReadTokens)
        XCTAssertEqual(migrated.outputTokens, entry.outputTokens)
        XCTAssertEqual(migrated.lastParsedSize, entry.lastParsedSize)
    }

    func testCodexDesktopProvenanceAndInternalSubagentAreParsed() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let parent = "01a01026-61a0-7a73-908c-d27ae1a35ecb"
        let records = [
            #"{"timestamp":"2026-08-17T14:36:38.000Z","type":"session_meta","payload":{"timestamp":"2026-08-17T14:36:38.000Z","cwd":"/Users/me/Documents/Codex/2026-08-17/d","originator":"Codex Desktop","thread_source":"subagent","parent_thread_id":"\#(parent)"}}"#,
            #"{"timestamp":"2026-08-17T14:36:39.000Z","type":"turn_context","payload":{"model":"codex-auto-review","effort":"low"}}"#,
            #"{"timestamp":"2026-08-17T14:36:40.000Z","type":"event_msg","payload":{"type":"user_message","message":"Review the parent task"}}"#,
        ].joined(separator: "\n") + "\n"
        try Data(records.utf8).write(to: url)
        let entry = SessionIndexEntry(
            sessionId: "01a01027-30a8-7921-8aa0-bdb64f32f66d", cwd: "",
            provider: .codex, title: nil, name: nil, model: nil,
            userMessageCount: 0, lastGitBranch: nil,
            fileModified: .distantPast, fileSize: Int64(records.utf8.count))

        let scanned = try XCTUnwrap(SessionIndexer.deepScan(entry: entry, fileURL: url))
        XCTAssertTrue(scanned.isCodexDesktop)
        XCTAssertEqual(scanned.codexThreadSource, "subagent")
        XCTAssertEqual(scanned.codexParentSessionId, parent)
        XCTAssertTrue(scanned.isInternalCodexSubagent)
        XCTAssertFalse(SessionIndexer.isUserFacing(scanned))
        XCTAssertEqual(scanned.model, "openai-codex-auto-review")
    }

    func testProjectlessCodexDesktopDoesNotExposeScratchDirectoryAsProject() {
        let entry = SessionIndexEntry(
            sessionId: "desktop", cwd: "/Users/me/Documents/Codex/2026-08-17/d",
            provider: .codex, title: nil, name: "Task", model: "openai-gpt-5",
            entrypoint: "codex-desktop", isProjectlessCodexDesktop: true,
            userMessageCount: 1, lastGitBranch: nil,
            fileModified: .distantPast, fileSize: 1,
            codexContentState: .conversation)

        XCTAssertEqual(entry.folderName, "Projectless")
        XCTAssertEqual(entry.relativePath, "/Users/me/Documents/Codex/2026-08-17/d")
        XCTAssertTrue(SessionIndexer.isUserFacing(entry))
    }

    func testCodexDesktopCatalogUsesLatestNameAndProjectlessSet() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let names = [
            #"{"id":"desktop","thread_name":"Old name"}"#,
            #"{"id":"desktop","thread_name":"Current name"}"#,
        ].joined(separator: "\n") + "\n"
        try Data(names.utf8).write(to: root.appendingPathComponent("session_index.jsonl"))
        try Data(#"{"projectless-thread-ids":["desktop"]}"#.utf8)
            .write(to: root.appendingPathComponent(".codex-global-state.json"))

        let catalog = SessionIndexer.codexDesktopCatalog(at: root)
        XCTAssertEqual(catalog.names["desktop"], "Current name")
        XCTAssertEqual(catalog.projectless, ["desktop"])
    }

    @MainActor
    func testLocalSessionNamePersistsAndBlankRestoresOriginalTitle() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("session-names.json")
        let sessionId = "01a01026-61a0-7a73-908c-d27ae1a35ecb"

        let store = SessionNameStore(fileURL: file)
        XCTAssertEqual(store.setName("  My\n renamed   task  ", for: sessionId),
                       "My renamed task")
        XCTAssertEqual(SessionNameStore(fileURL: file).name(for: sessionId),
                       "My renamed task")

        var entry = SessionIndexEntry(
            sessionId: sessionId, cwd: "/tmp/project", provider: .codex,
            title: "Automatic title", name: "Provider title", localName: "My renamed task",
            model: nil, userMessageCount: 1, lastGitBranch: nil,
            fileModified: .distantPast, fileSize: 1,
            codexContentState: .conversation)
        XCTAssertEqual(entry.displayTitle, "My renamed task")
        XCTAssertEqual(entry.originalDisplayTitle, "Provider title")

        XCTAssertNil(store.setName(" \n\t ", for: sessionId))
        entry.localName = store.name(for: sessionId)
        XCTAssertEqual(entry.displayTitle, "Provider title")
        XCTAssertNil(SessionNameStore(fileURL: file).name(for: sessionId))
    }
}

final class SchedulingAndDateTests: XCTestCase {
    func testCodexLimitsFallBackPastNewerRolloutWithoutTokenSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let valid = directory.appendingPathComponent("valid.jsonl")
        let newerWithoutLimits = directory.appendingPathComponent("new.jsonl")
        let reset = 1_800_000_000
        let snapshot = #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":41,"window_minutes":300,"resets_at":\#(reset)},"secondary":{"used_percent":73,"window_minutes":10080,"resets_at":\#(reset)}}}}"#
        try Data((snapshot + "\n").utf8).write(to: valid)
        try Data(#"{"type":"event_msg","payload":{"type":"task_started"}}"#.utf8)
            .write(to: newerWithoutLimits)

        let limits = try XCTUnwrap(LimitChart.firstCodexLimits(
            in: [newerWithoutLimits, valid],
            now: Date(timeIntervalSince1970: 1_790_000_000)))
        XCTAssertEqual(limits.fiveHour, 41)
        XCTAssertEqual(limits.sevenDay, 73)
        XCTAssertEqual(limits.fiveHourReset?.timeIntervalSince1970, Double(reset))
    }

    func testCodexDesktopSharedHelperKeepsEveryOpenRollout() {
        let first = "/Users/me/.codex/sessions/2026/08/19/rollout-a-019fd0e9-e1d4-7ed1-84dd-cf6a10e133ca.jsonl"
        let second = "/Users/me/.codex/sessions/2026/08/19/rollout-b-01a01b70-5983-7950-ac3a-4a1d1ba6644a.jsonl"
        let lsof = ["p42", "fcwd", "n/", "f101", "n\(first)",
                    "f102", "n\(second)", "f103", "n\(first)"].joined(separator: "\n")

        XCTAssertEqual(TerminalTracker.codexRolloutPaths(inLsofOutput: lsof),
                       [first, second])
    }

    func testCodexLiveMetadataDistinguishesInternalSubagentsFromRealTasks() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let task = directory.appendingPathComponent("task.jsonl")
        let helper = directory.appendingPathComponent("helper.jsonl")
        try Data((#"{"type":"session_meta","payload":{"cwd":"/project/audio","originator":"Codex Desktop"}}"# + "\n").utf8)
            .write(to: task)
        try Data((#"{"type":"session_meta","payload":{"cwd":"/project/audio","originator":"Codex Desktop","thread_source":"subagent","parent_thread_id":"parent"}}"# + "\n").utf8)
            .write(to: helper)

        let taskMetadata = TerminalTracker.codexSessionMetadata(at: task.path)
        let helperMetadata = TerminalTracker.codexSessionMetadata(at: helper.path)

        XCTAssertTrue(taskMetadata.isDesktop)
        XCTAssertFalse(taskMetadata.isInternalSubagent)
        XCTAssertEqual(taskMetadata.cwd, "/project/audio")
        XCTAssertTrue(helperMetadata.isDesktop)
        XCTAssertTrue(helperMetadata.isInternalSubagent)
    }

    func testCodexDesktopOpensWithoutPerThreadHostBinding() {
        XCTAssertTrue(AppDelegate.shouldOpenSessionHome(
            hasTrackedHost: false, isCodexDesktop: true, isRemcode: false))
        XCTAssertTrue(AppDelegate.shouldOpenSessionHome(
            hasTrackedHost: true, isCodexDesktop: false, isRemcode: false))
        XCTAssertFalse(AppDelegate.shouldOpenSessionHome(
            hasTrackedHost: false, isCodexDesktop: false, isRemcode: false))
    }

    func testRemcodeCatalogAndRecentLogIdentifyOnlyOwnedSessions() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let persisted = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let recent = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
        let unrelated = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
        try Data("{}".utf8).write(to: root.appending(path: persisted + ".meta.json"))
        let log = root.appending(path: "rem-code.log")
        let text = "tool output mentions [\(unrelated)]\n"
            + "2026/08/23 14:55:10 [\(recent)] spawning claude (turn 1)\n"
        try Data(text.utf8).write(to: log)

        XCTAssertTrue(RemcodeSessionCatalog.contains(
            sessionId: persisted, sessionRoots: [root], logURLs: [log]))
        XCTAssertTrue(RemcodeSessionCatalog.contains(
            sessionId: recent, sessionRoots: [root], logURLs: [log]))
        XCTAssertFalse(RemcodeSessionCatalog.contains(
            sessionId: unrelated, sessionRoots: [root], logURLs: [log]))
        XCTAssertTrue(AppDelegate.shouldOpenSessionHome(
            hasTrackedHost: false, isCodexDesktop: false, isRemcode: true))
    }

    func testCodexLifecycleUsesNewestRealEvent() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let startedAt: Int64 = 1_787_166_779
        let records = [
            #"{"type":"event_msg","payload":{"type":"task_complete"}}"#,
            // An untrusted tool result can quote a lifecycle signature; it is
            // not itself a lifecycle event and must not win the tail scan.
            #"{"type":"response_item","payload":{"type":"function_call_output","output":"\"type\":\"task_complete\""}}"#,
            #"{"type":"event_msg","payload":{"type":"task_started","started_at":\#(startedAt)}}"#,
        ].joined(separator: "\n") + "\n"
        try Data(records.utf8).write(to: url)

        var lifecycle = TerminalTracker.codexLifecycle(at: url.path)
        XCTAssertTrue(lifecycle.found)
        XCTAssertEqual(lifecycle.busyStart, startedAt * 1000)

        let completed = records
            + #"{"type":"event_msg","payload":{"type":"task_complete"}}"# + "\n"
        try Data(completed.utf8).write(to: url)
        lifecycle = TerminalTracker.codexLifecycle(at: url.path)
        XCTAssertTrue(lifecycle.found)
        XCTAssertNil(lifecycle.busyStart)
    }

    func testAttendedErrorStillBlinksInMenuBar() {
        XCTAssertTrue(AppDelegate.isBlinkingError("error"))
        XCTAssertTrue(AppDelegate.isBlinkingError("error_attended"))
        XCTAssertFalse(AppDelegate.isBlinkingError("done"))
        XCTAssertFalse(AppDelegate.isBlinkingError(nil))
    }

    func testCodexDoesNotTriggerChildProcessTableWalk() {
        let codex = SessionInfo(pid: 42, sessionId: "codex", cwd: "/tmp",
                                status: nil, waitingFor: nil, updatedAt: nil,
                                entrypoint: "codex")
        let sdk = SessionInfo(pid: 43, sessionId: "sdk", cwd: "/tmp",
                              status: nil, waitingFor: nil, updatedAt: nil,
                              entrypoint: "sdk-cli")
        XCTAssertFalse(TerminalTracker.needsChildAgeScan([codex]))
        XCTAssertTrue(TerminalTracker.needsChildAgeScan([codex, sdk]))
    }

    func testTwoDayTickStaysAtMidnightAcrossDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let config = TokenChartView.WindowConfig(days: 30)
        for components in [
            DateComponents(year: 2026, month: 3, day: 10, hour: 0),
            DateComponents(year: 2026, month: 11, day: 3, hour: 0),
        ] {
            let start = try XCTUnwrap(calendar.date(from: components))
            let prior = try XCTUnwrap(config.previousTick(before: start, calendar: calendar))
            XCTAssertEqual(calendar.component(.hour, from: prior), 0)
            XCTAssertEqual(calendar.dateComponents([.day], from: prior, to: start).day, 2)
        }
    }

    func testParkedAndClearedSessionsSharePresentationSuppression() {
        XCTAssertEqual(
            SessionMonitor.suppressionSet(
                cleared: ["cleared"], parkedInto: ["parked": "continuation"]),
            ["cleared", "parked"])
    }

    func testClearedSessionBecomesVisibleAfterItIsResumed() {
        let handoff = Date(timeIntervalSince1970: 1_800_000_000)
        var previous = SessionIndexEntry(
            sessionId: "previous", cwd: "/tmp/project", provider: .claude,
            title: nil, name: nil, model: nil, userMessageCount: 1,
            lastGitBranch: nil, fileModified: handoff.addingTimeInterval(-10),
            fileSize: 1)
        let continuation = SessionIndexEntry(
            sessionId: "continuation", cwd: "/tmp/project", provider: .claude,
            title: nil, name: nil, clearedFromSessionId: "previous", model: nil,
            userMessageCount: 1, lastGitBranch: nil, fileModified: handoff,
            startedAt: handoff, fileSize: 1)

        XCTAssertEqual(
            SessionIndex.effectiveClearedSessionIds(in: [previous, continuation]),
            ["previous"])

        previous.lastRecordAt = handoff.addingTimeInterval(60)
        XCTAssertEqual(
            SessionIndex.effectiveClearedSessionIds(in: [previous, continuation]),
            [])
    }

    private func transcriptsDuplicatedAcrossProjectDirs()
        -> (older: SessionIndexEntry, newer: SessionIndexEntry) {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let older = SessionIndexEntry(
            sessionId: "duplicated", cwd: "/tmp/project", provider: .claude,
            title: nil, name: nil, model: nil,
            transcriptPath: "/tmp/project/duplicated.jsonl",
            userMessageCount: 1, lastGitBranch: nil,
            fileModified: base, startedAt: base, fileSize: 10)
        let newer = SessionIndexEntry(
            sessionId: "duplicated", cwd: "/tmp/project-worktree", provider: .claude,
            title: nil, name: nil, model: nil,
            transcriptPath: "/tmp/project-worktree/duplicated.jsonl",
            userMessageCount: 2, lastGitBranch: nil,
            fileModified: base.addingTimeInterval(600),
            startedAt: base.addingTimeInterval(600), fileSize: 20)
        return (older, newer)
    }

    func testDuplicateSessionIdDoesNotTrapClearedSessionResolution() {
        let (older, newer) = transcriptsDuplicatedAcrossProjectDirs()
        XCTAssertEqual(SessionIndex.effectiveClearedSessionIds(in: [older, newer]), [])
    }

    private func unrelatedEntry(_ sessionId: String, age: TimeInterval) -> SessionIndexEntry {
        SessionIndexEntry(
            sessionId: sessionId, cwd: "/tmp/\(sessionId)", provider: .claude,
            title: nil, name: nil, model: nil, userMessageCount: 1,
            lastGitBranch: nil,
            fileModified: Date(timeIntervalSince1970: 1_800_000_000 - age),
            fileSize: 1)
    }

    func testDuplicateSessionIdCollapsesToTheTranscriptStillBeingWritten() {
        let (older, newer) = transcriptsDuplicatedAcrossProjectDirs()
        let first = unrelatedEntry("first", age: 400)
        let second = unrelatedEntry("second", age: 300)
        let third = unrelatedEntry("third", age: 200)

        let deduped = SessionIndex.deduplicatedBySessionId(
            [first, older, second, newer, third])

        XCTAssertEqual(
            deduped.map(\.sessionId), ["first", "duplicated", "second", "third"])
        XCTAssertEqual(deduped[1].transcriptPath, newer.transcriptPath)
        XCTAssertEqual(deduped[1].cwd, "/tmp/project-worktree")
    }

    func testDuplicateSessionIdWithEqualActivityResolvesTheSameWayInEitherOrder() {
        var (older, newer) = transcriptsDuplicatedAcrossProjectDirs()
        older.fileModified = newer.fileModified
        older.fileSize = 10
        newer.fileSize = 20

        XCTAssertEqual(
            SessionIndex.deduplicatedBySessionId([older, newer]).map(\.transcriptPath),
            [newer.transcriptPath])
        XCTAssertEqual(
            SessionIndex.deduplicatedBySessionId([newer, older]).map(\.transcriptPath),
            [newer.transcriptPath])
    }

    func testResumedSessionIsNotReportedClearedWhenOnlyOneTranscriptPredatesTheHandoff() {
        let handoff = Date(timeIntervalSince1970: 1_800_000_000)
        let abandoned = SessionIndexEntry(
            sessionId: "previous", cwd: "/tmp/project-worktree", provider: .claude,
            title: nil, name: nil, model: nil,
            transcriptPath: "/tmp/project-worktree/previous.jsonl",
            userMessageCount: 1, lastGitBranch: nil,
            fileModified: handoff.addingTimeInterval(-600), fileSize: 10)
        let resumed = SessionIndexEntry(
            sessionId: "previous", cwd: "/tmp/project", provider: .claude,
            title: nil, name: nil, model: nil,
            transcriptPath: "/tmp/project/previous.jsonl",
            userMessageCount: 5, lastGitBranch: nil,
            fileModified: handoff.addingTimeInterval(600), fileSize: 20)
        let continuation = SessionIndexEntry(
            sessionId: "continuation", cwd: "/tmp/project", provider: .claude,
            title: nil, name: nil, clearedFromSessionId: "previous", model: nil,
            userMessageCount: 1, lastGitBranch: nil, fileModified: handoff,
            startedAt: handoff, fileSize: 1)

        XCTAssertEqual(
            SessionIndex.effectiveClearedSessionIds(
                in: [abandoned, resumed, continuation]),
            [])
    }

    func testDuplicateSessionIdPrefersTheNewerRecordOverTheNewerFileModified() {
        var (older, newer) = transcriptsDuplicatedAcrossProjectDirs()
        older.fileModified = newer.fileModified.addingTimeInterval(3600)
        older.lastRecordAt = newer.fileModified.addingTimeInterval(-60)
        newer.lastRecordAt = newer.fileModified.addingTimeInterval(60)

        XCTAssertEqual(
            SessionIndex.deduplicatedBySessionId([older, newer]).map(\.transcriptPath),
            [newer.transcriptPath])
    }

    private func candidate(
        _ sessionId: String, _ path: String, modified: TimeInterval, size: Int64
    ) -> SessionIndex.TranscriptCandidate {
        SessionIndex.TranscriptCandidate(
            sessionId: sessionId, url: URL(fileURLWithPath: path),
            modified: Date(timeIntervalSince1970: modified), size: size)
    }

    func testTranscriptSelectionKeepsTheFileStillBeingWritten() {
        let abandoned = candidate(
            "session", "/projects/project-worktree/session.jsonl",
            modified: 1_800_000_000, size: 2_309_589)
        let live = candidate(
            "session", "/projects/project/session.jsonl",
            modified: 1_800_360_000, size: 4_106_222)

        XCTAssertEqual(
            SessionIndex.winningTranscripts(among: [abandoned, live]).map(\.url),
            [live.url])
        XCTAssertEqual(
            SessionIndex.winningTranscripts(among: [live, abandoned]).map(\.url),
            [live.url])
    }

    func testTranscriptSelectionBreaksAModificationTieByTheLongerFile() {
        let short = candidate(
            "session", "/projects/a/session.jsonl", modified: 1_800_000_000, size: 10)
        let long = candidate(
            "session", "/projects/b/session.jsonl", modified: 1_800_000_000, size: 20)

        XCTAssertEqual(
            SessionIndex.winningTranscripts(among: [short, long]).map(\.url), [long.url])
        XCTAssertEqual(
            SessionIndex.winningTranscripts(among: [long, short]).map(\.url), [long.url])
    }

    func testTranscriptSelectionIsIndependentOfDirectoryEnumerationOrder() {
        let a = candidate(
            "session", "/projects/a/session.jsonl", modified: 1_800_000_000, size: 10)
        let b = candidate(
            "session", "/projects/b/session.jsonl", modified: 1_800_000_000, size: 10)

        XCTAssertEqual(
            SessionIndex.winningTranscripts(among: [a, b]).map(\.url),
            SessionIndex.winningTranscripts(among: [b, a]).map(\.url))
    }

    func testTranscriptSelectionKeepsDiscoveryOrderOfDistinctSessions() {
        let candidates = [
            candidate("first", "/projects/a/first.jsonl", modified: 1_800_000_100, size: 1),
            candidate("dup", "/projects/a/dup.jsonl", modified: 1_800_000_000, size: 1),
            candidate("second", "/projects/a/second.jsonl", modified: 1_800_000_200, size: 1),
            candidate("dup", "/projects/b/dup.jsonl", modified: 1_800_000_900, size: 9),
            candidate("third", "/projects/a/third.jsonl", modified: 1_800_000_300, size: 1),
        ]

        XCTAssertEqual(
            SessionIndex.winningTranscripts(among: candidates).map(\.sessionId),
            ["first", "dup", "second", "third"])
    }

    private func cachedEntry(transcriptPath: String?) -> [String: SessionIndexEntry] {
        ["session": SessionIndexEntry(
            sessionId: "session", cwd: "/tmp/project", provider: .claude,
            title: nil, name: nil, model: nil,
            transcriptPath: transcriptPath,
            userMessageCount: 3, lastGitBranch: nil,
            fileModified: Date(timeIntervalSince1970: 1_800_000_000),
            fileSize: 100, lastParsedSize: 100)]
    }

    func testCacheIsReusedForTheFileItWasFoldedFrom() {
        let cache = cachedEntry(transcriptPath: "/projects/a/session.jsonl")
        let winner = candidate(
            "session", "/projects/a/session.jsonl", modified: 1_800_000_000, size: 100)

        XCTAssertEqual(
            SessionIndexer.cachedEntryFoldedFromTheSameFile(cache, as: winner)?.userMessageCount,
            3)
    }

    func testCacheIsRefusedWhenTheWinningTranscriptIsADifferentFile() {
        let cache = cachedEntry(transcriptPath: "/projects/a/session.jsonl")
        let winner = candidate(
            "session", "/projects/b/session.jsonl", modified: 1_800_360_000, size: 200)

        XCTAssertNil(SessionIndexer.cachedEntryFoldedFromTheSameFile(cache, as: winner))
    }

    func testCacheWithoutARecordedTranscriptPathIsStillReused() {
        let cache = cachedEntry(transcriptPath: nil)
        let winner = candidate(
            "session", "/projects/a/session.jsonl", modified: 1_800_000_000, size: 100)

        XCTAssertNotNil(SessionIndexer.cachedEntryFoldedFromTheSameFile(cache, as: winner))
    }

    private func reusedEntry(
        _ decision: SessionIndexer.ShallowCacheDecision
    ) -> SessionIndexEntry? {
        if case .reuse(let entry) = decision { return entry }
        return nil
    }

    private func carriedForwardEntry(
        _ decision: SessionIndexer.ShallowCacheDecision
    ) -> SessionIndexEntry? {
        if case .carryForward(let entry) = decision { return entry }
        return nil
    }

    private func rescans(_ decision: SessionIndexer.ShallowCacheDecision) -> Bool {
        if case .rescanFromTheStart = decision { return true }
        return false
    }

    func testShallowPassReusesTheCacheWhenTheFileHasNotChanged() {
        let cache = cachedEntry(transcriptPath: "/projects/a/session.jsonl")
        let winner = candidate(
            "session", "/projects/a/session.jsonl", modified: 1_800_000_000, size: 100)

        XCTAssertEqual(
            reusedEntry(SessionIndexer.shallowCacheDecision(for: winner, in: cache))?
                .userMessageCount,
            3)
    }

    func testShallowPassCarriesCountersForwardWhenTheFileOnlyGrew() {
        let cache = cachedEntry(transcriptPath: "/projects/a/session.jsonl")
        let winner = candidate(
            "session", "/projects/a/session.jsonl", modified: 1_800_360_000, size: 250)

        let carried = carriedForwardEntry(
            SessionIndexer.shallowCacheDecision(for: winner, in: cache))

        XCTAssertEqual(carried?.userMessageCount, 3)
        XCTAssertEqual(carried?.fileSize, 250)
        XCTAssertEqual(carried?.fileModified, Date(timeIntervalSince1970: 1_800_360_000))
        XCTAssertEqual(carried?.lastParsedSize, 100)
    }

    func testShallowPassRescansWhenTheWinningTranscriptIsADifferentFile() {
        let cache = cachedEntry(transcriptPath: "/projects/a/session.jsonl")
        let winner = candidate(
            "session", "/projects/b/session.jsonl", modified: 1_800_000_000, size: 100)

        XCTAssertTrue(
            rescans(SessionIndexer.shallowCacheDecision(for: winner, in: cache)))
    }

    func testShallowPassRescansASessionTheCacheHasNeverSeen() {
        let winner = candidate(
            "unseen", "/projects/a/unseen.jsonl", modified: 1_800_000_000, size: 100)

        XCTAssertTrue(
            rescans(SessionIndexer.shallowCacheDecision(for: winner, in: [:])))
    }

    func testShallowPassReusesTheCacheOfADesktopSessionWithoutAnAuditFile() {
        let cache = cachedEntry(transcriptPath: "/desktop/account/ws/local_x/audit.jsonl")
        var winner = candidate(
            "session", "/desktop/account/ws/local_x.json",
            modified: 1_800_000_000, size: 100)
        winner.transcriptURL = URL(
            fileURLWithPath: "/desktop/account/ws/local_x/audit.jsonl")
        winner.metadataURL = URL(fileURLWithPath: "/desktop/account/ws/local_x.json")

        XCTAssertNotNil(
            reusedEntry(SessionIndexer.shallowCacheDecision(for: winner, in: cache)))
    }

    func testRestartedSessionChangesItsLiveProcessBinding() {
        let old = SessionInfo(pid: 41, sessionId: "same", cwd: "/tmp/project",
                              status: nil, waitingFor: nil, updatedAt: nil,
                              entrypoint: "codex")
        let restarted = SessionInfo(pid: 42, sessionId: "same", cwd: "/tmp/project",
                                    status: nil, waitingFor: nil, updatedAt: nil,
                                    entrypoint: "codex")
        XCTAssertFalse(SessionMonitor.sameProcessBindings(
            ["same": old], ["same": restarted]))
    }
}

final class PromptLibraryTests: XCTestCase {
    func testEmptyOverrideIsRejected() {
        XCTAssertFalse(PromptLibrary.isValidOverride("  \n\t"))
        XCTAssertTrue(PromptLibrary.isValidOverride("{{CATALOG}}"))
        XCTAssertNil(PromptLibrary.usableOverride(" \n"))
        XCTAssertEqual(PromptLibrary.usableOverride("valid"), "valid")
    }
}
