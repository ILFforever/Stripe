//
//  ClaudeStats.swift
//  Stripe
//
//  From Claude Buddy (https://github.com/SyedAliAsghar-512/claude-buddy, MIT),
//  itself built on Touchbar Claude by Janelle Tan (MIT). Kept close to the
//  original so changes there are easy to bring over; generic type names carry a
//  Claude/Mascot prefix so they stay clear of Stripe's own.
//

import Cocoa

// MARK: - The logged-in Claude account

/// Who is logged in to Claude Code, read from ~/.claude.json (re-read only when that file changes).
/// Logging out and in with another account changes it, and the Touch Bar follows.
struct ClaudeAccount: Equatable {
    var uuid: String, name: String, plan: String
    /// Stripe: the organization Claude Code bills to, to match the Claude app's usage samples against.
    var org = ""

    static var configURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] {
            let u = URL(fileURLWithPath: dir).appendingPathComponent(".claude.json")
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return home.appendingPathComponent(".claude.json")
    }

    private static var cache: (stamp: Date?, account: ClaudeAccount?) = (nil, nil)
    private static let lock = NSLock()

    /// nil when logged out (or Claude Code has never logged in).
    static func current() -> ClaudeAccount? {
        lock.lock(); defer { lock.unlock() }
        let url = configURL
        let stamp = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let c = cache.stamp, c == stamp { return cache.account }
        var a: ClaudeAccount?
        if let data = try? Data(contentsOf: url),
           let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let acct = o["oauthAccount"] as? [String: Any], let uuid = acct["accountUuid"] as? String, !uuid.isEmpty {
            let email = acct["emailAddress"] as? String ?? ""
            var name = (acct["displayName"] as? String) ?? (acct["fullName"] as? String) ?? ""
            if name.isEmpty { name = email.split(separator: "@").first.map(String.init) ?? "Claude" }
            let type = (acct["organizationType"] as? String ?? "").lowercased()
            let plan = type.contains("max") ? "Max" : type.contains("pro") ? "Pro"
                : type.contains("team") ? "Team" : type.contains("enterprise") ? "Enterprise" : ""
            a = ClaudeAccount(uuid: uuid, name: name, plan: plan, org: acct["organizationUuid"] as? String ?? "")
        }
        cache = (stamp, a)
        return a
    }

    /// Whether a status line snapshot was saved while this account was logged in. Snapshots from before
    /// this version (no tag) are trusted only while nobody is logged in to check against.
    static func owns(_ snapshot: URL, current: ClaudeAccount? = ClaudeAccount.current()) -> Bool {
        guard let current else { return true }
        let tag = snapshot.deletingPathExtension().appendingPathExtension("account")
        guard let saved = try? String(contentsOf: tag, encoding: .utf8) else { return false }
        return saved.trimmingCharacters(in: .whitespacesAndNewlines) == current.uuid
    }
}

// MARK: - Plan usage, shared by every session

/// Plan usage (5-hour and weekly) is account-wide, so whichever Terminal session's status line saw
/// it last knows it for all sessions, the Claude app's included (the app doesn't run status lines).
struct AccountUsage {
    var fiveHour: Double?, fiveReset: Double?
    var week: Double?, weekReset: Double?
    var at: Date   // when a status line (or the Claude app) last saved it
    var fromDesktop = false

    static let statusDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/status")

    /// The newest of: a Terminal status line snapshot, or the Claude app's own usage sample.
    ///
    /// Stripe: the account is chosen (ClaudeUsageSource). For the Claude app, its own samples. For
    /// Claude Code, Anthropic's answer for its login first; else the newest of the status line and
    /// a Claude app sample for the same organization (the app may be logged in to another account).
    static func latest(now: Date = Date(), dir: URL = statusDir) -> AccountUsage? {
        if ClaudeUsageSource.current == .desktop { return DesktopApp.planUsage(now: now) }
        if let live = ClaudeUsageAPI.usage(now: now) { return live }
        let line = fromStatusLines(now: now, dir: dir)
        guard let app = DesktopApp.planUsage(org: ClaudeAccount.current()?.org, now: now) else { return line }
        guard let line else { return app }
        return app.at > line.at.addingTimeInterval(60) ? app : line
    }

    static func fromStatusLines(now: Date = Date(), dir: URL = statusDir) -> AccountUsage? {
        let account = ClaudeAccount.current()
        for (url, saved) in statusFiles(dir) {
            guard ClaudeAccount.owns(url, current: account), let o = json(url), let rl = o["rate_limits"] as? [String: Any] else { continue }
            func window(_ key: String) -> (Double, Double)? {
                guard let w = rl[key] as? [String: Any], let used = (w["used_percentage"] as? NSNumber)?.doubleValue,
                      let reset = (w["resets_at"] as? NSNumber)?.doubleValue, reset > now.timeIntervalSince1970 else { return nil }
                return (used, reset)
            }
            var u = AccountUsage(at: saved)
            if let (used, reset) = window("five_hour") { u.fiveHour = used; u.fiveReset = reset }
            if let (used, reset) = window("seven_day") { u.week = used; u.weekReset = reset }
            if u.fiveHour != nil || u.week != nil { return u }
        }
        return nil
    }

    /// The context window another session's status line reported for this exact model. Only
    /// trusted for a plain model id (no "[1m]" marker), and never when the context is already past it.
    static func contextLimit(model: String, tokens: Int, dir: URL = statusDir) -> Int? {
        guard !model.isEmpty else { return nil }
        let base = SessionDetails.baseModel(model)
        for (url, _) in statusFiles(dir) {
            guard let o = json(url), let id = (o["model"] as? [String: Any])?["id"] as? String,
                  !id.contains("[1m]"), SessionDetails.baseModel(id) == base,
                  let size = (o["context_window"] as? [String: Any])?["context_window_size"] as? Int,
                  size > 0, tokens <= size else { continue }
            return size
        }
        return nil
    }

    /// Status line snapshots, newest first.
    private static func statusFiles(_ dir: URL) -> [(URL, Date)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { u in (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { (u, $0) } }
            .sorted { $0.1 > $1.1 }
    }

    private static func json(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

// MARK: - Today's totals across every session

/// Tokens, prompts and sessions since midnight, read from all Claude Code transcripts
/// (Terminal and the Claude app alike). Reads only the bytes added since the last pass.
final class TodayStats {
    struct Totals: Equatable { var tokens = 0; var output = 0; var prompts = 0; var sessions = 0 }

    private(set) var totals = Totals()
    private var lastRun = -1e9
    private var busy = false
    private let queue = DispatchQueue(label: "touchbarclaude.todaystats", qos: .utility)

    // Only touched on `queue`.
    private var dayStart = Date.distantPast
    private var startISO = ""
    private var files: [String: (offset: UInt64, tail: Data)] = [:]
    private var replies: [String: (tokens: Int, output: Int)] = [:]   // per API reply, deduped by message id
    private var prompts = Set<String>()
    private var sessionIds = Set<String>()
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    func refresh(ifOlderThan age: Double) {
        let now = CACurrentMediaTime()
        guard !busy, now - lastRun >= age else { return }
        busy = true
        lastRun = now
        queue.async { [weak self] in
            guard let self else { return }
            let t = self.scan()
            DispatchQueue.main.async { self.totals = t; self.busy = false }
        }
    }

    private func scan() -> Totals {
        let start = Calendar.current.startOfDay(for: Date())
        if start != dayStart {   // a new day: start over
            dayStart = start
            startISO = iso.string(from: start)   // transcripts use the same UTC format, so strings compare in time order
            files = [:]; replies = [:]; prompts = []; sessionIds = []
        }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        if let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let url as URL in walk where url.pathExtension == "jsonl" {
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                      let m = v.contentModificationDate, m >= start else { continue }
                read(url)
            }
        }
        var t = Totals()
        for r in replies.values { t.tokens += r.tokens; t.output += r.output }
        t.prompts = prompts.count
        t.sessions = sessionIds.count
        return t
    }

    private func read(_ url: URL) {
        guard let fh = FileHandle(forReadingAtPath: url.path) else { return }
        defer { try? fh.close() }
        var f = files[url.path] ?? (0, Data())
        let size = (try? fh.seekToEnd()) ?? 0
        if size < f.offset { f = (0, Data()) }   // rewritten
        guard size > f.offset else { return }
        try? fh.seek(toOffset: f.offset)
        let new = fh.readDataToEndOfFile()
        f.offset += UInt64(new.count)
        var lines = (f.tail + new).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        f.tail = Data(lines.removeLast())
        files[url.path] = f
        for line in lines where !line.isEmpty { apply(Data(line)) }
    }

    private func apply(_ line: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let ts = o["timestamp"] as? String, ts >= startISO,
              let type = o["type"] as? String, let msg = o["message"] as? [String: Any] else { return }
        let sidechain = (o["isSidechain"] as? Bool) == true
        if type == "assistant" {
            guard let id = msg["id"] as? String, msg["model"] as? String != "<synthetic>",
                  let u = msg["usage"] as? [String: Any] else { return }
            let n = { (k: String) in (u[k] as? Int) ?? 0 }
            let out = n("output_tokens")
            let all = n("input_tokens") + n("cache_read_input_tokens") + n("cache_creation_input_tokens") + out
            let prev = replies[id]
            replies[id] = (max(prev?.tokens ?? 0, all), max(prev?.output ?? 0, out))   // a reply can span several lines
            if !sidechain, let sid = o["sessionId"] as? String { sessionIds.insert(sid) }
        } else if type == "user", !sidechain, (o["isMeta"] as? Bool) != true, (o["isCompactSummary"] as? Bool) != true,
                  let uuid = o["uuid"] as? String, Self.isPrompt(msg["content"]) {
            prompts.insert(uuid)
        }
    }

    /// Something you typed, not a tool result, command output or interruption notice.
    private static func isPrompt(_ content: Any?) -> Bool {
        func typed(_ s: String) -> Bool {
            !(s.hasPrefix("<local-command") || s.hasPrefix("Caveat:") || s.hasPrefix("[Request interrupted")
              || s.hasPrefix("<task-notification") || s.hasPrefix("<system-reminder"))
        }
        if let s = content as? String { return typed(s) }
        guard let parts = content as? [[String: Any]], !parts.contains(where: { $0["type"] as? String == "tool_result" }) else { return false }
        return parts.contains { $0["type"] as? String == "text" && typed($0["text"] as? String ?? "") }
    }
}

