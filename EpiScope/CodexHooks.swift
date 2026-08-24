import Foundation

// Codex loads every matching user hook rather than letting a higher-precedence
// source replace lower ones. Keep EpiScope in the user's global hooks.json and
// migrate only our exact commands, so existing integrations and the legacy
// `notify` command in config.toml continue to run unchanged.
enum CodexHooks {
    struct HookSpec: Equatable {
        let event: String
        let matcher: String?
        let state: String

        var command: String { stateCommand + " " + state }
    }

    static let stateCommand = "~/.codex/hooks/episcope-state.sh"
    static let specs: [HookSpec] = [
        // `compact` is deliberately excluded: it can occur in the middle of a
        // turn, where clearing a real thinking signal would be wrong.
        .init(event: "SessionStart", matcher: "startup|resume|clear", state: "idle"),
        .init(event: "UserPromptSubmit", matcher: nil, state: "thinking"),
        .init(event: "PostToolUse", matcher: nil, state: "thinking"),
        .init(event: "PermissionRequest", matcher: nil, state: "needs_permission"),
        .init(event: "Stop", matcher: nil, state: "done"),
        .init(event: "SessionEnd", matcher: nil, state: "idle"),
    ]

    enum Health: Equatable {
        case installed
        case needsRepair
        case customScript
        case disabled
        case invalidSettings

        var title: String {
            switch self {
            case .installed: return "Installed"
            case .needsRepair: return "Needs repair"
            case .customScript: return "Custom script"
            case .disabled: return "Disabled in Codex"
            case .invalidSettings: return "Invalid hooks.json"
            }
        }

        var detail: String {
            switch self {
            case .installed:
                return "Live lifecycle hooks are installed. If Codex asks, approve EpiScope once in /hooks."
            case .needsRepair:
                return "One or more EpiScope handlers or scripts are missing or outdated."
            case .customScript:
                return "The EpiScope script path contains a user-managed file. Repair keeps a backup."
            case .disabled:
                return "Codex hooks are disabled, so EpiScope uses rollout-file fallbacks only."
            case .invalidSettings:
                return "Codex hooks.json cannot be parsed. EpiScope will not rewrite it."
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
    static var scriptPath: String { home + "/.codex/hooks/episcope-state.sh" }
    static var hooksPath: String { home + "/.codex/hooks.json" }
    static var backupPath: String { home + "/.codex/hooks.json.episcope.bak" }
    static var configPath: String { home + "/.codex/config.toml" }

    private static let scriptMarker = "# episcope-hook "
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

    private static func root() -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: resolved(hooksPath)),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return root
    }

    private static func isManagedCommand(_ command: String?) -> Bool {
        guard let command, command.hasPrefix(stateCommand + " ") else { return false }
        let state = String(command.dropFirst(stateCommand.count + 1))
        return knownStates.contains(state)
    }

    private static func handler(for spec: HookSpec) -> [String: Any] {
        [
            "type": "command",
            "command": spec.command,
            "timeout": 3,
        ]
    }

    // Pure, idempotent migration. A current managed handler is updated in its
    // existing slot rather than removed and appended: Codex stores trust by
    // source/event/group/handler, so moving it could also invalidate unrelated
    // handlers that the user placed after ours.
    static func migratedSettings(_ original: [String: Any]) -> [String: Any] {
        var result = original
        var hooks = result["hooks"] as? [String: Any] ?? [:]
        var placed = Set<String>()

        for event in Array(hooks.keys) {
            guard let groups = hooks[event] as? [[String: Any]] else { continue }
            let spec = specs.first { $0.event == event }
            var keptGroups: [[String: Any]] = []
            for var group in groups {
                guard let handlers = group["hooks"] as? [[String: Any]] else {
                    keptGroups.append(group)
                    continue
                }
                let hasForeign = handlers.contains {
                    !isManagedCommand($0["command"] as? String)
                }
                let currentMatcher = group["matcher"] as? String
                let matcherCompatible: Bool
                if let desired = spec?.matcher {
                    matcherCompatible = currentMatcher == desired
                } else {
                    matcherCompatible = currentMatcher == nil || currentMatcher == ""
                }
                var installedHere = false
                var kept: [[String: Any]] = []
                for existing in handlers {
                    guard isManagedCommand(existing["command"] as? String) else {
                        kept.append(existing)
                        continue
                    }
                    if let spec, !placed.contains(event),
                       !hasForeign || matcherCompatible {
                        kept.append(handler(for: spec))
                        placed.insert(event)
                        installedHere = true
                    }
                    // Extra copies and handlers attached to the wrong event are
                    // ours, so they can be removed without touching foreign
                    // definitions.
                }
                guard !kept.isEmpty else { continue }
                group["hooks"] = kept
                if installedHere && !hasForeign {
                    if let matcher = spec?.matcher {
                        group["matcher"] = matcher
                    } else {
                        group.removeValue(forKey: "matcher")
                    }
                }
                keptGroups.append(group)
            }
            if keptGroups.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = keptGroups
            }
        }

        for spec in specs where !placed.contains(spec.event) {
            var group: [String: Any] = ["hooks": [handler(for: spec)]]
            if let matcher = spec.matcher { group["matcher"] = matcher }
            var groups = hooks[spec.event] as? [[String: Any]] ?? []
            groups.append(group)
            hooks[spec.event] = groups
        }
        result["hooks"] = hooks
        return result
    }

    private static func hooksAreCurrent(_ root: [String: Any]) -> Bool {
        NSDictionary(dictionary: root).isEqual(to: migratedSettings(root))
    }

    // A deliberately small TOML reader: these are boolean switches in a known
    // section, not arbitrary config values. Unknown TOML stays untouched.
    static func hooksDisabled(in config: String) -> Bool {
        var inFeatures = false
        for raw in config.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.split(separator: "#", maxSplits: 1).first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            if line.hasPrefix("[") {
                inFeatures = line == "[features]"
                continue
            }
            let compact = line.replacingOccurrences(of: " ", with: "")
            if compact == "allow_managed_hooks_only=true" { return true }
            if inFeatures && (compact == "hooks=false" || compact == "codex_hooks=false") {
                return true
            }
        }
        return false
    }

    private static func bundledScript() -> String? {
        guard let path = Bundle.main.path(forResource: "episcope-state", ofType: "sh")
        else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }

    private static func hasManagedMarker(_ text: String) -> Bool {
        text.split(separator: "\n", maxSplits: 3, omittingEmptySubsequences: false)
            .contains { $0.contains(scriptMarker) }
    }

    static func health() -> Health {
        let fm = FileManager.default
        if let config = try? String(contentsOfFile: configPath, encoding: .utf8),
           hooksDisabled(in: config) {
            return .disabled
        }
        let target = resolved(hooksPath)
        if fm.fileExists(atPath: target), root() == nil { return .invalidSettings }
        let settings = root() ?? [:]

        guard let bundled = bundledScript() else { return .needsRepair }
        let attributes = try? fm.attributesOfItem(atPath: scriptPath)
        let isLink = attributes?[.type] as? FileAttributeType == .typeSymbolicLink
        let existing = try? String(contentsOfFile: resolved(scriptPath), encoding: .utf8)
        if isLink && existing == nil { return .customScript }
        if let existing, existing != bundled, !hasManagedMarker(existing) {
            return .customScript
        }
        guard existing == bundled, hooksAreCurrent(settings) else { return .needsRepair }
        return .installed
    }

    private static func installScript(force: Bool) -> String? {
        let fm = FileManager.default
        guard let script = bundledScript() else {
            return "episcope-state.sh is missing from the app bundle."
        }
        do {
            try fm.createDirectory(atPath: home + "/.codex/hooks",
                                   withIntermediateDirectories: true)
            let isLink = (try? fm.attributesOfItem(atPath: scriptPath))?[.type]
                as? FileAttributeType == .typeSymbolicLink
            var target = resolved(scriptPath)
            let existing = try? String(contentsOfFile: target, encoding: .utf8)
            let managed: Bool
            if let existing {
                managed = hasManagedMarker(existing)
            } else {
                managed = isLink != true
            }
            if !managed && !force { return nil }

            if !managed && force {
                if let existing {
                    try Data(existing.utf8).write(
                        to: URL(fileURLWithPath: scriptPath + ".user.bak"))
                }
                if isLink == true {
                    try fm.removeItem(atPath: scriptPath)
                    target = scriptPath
                }
            }
            if existing != script || (!managed && force) {
                try script.write(toFile: target, atomically: true, encoding: .utf8)
            }
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target)
        } catch {
            return "Could not install Codex hook script: \(error.localizedDescription)"
        }
        return nil
    }

    // Returns nil on success. New Codex hook definitions may require a
    // one-time trust review in `/hooks`; EpiScope never writes trust records.
    static func install(force: Bool = false) -> String? {
        installLock.lock()
        defer { installLock.unlock() }
        let fm = FileManager.default
        if let error = installScript(force: force) { return error }

        let target = resolved(hooksPath)
        let exists = fm.fileExists(atPath: target)
        let before = exists ? stamp(of: target) : nil
        let original: [String: Any]
        if exists {
            guard let parsed = root() else {
                return "~/.codex/hooks.json is not valid JSON — left untouched."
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

            if exists {
                guard stamp(of: target) == before else {
                    return "~/.codex/hooks.json changed while EpiScope was updating it; nothing was written."
                }
                _ = try? fm.removeItem(atPath: backupPath)
                try fm.copyItem(atPath: target, toPath: backupPath)
                let temporary = target + ".episcope." + UUID().uuidString + ".tmp"
                guard fm.createFile(atPath: temporary, contents: data) else {
                    return "Could not write to ~/.codex."
                }
                do {
                    _ = try fm.replaceItemAt(URL(fileURLWithPath: target),
                                             withItemAt: URL(fileURLWithPath: temporary))
                } catch {
                    _ = try? fm.removeItem(atPath: temporary)
                    throw error
                }
            } else {
                try fm.createDirectory(atPath: home + "/.codex",
                                       withIntermediateDirectories: true)
                guard fm.createFile(atPath: hooksPath, contents: data) else {
                    return "Could not write to ~/.codex."
                }
            }
        } catch {
            return "Could not update hooks.json: \(error.localizedDescription). The original file is unchanged."
        }
        return nil
    }
}
