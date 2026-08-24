import Foundation

// Installs the Claude Code bridges used by EpiScope. Hook entries are migrated
// additively: foreign handlers and status lines are preserved, while commands
// from older EpiScope releases are replaced by the current versioned route.
// The state hook has an EpiScope-specific filename so a user's historical
// ~/.claude/hooks/tab-state.sh can remain a symlink into their dotfiles without
// preventing this app from receiving fixes.
enum ClaudeHooks {
    struct HookSpec: Equatable {
        let event: String
        let matcher: String?
        let state: String
        let async: Bool

        var command: String { stateCommand + " " + state }
    }

    static let stateCommand = "~/.claude/hooks/episcope-state.sh"
    static let statusLineCommand = "~/.claude/hooks/episcope-statusline.sh"

    // PostToolBatch is ordered with the agent loop and covers successful and
    // failed tool batches. The former async PostToolUse hook could finish after
    // a newer lifecycle event and only ran for successful tools.
    static let specs: [HookSpec] = [
        .init(event: "UserPromptSubmit", matcher: nil, state: "thinking", async: false),
        .init(event: "PostToolBatch", matcher: nil, state: "thinking", async: false),
        .init(event: "PermissionRequest", matcher: nil, state: "needs_permission", async: false),
        .init(event: "Stop", matcher: nil, state: "done", async: false),
        .init(event: "StopFailure", matcher: nil, state: "error", async: false),
        .init(event: "SessionEnd", matcher: nil, state: "idle", async: false),
    ]

    enum Health: Equatable {
        case installed
        case needsRepair
        case customScript
        case disabled
        case invalidSettings
        case foreignStatusLine

        var title: String {
            switch self {
            case .installed: return "Installed"
            case .needsRepair: return "Needs repair"
            case .customScript: return "Custom script"
            case .disabled: return "Disabled in Claude Code"
            case .invalidSettings: return "Invalid settings.json"
            case .foreignStatusLine: return "Hooks installed · custom status line"
            }
        }

        var detail: String {
            switch self {
            case .installed:
                return "Live statuses and exact Claude limits are connected."
            case .needsRepair:
                return "One or more EpiScope handlers or scripts are missing or outdated."
            case .customScript:
                return "The EpiScope script path contains a user-managed file. Repair keeps a backup."
            case .disabled:
                return "Claude Code has disableAllHooks enabled, so hooks and the status line do not run."
            case .invalidSettings:
                return "Claude Code settings cannot be parsed. EpiScope will not rewrite them."
            case .foreignStatusLine:
                return "Session hooks work. EpiScope leaves the existing status line untouched, so limits use estimates."
            }
        }

        var canRepair: Bool {
            switch self {
            case .needsRepair, .customScript: return true
            default: return false
            }
        }
    }

    private static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }
    static var scriptPath: String { home + "/.claude/hooks/episcope-state.sh" }
    static var statusLinePath: String { home + "/.claude/hooks/episcope-statusline.sh" }
    static var settingsPath: String { home + "/.claude/settings.json" }
    static var backupPath: String { home + "/.claude/settings.json.episcope.bak" }

    private static let scriptMarker = "# episcope-hook "
    private static let statusLineMarker = "# episcope-statusline "
    private static let legacyStateCommand = "~/.claude/hooks/tab-state.sh"
    private static let knownStates: Set<String> = [
        "thinking", "needs_permission", "done", "error", "idle",
    ]
    private static let installLock = NSLock()

    private static func resolved(_ path: String) -> String {
        guard (try? FileManager.default.attributesOfItem(atPath: path))?[.type]
                as? FileAttributeType == .typeSymbolicLink
        else { return path }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private static func stamp(of path: String) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attrs[.modificationDate] as? Date,
              let size = attrs[.size] as? NSNumber
        else { return nil }
        return "\(mtime.timeIntervalSince1970)/\(size.int64Value)"
    }

    private static func root(at path: String = settingsPath) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: resolved(path)),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return root
    }

    private static func isManagedCommand(_ command: String?) -> Bool {
        guard let command else { return false }
        for prefix in [stateCommand, legacyStateCommand] {
            guard command.hasPrefix(prefix + " ") else { continue }
            let state = String(command.dropFirst(prefix.count + 1))
            if knownStates.contains(state) { return true }
        }
        return false
    }

    // Pure migration used both by install() and tests. Only exact EpiScope
    // commands are removed; every foreign group, handler and unknown key keeps
    // its original shape and order.
    static func migratedSettings(_ original: [String: Any]) -> [String: Any] {
        var result = original
        var hooks = result["hooks"] as? [String: Any] ?? [:]

        for event in Array(hooks.keys) {
            guard let groups = hooks[event] as? [[String: Any]] else { continue }
            var keptGroups: [[String: Any]] = []
            for var group in groups {
                guard let handlers = group["hooks"] as? [[String: Any]] else {
                    keptGroups.append(group)
                    continue
                }
                let kept = handlers.filter {
                    !isManagedCommand($0["command"] as? String)
                }
                guard !kept.isEmpty else { continue }
                group["hooks"] = kept
                keptGroups.append(group)
            }
            if keptGroups.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = keptGroups
            }
        }

        for spec in specs {
            var handler: [String: Any] = [
                "type": "command",
                "command": spec.command,
            ]
            if spec.async { handler["async"] = true }
            var group: [String: Any] = ["hooks": [handler]]
            if let matcher = spec.matcher { group["matcher"] = matcher }
            var groups = hooks[spec.event] as? [[String: Any]] ?? []
            groups.append(group)
            hooks[spec.event] = groups
        }
        result["hooks"] = hooks

        if result["statusLine"] == nil {
            result["statusLine"] = [
                "type": "command",
                "command": statusLineCommand,
            ]
        }
        return result
    }

    private static func settingsAreCurrent(_ root: [String: Any]) -> Bool {
        let migrated = migratedSettings(root)
        return NSDictionary(dictionary: root).isEqual(to: migrated)
    }

    enum StatusLineState { case missing, ours, foreign }

    static func statusLineState(in root: [String: Any]? = nil) -> StatusLineState {
        guard let root = root ?? self.root(),
              let line = root["statusLine"] as? [String: Any],
              let command = line["command"] as? String
        else { return .missing }
        return command == statusLineCommand ? .ours : .foreign
    }

    private static func bundledScript(resource: String) -> String? {
        guard let path = Bundle.main.path(forResource: resource, ofType: "sh") else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }

    private static func hasManagedMarker(_ text: String, marker: String) -> Bool {
        text.split(separator: "\n", maxSplits: 3, omittingEmptySubsequences: false)
            .contains { $0.contains(marker) }
    }

    static func health() -> Health {
        let fm = FileManager.default
        let target = resolved(settingsPath)
        if fm.fileExists(atPath: target), root() == nil { return .invalidSettings }
        guard let settings = root() else { return .needsRepair }
        if settings["disableAllHooks"] as? Bool == true { return .disabled }

        guard let bundled = bundledScript(resource: "episcope-state") else {
            return .needsRepair
        }
        let stateAttributes = try? fm.attributesOfItem(atPath: scriptPath)
        let stateIsLink = stateAttributes?[.type] as? FileAttributeType == .typeSymbolicLink
        let existingState = try? String(contentsOfFile: resolved(scriptPath), encoding: .utf8)
        if stateIsLink && existingState == nil { return .customScript }
        if let existing = existingState,
           existing != bundled,
           !hasManagedMarker(existing, marker: scriptMarker) {
            return .customScript
        }
        guard existingState == bundled,
              settingsAreCurrent(settings)
        else { return .needsRepair }

        switch statusLineState(in: settings) {
        case .foreign: return .foreignStatusLine
        case .missing: return .needsRepair
        case .ours:
            guard let bundledLine = bundledScript(resource: "episcope-statusline"),
                  (try? String(contentsOfFile: resolved(statusLinePath), encoding: .utf8))
                    == bundledLine,
                  fm.isExecutableFile(atPath: "/usr/bin/python3")
            else { return .needsRepair }
            return .installed
        }
    }

    static func isInstalled() -> Bool {
        switch health() {
        case .installed, .foreignStatusLine: return true
        default: return false
        }
    }

    private static func installScript(resource: String, to path: String,
                                      marker: String, force: Bool) -> String? {
        let fm = FileManager.default
        guard let script = bundledScript(resource: resource) else {
            return "\(resource).sh is missing from the app bundle."
        }
        do {
            try fm.createDirectory(atPath: home + "/.claude/hooks",
                                   withIntermediateDirectories: true)
            let isLink = (try? fm.attributesOfItem(atPath: path))?[.type]
                as? FileAttributeType == .typeSymbolicLink
            var target = resolved(path)
            let existing = try? String(contentsOfFile: target, encoding: .utf8)
            // A dangling link has no marker to prove ownership. Treat it as a
            // custom path so automatic migration never creates its target.
            let managed = existing.map { hasManagedMarker($0, marker: marker) }
                ?? (isLink != true)
            if !managed && !force { return nil }

            if !managed && force {
                let backup = path + ".user.bak"
                if let existing { try Data(existing.utf8).write(to: URL(fileURLWithPath: backup)) }
                if isLink == true {
                    try fm.removeItem(atPath: path)
                    target = path
                }
            }
            if existing != script || (!managed && force) {
                try script.write(toFile: target, atomically: true, encoding: .utf8)
            }
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target)
        } catch {
            return "Could not install \(resource).sh: \(error.localizedDescription)"
        }
        return nil
    }

    // Returns nil on success and never replaces foreign handlers or a foreign
    // status line. `force` is used only by the explicit Repair button.
    static func install(force: Bool = false) -> String? {
        installLock.lock()
        defer { installLock.unlock() }
        let fm = FileManager.default
        if let error = installScript(resource: "episcope-state", to: scriptPath,
                                     marker: scriptMarker, force: force) {
            return error
        }
        if let error = installScript(resource: "episcope-statusline", to: statusLinePath,
                                     marker: statusLineMarker, force: force) {
            return error
        }

        let target = resolved(settingsPath)
        let settingsExists = fm.fileExists(atPath: target)
        let before = settingsExists ? stamp(of: target) : nil
        let original: [String: Any]
        if settingsExists {
            guard let parsed = root() else {
                return "~/.claude/settings.json is not valid JSON — left untouched."
            }
            original = parsed
        } else {
            original = [:]
        }
        let updated = migratedSettings(original)
        guard !NSDictionary(dictionary: original).isEqual(to: updated) else { return nil }

        do {
            var data = try JSONSerialization.data(
                withJSONObject: updated, options: [.prettyPrinted, .sortedKeys])
            if let pretty = String(data: data, encoding: .utf8) {
                data = Data(pretty.replacingOccurrences(of: "\\/", with: "/").utf8)
            }
            _ = try JSONSerialization.jsonObject(with: data)

            if settingsExists {
                guard stamp(of: target) == before else {
                    return "~/.claude/settings.json changed while EpiScope was updating it; nothing was written."
                }
                _ = try? fm.removeItem(atPath: backupPath)
                try fm.copyItem(atPath: target, toPath: backupPath)
                let temporary = target + ".episcope." + UUID().uuidString + ".tmp"
                guard fm.createFile(atPath: temporary, contents: data) else {
                    return "Could not write to ~/.claude."
                }
                do {
                    _ = try fm.replaceItemAt(URL(fileURLWithPath: target),
                                             withItemAt: URL(fileURLWithPath: temporary))
                } catch {
                    _ = try? fm.removeItem(atPath: temporary)
                    throw error
                }
            } else {
                try fm.createDirectory(atPath: home + "/.claude",
                                       withIntermediateDirectories: true)
                guard fm.createFile(atPath: settingsPath, contents: data) else {
                    return "Could not write to ~/.claude."
                }
            }
        } catch {
            return "Could not update settings.json: \(error.localizedDescription). The original file is unchanged."
        }
        return nil
    }
}
