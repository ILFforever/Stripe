//
//  ClaudeStatus.swift
//  Stripe
//
//  What Claude Code is doing, from the files its hooks write to
//  ~/.claude/claudebar (see hooks/). The ClaudeStatusModel of Claude Buddy
//  (https://github.com/SyedAliAsghar-512/claude-buddy, MIT), kept close to the
//  original; one model is shared by every Claude item and the Claude panel.
//

import Cocoa
import QuartzCore

// MARK: - Status model (reads the files the Claude Code hook writes)

final class ClaudeStatusModel {
    static let shared = ClaudeStatusModel()

    struct Session { var id: String; var state: String; var since: Double; var workStart: Double; var updated: Double; var tool: String }

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/claudebar/sessions")
    static let doneHold: Double = 60         // wave the flag this long, then go back to idle
    static let staleWorking: Double = 20 * 60

    private(set) var mood: ClaudeMood = .idle
    private(set) var animStart = CACurrentMediaTime()
    private(set) var sessions: [Session] = []
    private var lastPoll = 0.0
    private var preview: (mood: ClaudeMood, until: Double)?
    /// What a menu preview shows on top of the mood (activity, celebration, night...).
    struct PreviewExtras { var activity: ClaudeActivity? = nil; var celebration: ClaudeCelebration = .normal
        var night = false; var heavy = false; var workSecs: Double = 30 }
    private var previewExtras = PreviewExtras()
    var onMoodChange: ((ClaudeMood) -> Void)?

    func tick() {
        let now = CACurrentMediaTime()
        guard now - lastPoll >= 0.4 else { return }
        lastPoll = now
        sessions = Self.readSessions()
        var m = computeMood()
        if let p = preview {
            if now < p.until { m = p.mood } else { preview = nil }
        }
        answersByKey = waitingSessionId.map { !Self.isWrapped(meta($0)) } ?? true
        setMood(m)
        followConfig()
    }

    private var configSession: String?
    /// Stripe: the account and plan usage shown are those of the config folder the session runs in.
    private func followConfig() {
        guard let sid = focusSession?.id, sid != configSession,
              let folder = meta(sid).first.flatMap(ClaudeConfig.folder(ofTranscript:)) else { return }
        configSession = sid
        guard folder.path != ClaudeConfig.current.path else { return }
        ClaudeConfig.current = folder
        usageCache = nil
        detailCache = nil
    }

    /// Whether the session asking for permission can be answered with Return or Esc.
    private(set) var answersByKey = true

    /// Whether another app runs this session behind its own window (line 8 of the hook's notes).
    static func isWrapped(_ meta: [String]) -> Bool {
        meta.count > 7 && ClaudeConfig.isWrapped(entrypoint: meta[7])
    }

    func startPreview(_ m: ClaudeMood, extras: PreviewExtras = PreviewExtras()) {
        previewExtras = extras
        preview = (m, CACurrentMediaTime() + (m == .done ? 20 : (extras.workSecs > 600 ? 26 : 12)))
        mood = m == .idle ? .working : .idle   // force a change so the animation restarts
        lastPoll = 0
        tick()
    }

    private func setMood(_ m: ClaudeMood) {
        guard m != mood else { return }
        mood = m
        animStart = CACurrentMediaTime()
        onMoodChange?(m)
    }

    private static func readSessions() -> [Session] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let now = Date().timeIntervalSince1970
        var out: [Session] = []
        for f in files where !f.hasPrefix(".") {
            let url = dir.appendingPathComponent(f)
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parts = s.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 4).map(String.init)
            guard parts.count >= 4, let since = Double(parts[1]), let ws = Double(parts[2]), let up = Double(parts[3]) else { continue }
            if now - up > 12 * 3600 { try? fm.removeItem(at: url); continue }   // abandoned session
            out.append(Session(id: f, state: parts[0], since: since, workStart: ws, updated: up, tool: parts.count > 4 ? parts[4] : ""))
        }
        return out
    }

    var working: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "working" && now - $0.updated < Self.staleWorking }
    }
    var waiting: [Session] { sessions.filter { $0.state == "waiting" } }
    var done: [Session] {
        let now = Date().timeIntervalSince1970
        return sessions.filter { $0.state == "done" && now - $0.since < Self.doneHold }
    }

    private func computeMood() -> ClaudeMood {
        if !waiting.isEmpty { return .waiting }
        if !working.isEmpty { return .working }
        if !done.isEmpty { return .done }
        return .idle
    }

    // MARK: Details (shown when you tap the mascot)

    private let reader = TranscriptReader()
    private var detailCache: (at: Double, sid: String?, details: SessionDetails?, limits: ClaudeLimits?)?

    /// The session the bar is currently about: the one driving the mood, else the most recent.
    var focusSession: Session? {
        let group: [Session]
        switch mood {
        case .waiting: group = waiting
        case .working: group = working
        case .done: group = done
        case .idle: group = sessions
        }
        return (group.isEmpty ? sessions : group).max { $0.updated < $1.updated }
    }

    func detailInfo() -> (SessionDetails?, ClaudeLimits?) {
        let now = CACurrentMediaTime()
        let sid = focusSession?.id
        if let c = detailCache, now - c.at < 1, c.sid == sid { return (c.details, c.limits) }
        var d: SessionDetails?
        if let sid {
            let meta = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
            if let lines = (try? String(contentsOf: meta, encoding: .utf8))?.components(separatedBy: "\n"), lines.count > 1 {
                var info = reader.details(transcript: lines[0]) ?? SessionDetails()
                // Lines 5-6 come from the hook; a session last seen by an older hook only has its folder.
                info.project = lines.count > 5 ? lines[4] : (lines[1] as NSString).lastPathComponent
                info.branch = lines.count > 5 ? lines[5] : ""
                d = info
            }
        }
        var l: ClaudeLimits?
        if let sid, let d { l = ClaudeLimits.read(sessionId: sid, details: d) }
        detailCache = (now, sid, d, l)
        return (d, l)
    }

    // MARK: Jump to the session (tap)

    /// Brings the app running the focus session to the front (Terminal, iTerm, VS Code, Claude...).
    func activateFocusApp() {
        if let sid = focusSession?.id { activate(sessionId: sid); return }
        focusApp()?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
    }

    /// Jumps to one session: its own chat in the Claude app, else the app hosting it (Terminal, VS Code...).
    func activate(sessionId sid: String) {
        if let chat = DesktopApp.chat(forCli: sid) { DesktopApp.open(chat); return }
        (Self.hostApp(meta(sid)) ?? focusApp())?.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
    }

    /// Context used by one session, in percent of its window.
    func contextPct(sessionId sid: String) -> Double? {
        let lines = meta(sid)
        guard let path = lines.first, !path.isEmpty, let d = reader.details(transcript: path), d.contextTokens > 0 else { return nil }
        let limit = ClaudeLimits.read(sessionId: sid, details: d)?.contextLimit
            ?? DesktopApp.defaultContextLimit(model: d.model, tokens: d.contextTokens)
        return 100 * Double(d.contextTokens) / Double(limit)
    }

    /// The hook's notes on a session: transcript, cwd, app, ancestor pids, project, branch, project commands.
    func meta(_ sid: String) -> [String] {
        let url = Self.dir.deletingLastPathComponent().appendingPathComponent("meta/\(sid)")
        return (try? String(contentsOf: url, encoding: .utf8))?.components(separatedBy: "\n") ?? []
    }

    /// The GUI app hosting a session: walk up from its first ancestor still alive, else its bundle id.
    private static func hostApp(_ lines: [String]) -> NSRunningApplication? {
        let pids = (lines.count > 3 ? lines[3] : "").split(separator: " ").compactMap { pid_t($0) }
        if let live = pids.first(where: { kill($0, 0) == 0 }), let app = guiApp(above: live) { return app }
        if lines.count > 2, !lines[2].isEmpty {
            return NSRunningApplication.runningApplications(withBundleIdentifier: lines[2]).first
        }
        return nil
    }

    func focusApp() -> NSRunningApplication? {
        if let sid = focusSession?.id, let app = Self.hostApp(meta(sid)) { return app }
        // No session info: fall back to the Claude desktop app if it's open.
        return NSRunningApplication.runningApplications(withBundleIdentifier: CommandCatalog.desktopBundleId).first
    }

    /// Where a slash command should go: the app you're in, if it runs a Claude session (its most
    /// recent one), else the app of the session the bar is about.
    func commandTarget() -> (app: NSRunningApplication?, meta: [String]) {
        if let front = NSWorkspace.shared.frontmostApplication {
            for s in sessions.sorted(by: { $0.updated > $1.updated }) {
                let lines = meta(s.id)
                if Self.hostApp(lines)?.processIdentifier == front.processIdentifier { return (front, lines) }
            }
        }
        return (focusApp(), focusSession.map { meta($0.id) } ?? [])
    }

    private var usageCache: (at: Double, usage: AccountUsage?)?
    /// Plan usage from the newest status line snapshot of any session (account-wide).
    func accountUsage() -> AccountUsage? {
        let now = CACurrentMediaTime()
        if let c = usageCache, now - c.at < 2 { return c.usage }
        let u = AccountUsage.latest()
        usageCache = (now, u)
        return u
    }

    private static func guiApp(above pid: pid_t) -> NSRunningApplication? {
        var p = pid
        for _ in 0..<20 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular { return app }
            p = parentPid(p)
        }
        return nil
    }

    private static func parentPid(_ pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: Text for the bar

    func scene() -> MascotScene {
        let t = CACurrentMediaTime() - animStart
        let now = Date().timeIntervalSince1970
        let isPreview = preview != nil
        let x = previewExtras
        var heavy = isPreview ? x.heavy : false
        if !isPreview, let pct = focusContextPct() { heavy = pct >= 80 }
        switch mood {
        case .idle:
            let night = isPreview ? x.night : Self.isNight()
            var sc = MascotScene(mood: .idle, t: t, title: night ? "Sleeping" : "Ready",
                           subtitle: night ? "Waiting for your prompt · zzz" : "Waiting for your prompt")
            sc.night = night; sc.heavy = heavy
            return sc
        case .waiting:
            let n = waiting.count
            var sc = MascotScene(mood: .waiting, t: t, title: "Needs you",
                           subtitle: n > 1 ? "\(n) sessions are asking for permission" : "Claude is asking for permission")
            sc.heavy = heavy
            return sc
        case .working:
            let dots = String(repeating: ".", count: Int(t * 2.5) % 4)
            let w = working.sorted { $0.updated > $1.updated }
            var sub: String
            var activity = ClaudeActivity.build, workSecs = 0.0
            if let s = w.first, !isPreview {
                activity = ClaudeActivity.from(tool: s.tool)
                workSecs = now - s.workStart
                sub = "\(Self.label(for: s.tool)) · \(Self.duration(workSecs))"
                if w.count > 1 { sub += " · \(w.count) sessions" }
            } else {
                activity = x.activity ?? .build
                workSecs = x.workSecs + t
                sub = "\(Self.label(for: Self.sampleTool(activity))) · \(Self.duration(t))"
            }
            if heavy { sub = "Context nearly full · " + sub }
            // A new spinner verb every few seconds, starting somewhere different each prompt.
            let seed = Int(working.first?.workStart ?? 0) % SpinnerVerbs.all.count
            let verb = SpinnerVerbs.all[(seed + Int(t / 3.2) * 11) % SpinnerVerbs.all.count]  // 11 is coprime with the count, so every verb comes up
            var sc = MascotScene(mood: .working, t: t, title: verb + dots, subtitle: sub)
            sc.activity = activity; sc.workSecs = workSecs; sc.heavy = heavy
            return sc
        case .done:
            var sub = "All finished"
            var cel = isPreview ? x.celebration : .normal
            if let s = done.max(by: { $0.since < $1.since }), !isPreview, s.workStart > 0, s.since > s.workStart {
                sub = "Finished in \(Self.duration(s.since - s.workStart))"
                cel = celebration(sessionId: s.id, since: s.workStart)
            }
            switch cel {
            case .push: sub = "Pushed · " + sub
            case .commit: sub = "Committed · " + sub
            case .tests: sub = "Tests passed · " + sub
            case .normal: break
            }
            var sc = MascotScene(mood: .done, t: t, title: "Done!", subtitle: sub)
            sc.celebration = cel
            return sc
        }
    }

    static func sampleTool(_ a: ClaudeActivity) -> String {
        switch a {
        case .build: return "mcp__x"; case .read: return "Read"; case .write: return "Edit"
        case .command: return "Bash"; case .web: return "WebFetch"; case .search: return "Grep"
        case .agent: return "Agent"; case .think: return ""
        }
    }

    /// 11 pm to 6 am (switch off with `defaults write com.touchbarclaude.app nightMode -bool NO`).
    static func isNight() -> Bool {
        guard UserDefaults.standard.object(forKey: "nightMode") as? Bool ?? true else { return false }
        let h = Calendar.current.component(.hour, from: Date())
        return h >= 23 || h < 6
    }

    /// Context of the session the bar is about, in percent.
    func focusContextPct() -> Double? {
        let (d, l) = detailInfo()
        guard let d, d.contextTokens > 0, let lim = l?.contextLimit, lim > 0 else { return nil }
        return 100 * Double(d.contextTokens) / Double(lim)
    }

    /// The session asking for permission (the newest one, if several).
    var waitingSessionId: String? { waiting.max { $0.updated < $1.updated }?.id }

    /// A few characters for small spaces (the island's right side): time at work, "!" or "✓".
    func shortStatus() -> (String, NSColor) {
        switch mood {
        case .idle: return ("", .clear)
        case .waiting: return ("!", NSColor(srgbRed: 1, green: 0.62, blue: 0.2, alpha: 1))
        case .done: return ("✓", NSColor(srgbRed: 0.45, green: 0.85, blue: 0.5, alpha: 1))
        case .working:
            let secs: Double
            if preview == nil, let s = working.max(by: { $0.updated < $1.updated }) {
                secs = Date().timeIntervalSince1970 - s.workStart
            } else {
                secs = CACurrentMediaTime() - animStart
            }
            let s = Int(max(0, secs))
            return (s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m" : "\(s / 3600)h", NSColor(white: 1, alpha: 0.8))
        }
    }

    /// The app that hosts a session (the Claude app for its chats).
    func hostApp(sessionId sid: String) -> NSRunningApplication? {
        if DesktopApp.chat(forCli: sid) != nil {
            return NSRunningApplication.runningApplications(withBundleIdentifier: CommandCatalog.desktopBundleId).first
        }
        return Self.hostApp(meta(sid)) ?? focusApp()
    }

    private var celebrationCache: [String: (at: Double, kind: ClaudeCelebration)] = [:]
    /// What a finished turn achieved, from the events the hook logged (git push, commit, passing tests).
    func celebration(sessionId sid: String, since: Double) -> ClaudeCelebration {
        let now = CACurrentMediaTime()
        if let c = celebrationCache[sid], now - c.at < 2 { return c.kind }
        let url = Self.dir.deletingLastPathComponent().appendingPathComponent("events/\(sid)")
        var best = ClaudeCelebration.normal
        let rank: [ClaudeCelebration: Int] = [.normal: 0, .tests: 1, .commit: 2, .push: 3]
        for line in ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 2, let ts = Double(parts[1]), ts >= since - 1 else { continue }
            let k: ClaudeCelebration = parts[0] == "push" ? .push : parts[0] == "commit" ? .commit : parts[0] == "tests" ? .tests : .normal
            if rank[k]! > rank[best]! { best = k }
        }
        celebrationCache[sid] = (now, best)
        return best
    }

    static func label(for tool: String) -> String {
        switch tool {
        case "": return "Thinking"
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing files"
        case "Read": return "Reading files"
        case "Grep", "Glob", "LS": return "Searching the code"
        case "WebFetch", "WebSearch": return "Browsing the web"
        case "Task", "Agent": return "Running a subagent"
        case "TodoWrite": return "Planning"
        default: return tool.hasPrefix("mcp__") ? "Using a tool" : tool
        }
    }

    static func duration(_ s: Double) -> String {
        let s = Int(max(0, s))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}

// MARK: - Spinner verbs (the playful words Claude Code shows while it works)

enum SpinnerVerbs {
    // Only words of similar width (about 65-86 pt at the title font), so the subtitle column
    // stays tight: no gap left by one very long word, no tiny ones that look lost.
    static let all = [
        "Forging", "Herding", "Stewing", "Brewing", "Ideating", "Crafting", "Honking",
        "Hustling", "Whirring", "Thinking", "Clauding", "Doodling", "Noodling", "Hatching",
        "Finagling", "Churning", "Shucking", "Puttering", "Tinkering", "Moseying", "Conjuring",
        "Mustering", "Wrangling", "Pondering", "Crunching", "Cogitating", "Marinating", "Simmering",
    ]
}

