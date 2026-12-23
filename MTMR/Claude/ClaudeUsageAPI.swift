//
//  ClaudeUsageAPI.swift
//  Stripe
//
//  Plan usage for the account Claude Code is logged in to, straight from
//  Anthropic: the numbers /usage shows (5-hour and weekly, with reset times).
//  Uses Claude Code's own login from the Keychain ("Claude Code-credentials"),
//  read through /usr/bin/security like Claude Code does (so macOS doesn't ask),
//  read only: Stripe never refreshes it (that would rotate the refresh token and
//  could sign Claude Code out), so while it has expired Stripe waits for Claude
//  Code to renew it. Each config folder (see ClaudeConfig) has its own login, so
//  answers are kept per folder.
//
//  The endpoint isn't documented and may change; then this returns nothing and
//  the status line's snapshots are used instead (see AccountUsage.latest).
//

import Foundation

enum ClaudeUsageAPI {
    private static let queue = DispatchQueue(label: "com.ilfforever.stripe.claudeUsage")
    private static let lock = NSLock()

    private struct Login {
        var latest: AccountUsage?
        var lastAttempt = Date.distantPast
        var inFlight = false
        /// Until when not to ask again (Keychain access denied, or the endpoint failing).
        var backOffUntil = Date.distantPast
        var token: (value: String, expires: Date)?
        var problem: String?
    }
    private static var logins: [String: Login] = [:]   // by config folder

    /// Why there's nothing, for the Stats page.
    static var problem: String? {
        let folder = ClaudeConfig.current
        lock.lock(); defer { lock.unlock() }
        return logins[folder.path]?.problem
    }

    /// The last answer while it's recent; asks again (in the background) after a minute.
    static func usage(now: Date = Date()) -> AccountUsage? {
        let folder = ClaudeConfig.current
        lock.lock(); defer { lock.unlock() }
        var login = logins[folder.path] ?? Login()
        if !login.inFlight, now.timeIntervalSince(login.lastAttempt) > 60, now > login.backOffUntil {
            login.inFlight = true
            login.lastAttempt = now
            logins[folder.path] = login
            queue.async { fetch(folder) }
        }
        guard let u = login.latest, now.timeIntervalSince(u.at) < 15 * 60 else { return nil }
        return u
    }

    private static func finish(_ folder: URL, _ usage: AccountUsage?, problem why: String?, backOff: TimeInterval = 0) {
        lock.lock(); defer { lock.unlock() }
        var login = logins[folder.path] ?? Login()
        if let usage = usage { login.latest = usage }
        login.problem = why
        login.inFlight = false
        if backOff > 0 { login.backOffUntil = Date().addingTimeInterval(backOff) }
        logins[folder.path] = login
    }

    private static func fetch(_ folder: URL) {
        let access: String
        switch accessToken(folder) {
        case let .success(t): access = t
        case let .failure(why, backOff):
            finish(folder, nil, problem: why, backOff: backOff)
            return
        }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200, let data = data,
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                if status == 401 { lock.lock(); logins[folder.path]?.token = nil; lock.unlock() }
                // Not answering as expected: try again in a while rather than every minute.
                finish(folder, nil, problem: status == 0 ? "Couldn't reach Anthropic" : "Anthropic answered \(status)",
                       backOff: status == 401 ? 60 : 15 * 60)
                return
            }
            var u = AccountUsage(at: Date())
            func window(_ key: String) -> (Double, Double?)? {
                guard let w = o[key] as? [String: Any], let used = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
                let reset = (w["resets_at"] as? String).flatMap(parseDate)?.timeIntervalSince1970
                return (used, reset)
            }
            if let (used, reset) = window("five_hour") { u.fiveHour = used; u.fiveReset = reset }
            if let (used, reset) = window("seven_day") { u.week = used; u.weekReset = reset }
            finish(folder, u.fiveHour == nil && u.week == nil ? nil : u,
                   problem: u.fiveHour == nil && u.week == nil ? "No plan limits on this account" : nil)
        }.resume()
    }

    private enum TokenResult { case success(String), failure(String, TimeInterval) }

    /// Claude Code's access token, read once and kept until it expires.
    private static func accessToken(_ folder: URL) -> TokenResult {
        lock.lock()
        if let t = logins[folder.path]?.token, t.expires > Date().addingTimeInterval(60) { lock.unlock(); return .success(t.value) }
        lock.unlock()
        // Read through /usr/bin/security, as Claude Code itself does: the item trusts that
        // tool, and Claude Code re-creates the item whenever it renews its login, which would
        // drop Stripe from the item's list and ask for your password again each time.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        task.arguments = ["find-generic-password", "-s", ClaudeConfig.keychainService(folder), "-w"]
        let out = Pipe()
        task.standardOutput = out
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return .failure("Couldn't read Claude Code's login", 3600) }
        let item = out.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        switch task.terminationStatus {
        case 0: break
        case 44: return .failure("Claude Code isn't logged in", 5 * 60) // errSecItemNotFound
        default: return .failure("Couldn't read Claude Code's login (\(task.terminationStatus))", 3600)
        }
        guard let o = try? JSONSerialization.jsonObject(with: item) as? [String: Any],
              let oauth = o["claudeAiOauth"] as? [String: Any],
              let access = oauth["accessToken"] as? String, !access.isEmpty else {
            return .failure("Claude Code uses an API key, which has no plan limits", 3600)
        }
        let expires = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
            ?? Date().addingTimeInterval(3600)
        guard expires > Date().addingTimeInterval(60) else {
            return .failure("Claude Code's login has expired; it renews it next time it runs", 5 * 60)
        }
        lock.lock(); logins[folder.path]?.token = (access, expires); lock.unlock()
        return .success(access)
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

/// Whose plan usage the Claude item shows: Claude Code's account, or the Claude
/// app's (they can be logged in to different accounts).
enum ClaudeUsageSource: String {
    case cli, desktop
    /// Set from the Claude item ("usageFrom"); the last one built wins.
    static var current = ClaudeUsageSource.cli
}
