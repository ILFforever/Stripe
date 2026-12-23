//
//  ClaudePresence.swift
//  Stripe
//
//  From Claude Buddy (https://github.com/SyedAliAsghar-512/claude-buddy, MIT),
//  itself built on Touchbar Claude by Janelle Tan (MIT). Kept close to the
//  original so changes there are easy to bring over; generic type names carry a
//  Claude/Mascot prefix so they stay clear of Stripe's own.
//

import Cocoa
import Darwin

/// Is Claude running? The Claude desktop app, or Claude Code in a terminal (or an editor).
/// Touchbar Claude shows itself only while one is, and tucks itself away when they've all quit.
enum ClaudePresence {
    /// Hidden testing switch (`defaults write com.touchbarclaude.app ignoreDesktopApp -bool YES`):
    /// count only Claude Code in a terminal, as if the Claude app weren't open.
    static var ignoreDesktop: Bool { UserDefaults.standard.bool(forKey: "ignoreDesktopApp") }

    static func isRunning() -> Bool {
        if !ignoreDesktop,
           !NSRunningApplication.runningApplications(withBundleIdentifier: CommandCatalog.desktopBundleId).isEmpty { return true }
        return cliRunning()
    }

    /// A Claude Code process: the native install (~/.local/share/claude/versions/<version>), any
    /// executable named "claude" (Homebrew, the Claude app's own copy), or Node running the npm package.
    static func cliRunning() -> Bool {
        if let pid = lastFound, isClaudeProcess(pid) { return true }   // still the same one: no need to look again
        lastFound = likelyPids().first(where: isClaudeProcess)
        return lastFound != nil
    }

    /// One call lists every process with its short name; only likely names get a closer look.
    private static func likelyPids() -> [pid_t] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
        let me = getpid()
        return procs.prefix(size / stride).compactMap { p in
            let pid = p.kp_proc.p_pid
            guard pid > 0, pid != me else { return nil }
            let name = withUnsafeBytes(of: p.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            // "claude", "node", or a version number (the native install's binary is named after its version)
            guard name == "claude" || name == "node" || (name.first?.isNumber == true && name.allSatisfy { $0.isNumber || $0 == "." })
            else { return nil }
            return pid
        }
    }

    private static var lastFound: pid_t?

    /// Stripe: the config folders (CLAUDE_CONFIG_DIR) that running Claude Code processes were given.
    static func configFolders() -> Set<String> {
        let key = "CLAUDE_CONFIG_DIR="
        return Set(likelyPids().filter(isClaudeProcess).compactMap { pid in
            environment(pid).first { $0.hasPrefix(key) }.map { String($0.dropFirst(key.count)) }
        }.filter { $0.hasPrefix("/") })
    }

    private static func isClaudeProcess(_ pid: pid_t) -> Bool {
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))   // PROC_PIDPATHINFO_MAXSIZE
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return false }
        let path = String(cString: buf)
        if ignoreDesktop, path.contains("/Claude.app/") || path.contains("/Application Support/Claude/") { return false }
        if isClaude(path) { return true }
        return path.hasSuffix("/node") && arguments(pid).contains { $0.contains("claude-code") || $0.hasSuffix("/claude") }
    }

    /// Whether a process with this short name is running (e.g. "TouchBarServer").
    static func processRunning(named target: String) -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return false }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return false }
        return procs.prefix(size / stride).contains { p in
            withUnsafeBytes(of: p.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } == target
        }
    }

    static func isClaude(_ path: String) -> Bool {
        path.contains("/claude/versions/") || (path as NSString).lastPathComponent == "claude"
    }

    /// A process's command-line arguments.
    private static func arguments(_ pid: pid_t) -> [String] { launch(pid).arguments }

    /// The environment a process was started with ("KEY=value").
    private static func environment(_ pid: pid_t) -> [String] { launch(pid).environment }

    /// KERN_PROCARGS2: argc, exec path, padding, argv, then the environment up to an empty string.
    private static func launch(_ pid: pid_t) -> (arguments: [String], environment: [String]) {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return ([], []) }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return ([], []) }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }   // the executable path
        while i < size, buf[i] == 0 { i += 1 }   // padding
        var out: [String] = []
        while i < size {
            let start = i
            while i < size, buf[i] != 0 { i += 1 }
            if out.count >= argc, i == start { break }
            out.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return (Array(out.prefix(argc)), Array(out.dropFirst(argc)))
    }
}
