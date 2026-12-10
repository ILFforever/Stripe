//
//  ClaudeDesktop.swift
//  Stripe
//
//  From Claude Buddy (https://github.com/SyedAliAsghar-512/claude-buddy, MIT),
//  itself built on Touchbar Claude by Janelle Tan (MIT). Kept close to the
//  original so changes there are easy to bring over; generic type names carry a
//  Claude/Mascot prefix so they stay clear of Stripe's own.
//

import Cocoa

// MARK: - The Claude desktop app's own files (read only)
//
// ~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/local_<id>.json
//   one record per chat in the Code tab: its title, model and the Claude Code session id it runs.
// ~/Library/Application Support/Claude/plan-usage-history.json
//   plan usage the app saw ({"samples": [{"t": ms, "u": {"fh": 5-hour %, "sd": weekly %}}]}).
// claude://code/continue?session=local_<id> opens that chat in the app.

enum DesktopApp {
    struct Chat { var localId: String; var title: String; var model: String; var archived: Bool }

    static let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude")
    private static var byCli: [String: Chat] = [:]
    private static var parsed: [String: (Date, [String], Chat)] = [:]   // file -> (mtime, cli ids, chat)
    private static var lastScan = -1e9

    /// The desktop chat running this Claude Code session, if it is one.
    static func chat(forCli id: String) -> Chat? {
        scanIfNeeded()
        return byCli[id]
    }

    private static func scanIfNeeded() {
        let now = CACurrentMediaTime()
        guard now - lastScan > 3 else { return }
        lastScan = now
        let fm = FileManager.default
        let root = support.appendingPathComponent("claude-code-sessions")
        var seen = Set<String>()
        for a in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            for o in (try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(a).path)) ?? [] {
                let dir = root.appendingPathComponent(a).appendingPathComponent(o)
                for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f.hasPrefix("local_") && f.hasSuffix(".json") {
                    let path = dir.appendingPathComponent(f).path
                    seen.insert(path)
                    guard let m = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { continue }
                    if let p = parsed[path], p.0 == m { continue }
                    guard let data = fm.contents(atPath: path),
                          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let local = j["sessionId"] as? String else { continue }
                    let ids = ["cliSessionId", "lastAssistantCliSessionId"].compactMap { j[$0] as? String }.filter { !$0.isEmpty }
                    let chat = Chat(localId: local, title: j["title"] as? String ?? "",
                                    model: j["model"] as? String ?? "", archived: j["isArchived"] as? Bool ?? false)
                    parsed[path] = (m, ids, chat)
                }
            }
        }
        parsed = parsed.filter { seen.contains($0.key) }
        var map: [String: Chat] = [:]
        for (_, ids, chat) in parsed.values { for id in ids { map[id] = chat } }
        byCli = map
    }

    /// Opens that chat in the Claude app.
    static func open(_ chat: Chat) {
        guard let url = URL(string: "claude://code/continue?session=\(chat.localId)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// The newest plan usage sample the Claude app saved (it saves one at most every few minutes,
    /// whenever it checks your usage). No reset times are stored there.
    ///
    /// Stripe: only a sample for `org` (Claude Code's organization; the app may be logged in to
    /// another account) when one is given, and only while it can still hold: the 5-hour figure for
    /// 5 hours, the weekly one for a day (no reset times are stored, so older figures may be from
    /// before a reset).
    static func planUsage(org: String? = nil, now: Date = Date()) -> AccountUsage? {
        let url = support.appendingPathComponent("plan-usage-history.json")
        guard let data = try? Data(contentsOf: url),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let samples = j["samples"] as? [[String: Any]] else { return nil }
        let mine = samples.filter { sample in
            guard let org = org, !org.isEmpty, let sampleOrg = sample["org"] as? String else { return true }
            return sampleOrg == org
        }
        guard let last = mine.last,
              let t = (last["t"] as? NSNumber)?.doubleValue, let u = last["u"] as? [String: Any] else { return nil }
        var a = AccountUsage(at: Date(timeIntervalSince1970: t / 1000))
        let age = now.timeIntervalSince(a.at)
        if age <= 5 * 3600 { a.fiveHour = (u["fh"] as? NSNumber)?.doubleValue }
        if age <= 24 * 3600 { a.week = (u["sd"] as? NSNumber)?.doubleValue }
        a.fromDesktop = true
        return (a.fiveHour == nil && a.week == nil) ? nil : a
    }

    /// Stripe: when the Claude app last saved its plan usage, to say how old it is when it's too old to show.
    static func lastUsageSample() -> Date? {
        let url = support.appendingPathComponent("plan-usage-history.json")
        guard let data = try? Data(contentsOf: url),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = ((j["samples"] as? [[String: Any]])?.last?["t"] as? NSNumber)?.doubleValue else { return nil }
        return Date(timeIntervalSince1970: t / 1000)
    }

    /// Context window when no status line reported one. Override with
    /// `defaults write com.touchbarclaude.app contextLimit -int 1000000`.
    static func defaultContextLimit(model: String, tokens: Int) -> Int {
        let set = UserDefaults.standard.integer(forKey: "contextLimit")
        if set > 0 { return max(set, tokens) }
        let base = model.lowercased()
        let guess = base.contains("haiku") && !base.contains("[1m]") ? 200_000 : 1_000_000
        return tokens > guess ? 1_000_000 : guess
    }
}

// MARK: - Yes / No at the right of the status page while Claude asks for permission

enum QuickGauges {
    static let width: CGFloat = 92
    static func color(_ pct: Double) -> NSColor {
        pct >= 0.9 ? NSColor(srgbRed: 1, green: 0.36, blue: 0.33, alpha: 1)
            : pct >= 0.7 ? NSColor(srgbRed: 1, green: 0.78, blue: 0.27, alpha: 1)
            : NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)   // Claude clay
    }

    /// While Claude asks for permission: "Yes" (Return) and "No" (Esc) in the gauges' place.
    static func drawAnswerButtons(_ c: CGContext, bounds: CGRect) {
        let x = bounds.maxX - width
        let w = (width - 4) / 2, h = bounds.height - 4
        let font = NSFont.systemFont(ofSize: 12, weight: .bold)
        for (i, (label, color)) in [("✓ Yes", NSColor(srgbRed: 0.30, green: 0.68, blue: 0.36, alpha: 1)),
                                    ("✕ No", NSColor(srgbRed: 0.80, green: 0.30, blue: 0.27, alpha: 1))].enumerated() {
            let r = CGRect(x: x + CGFloat(i) * (w + 4), y: bounds.minY + 2, width: w, height: h)
            color.setFill()
            NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
            let s = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: NSColor.white])
            let sz = s.size()
            s.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
        }
    }
}
