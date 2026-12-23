//
//  ClaudeConfig.swift
//  Stripe
//
//  Claude Code's config folders. It keeps its settings, transcripts and login in
//  ~/.claude unless CLAUDE_CONFIG_DIR says otherwise, which is how apps that run
//  Claude Code (T3 Code, for one) give each account a folder of its own. Hooks
//  have to be in each folder's settings.json; they all write to ~/.claude/claudebar.
//

import CryptoKit
import Foundation

enum ClaudeConfig {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let standard = home.appendingPathComponent(".claude")

    private static let lock = NSLock()
    private static var shown = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]
        .flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil } ?? standard

    /// The folder of the session the bar is about (the last one, while there's none):
    /// whose account and plan usage to show.
    static var current: URL {
        get { lock.lock(); defer { lock.unlock() }; return shown }
        set { lock.lock(); defer { lock.unlock() }; shown = newValue }
    }

    // MARK: Finding them

    private static let connectedKey = "claudeConfigFolders"

    /// ~/.claude, then the others in use: those beside it (~/.claude-work), those running
    /// Claude Code processes were given, and those Stripe was connected to before.
    static func folders() -> [URL] {
        let remembered = (UserDefaults.standard.stringArray(forKey: connectedKey) ?? [])
        return unique([standard] + beside(home) + ClaudePresence.configFolders().union(remembered).filter(isFolder).sorted()
            .map { URL(fileURLWithPath: $0) })
    }

    /// Keeps a folder on the list while nothing runs in it, wherever it is.
    static func remember(_ folder: URL) {
        let known = UserDefaults.standard.stringArray(forKey: connectedKey) ?? []
        guard !known.contains(folder.path) else { return }
        UserDefaults.standard.set(known + [folder.path], forKey: connectedKey)
    }

    /// ~/.claude-something folders Claude Code has run in (they have transcripts).
    static func beside(_ home: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? [])
            .filter { $0.hasPrefix(".claude-") || $0.hasPrefix(".claude_") }
            .sorted()
            .map { home.appendingPathComponent($0) }
            .filter { isFolder($0.appendingPathComponent("projects").path) }
    }

    /// Without the ones that are the same folder by another name.
    static func unique(_ folders: [URL]) -> [URL] {
        var seen = Set<String>()
        return folders.filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }
    }

    private static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    // MARK: What's in them

    /// The folder a session's transcript is in: <folder>/projects/<project>/<session>.jsonl.
    static func folder(ofTranscript path: String) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        let projects = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent()
        guard projects.lastPathComponent == "projects" else { return nil }
        return projects.deletingLastPathComponent()
    }

    /// Where the account is: beside ~/.claude, but inside any other folder.
    static func accountFile(_ folder: URL) -> URL {
        (folder.path == standard.path ? home : folder).appendingPathComponent(".claude.json")
    }

    /// The Keychain item with the login. Other folders' have the start of a hash of their path.
    static func keychainService(_ folder: URL) -> String {
        let name = "Claude Code-credentials"
        guard folder.path != standard.path else { return name }
        let hash = SHA256.hash(data: Data(folder.path.precomposedStringWithCanonicalMapping.utf8))
        return name + "-" + hash.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// As you'd write it: ~/.claude-work.
    static func name(_ folder: URL) -> String { (folder.path as NSString).abbreviatingWithTildeInPath }

    // MARK: Who runs it

    /// Whether another app runs Claude Code behind its own window (T3 Code and others built
    /// on the Agent SDK), from how it was started. Return and Esc don't answer its permission
    /// prompts there (Esc can stop the whole turn), and terminal-only commands don't apply.
    static func isWrapped(entrypoint: String) -> Bool {
        !["", "cli", "claude-vscode", "claude-desktop"].contains(entrypoint)
    }
}
