//
//  ClaudeHooks.swift
//  Stripe
//
//  Connects Claude Code to the Claude item: copies the hook scripts (shared with
//  Claude Buddy, so the two can run side by side) to ~/.claude/claudebar, and
//  adds them to ~/.claude/settings.json, as Claude Buddy's install.sh does.
//  settings.json is backed up first (settings.json.claudebar-backup). The status
//  line, which saves plan usage and the context limit, is only added when there
//  isn't one already. Other config folders (see ClaudeConfig) get the same hooks,
//  running the same scripts.
//

import Foundation

enum ClaudeHooks {
    static let hookDir = ClaudeConfig.standard.appendingPathComponent("claudebar")
    private static let hookScript = "claudebar-hook.sh"
    private static let statusScript = "claudebar-statusline.sh"
    private static let marker = "claudebar-hook"

    /// Claude Code events and the state each one records.
    private static let wanted: [(event: String, matcher: String?, state: String)] = [
        ("SessionStart", nil, "idle"),
        ("UserPromptSubmit", nil, "working"),
        ("PreToolUse", "*", "working"),
        ("PostToolUse", "*", "working"),
        ("Notification", "permission_prompt", "waiting"),
        ("PermissionRequest", "*", "waiting"),
        ("PostToolUseFailure", "*", "working"),
        ("Stop", nil, "done"),
        ("SessionEnd", nil, "end"),
    ]

    enum State: Equatable {
        /// Every hook is in settings.json and the scripts are in place.
        case installed(statusLine: Bool)
        case notInstalled
        /// settings.json couldn't be read as JSON; it's left alone.
        case unreadable
    }

    static func state(of folder: URL) -> State {
        guard let settings = readSettings(folder) else { return .unreadable }
        let hooks = settings["hooks"] as? [String: Any] ?? [:]
        let all = wanted.allSatisfy { want in
            (hooks[want.event] as? [[String: Any]] ?? []).contains(where: isOurs)
        }
        guard all, FileManager.default.isExecutableFile(atPath: hookDir.appendingPathComponent(hookScript).path) else {
            return .notInstalled
        }
        return .installed(statusLine: hasOurStatusLine(settings))
    }

    /// Copies the scripts and adds the hooks. Returns an error message on failure.
    @discardableResult
    static func install(in folder: URL) -> String? {
        guard var settings = readSettings(folder) else {
            return "\(ClaudeConfig.name(folder))/settings.json isn't valid JSON, so it was left alone."
        }
        let settingsURL = settingsURL(folder)
        do {
            try copyScripts()
            if FileManager.default.fileExists(atPath: settingsURL.path) {
                let backup = settingsURL.appendingPathExtension("claudebar-backup")
                try? FileManager.default.removeItem(at: backup)
                try FileManager.default.copyItem(at: settingsURL, to: backup)
            }
            var hooks = settings["hooks"] as? [String: Any] ?? [:]
            for want in wanted {
                var groups = (hooks[want.event] as? [[String: Any]] ?? []).filter { !isOurs($0) }
                var group: [String: Any] = ["hooks": [["type": "command",
                                                       "command": "\"$HOME/.claude/claudebar/\(hookScript)\" \(want.state)",
                                                       "timeout": 5]]]
                if let matcher = want.matcher { group["matcher"] = matcher }
                groups.append(group)
                hooks[want.event] = groups
            }
            settings["hooks"] = hooks
            if settings["statusLine"] == nil {
                settings["statusLine"] = ["type": "command", "command": "\"$HOME/.claude/claudebar/\(statusScript)\""]
            }
            try write(settings, to: folder)
            ClaudeConfig.remember(folder)
        } catch {
            return error.localizedDescription
        }
        return nil
    }

    /// Takes the hooks (and our status line) back out of settings.json. The scripts
    /// stay, in case Claude Buddy uses them too.
    @discardableResult
    static func uninstall(from folder: URL) -> String? {
        guard var settings = readSettings(folder) else { return "\(ClaudeConfig.name(folder))/settings.json isn't valid JSON." }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for (event, value) in hooks {
            let groups = (value as? [[String: Any]] ?? []).filter { !isOurs($0) }
            hooks[event] = groups.isEmpty ? nil : groups
        }
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        if hasOurStatusLine(settings) { settings["statusLine"] = nil }
        do { try write(settings, to: folder) } catch { return error.localizedDescription }
        return nil
    }

    // MARK: -

    private static func isOurs(_ group: [String: Any]) -> Bool {
        (group["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String ?? "").contains(marker) }
    }

    private static func hasOurStatusLine(_ settings: [String: Any]) -> Bool {
        ((settings["statusLine"] as? [String: Any])?["command"] as? String ?? "").contains("claudebar")
    }

    /// The file itself when it's a link (folders can share one settings.json), so writing keeps the link.
    private static func settingsURL(_ folder: URL) -> URL {
        folder.appendingPathComponent("settings.json").resolvingSymlinksInPath()
    }

    /// An empty dictionary when there's no settings.json yet; nil when it isn't JSON.
    private static func readSettings(_ folder: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: settingsURL(folder)) else { return [:] }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func write(_ settings: [String: Any], to folder: URL) throws {
        let settingsURL = settingsURL(folder)
        try FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = try JSONSerialization.data(withJSONObject: settings,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        try data.write(to: settingsURL, options: .atomic)
    }

    private static func copyScripts() throws {
        guard let source = Bundle.main.resourceURL?.appendingPathComponent("ClaudeHooks") else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: hookDir, withIntermediateDirectories: true)
        for name in [hookScript, statusScript] {
            // Read first and swapped in whole: every connected folder runs these, so a failure
            // mustn't leave them missing.
            let target = hookDir.appendingPathComponent(name)
            try Data(contentsOf: source.appendingPathComponent(name)).write(to: target, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        }
    }
}
