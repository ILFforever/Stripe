//
//  ClaudePanel.swift
//  Stripe
//
//  Tapping the Claude item opens this across the whole bar, like the Battery
//  and CPU pages: Claude Buddy's three pages on a slab, with a page switcher and
//  a back chevron at one end.
//
//    ╭─────────────────────────────────────────────────────────────────────────╮
//    │ [🦀 Brewing...  Running a command · 2m 10s       ][✓ Yes][✕ No] [🦀|/|▮] │ › │
//    ╰─────────────────────────────────────────────────────────────────────────╯
//
//  Status: the mascot and what Claude is doing (tap it to jump to the session),
//  with Yes / No while Claude asks for permission (they bring the session to
//  the front and press Return or Esc), or Open where only a click there answers
//  (apps that wrap Claude Code, such as T3 Code). Commands (/): every slash command; a tap
//  types it into the app running Claude. Stats: account, plan usage (5 hours,
//  week), context, and today's totals, as tiles that drop out right to left
//  when there's no room.
//

import Cocoa

final class ClaudePanel: NSObject, NSTouchBarDelegate {
    static let shared = ClaudePanel()

    enum Page: Int { case status, commands, stats }

    private let identifier = NSTouchBarItem.Identifier("com.ilfforever.stripe.claudePanel")
    private var view: NSView?
    private var options = ClaudeOptions()
    private var page = Page.status
    private var subscription: ClaudeTicker.Subscription?
    private var observer: NSObjectProtocol?
    /// Opened because Claude asked for permission: closes again once that's answered.
    private var openedAutomatically = false
    private let today = TodayStats()

    private var statusView: ClaudeStatusView?
    private var answers: NSView?
    private var openButton: NSView?
    private var commandsPage: ClaudeCommandsPage?
    private var statsView: ClaudeStatsTilesView?
    private var nav: PanelSegments?

    var isOpen: Bool { view != nil }

    func open(options: ClaudeOptions, side: Align, automatically: Bool = false) {
        let model = ClaudeStatusModel.shared
        if isOpen {
            if model.mood == .waiting { setPage(.status) }
            return
        }
        // Something else has the bar (a folder, another panel): only open when asked.
        if automatically, TouchBarController.shared.subBarOwner != nil { return }
        self.options = options
        openedAutomatically = automatically

        let status = ClaudeStatusView(model: model)
        status.onTap = { model.activateFocusApp() }
        statusView = status
        let yes = PanelActionButton(symbol: "checkmark", title: "Yes", tint: NSColor(srgbRed: 0.19, green: 0.55, blue: 0.29, alpha: 1)) { [weak self] in
            self?.answer(approve: true)
        }
        let no = PanelActionButton(symbol: "xmark", title: "No", tint: NSColor(srgbRed: 0.62, green: 0.21, blue: 0.19, alpha: 1)) { [weak self] in
            self?.answer(approve: false)
        }
        let answers = NSStackView(views: [yes, no])
        answers.spacing = 6
        self.answers = answers
        let openButton = PanelActionButton(symbol: "arrow.up.forward.app", title: "Open", tint: NSColor(srgbRed: 0.19, green: 0.55, blue: 0.29, alpha: 1)) {
            guard let sid = model.waitingSessionId else { return }
            model.activate(sessionId: sid)
        }
        self.openButton = openButton

        let commands = ClaudeCommandsPage(frame: .zero)
        commands.wantsLayer = true
        commands.onPick = { [weak self] in self?.send($0) }
        commandsPage = commands
        let stats = ClaudeStatsTilesView(model: model, today: today)
        statsView = stats

        // The pages share one stretching slot.
        let pages = NSView()
        pages.setContentHuggingPriority(.init(1), for: .horizontal)
        pages.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let statusRow = NSStackView(views: [status, answers, openButton])
        statusRow.spacing = 6
        // Like the Battery panel's stretching tile: the bar widens a view only if
        // it (and everything pinned inside it) hugs almost not at all.
        statusRow.setHuggingPriority(.init(1), for: .horizontal)
        commands.setContentHuggingPriority(.init(1), for: .horizontal)
        for v in [statusRow, commands, stats] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            pages.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: pages.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: pages.trailingAnchor),
                v.topAnchor.constraint(equalTo: pages.topAnchor),
                v.bottomAnchor.constraint(equalTo: pages.bottomAnchor),
            ])
        }
        pages.heightAnchor.constraint(equalToConstant: ItemStyle.barHeight).isActive = true

        let nav = PanelSegments([.image(MascotRenderer.icon), .text("/"), .symbol("chart.bar.fill")], names: ["Status", "Commands", "Stats"])
        nav.onChange = { [weak self] index in
            self?.openedAutomatically = false // you've started using it: stays until you close it
            self?.setPage(Page(rawValue: index) ?? .status)
        }
        self.nav = nav

        let slab = PanelSlab(content: PanelRow([pages, nav], back: side) { [weak self] in self?.close() })
        view = slab

        setPage(model.mood == .waiting ? .status : page)
        refresh()
        slab.alphaValue = 0
        TouchBarController.shared.showSubBar(identifiers: [identifier], delegate: self)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            slab.animator().alphaValue = 1
        }
        subscription = ClaudeTicker.shared.subscribe { [weak self] in self?.tick() }
        observer = NotificationCenter.default.addObserver(forName: ClaudeTicker.moodChanged, object: nil, queue: .main) {
            [weak self] _ in self?.moodChanged()
        }
    }

    /// Fades the panel out, then brings back the main bar.
    func close() {
        guard let view = view else { return }
        stop()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            view.animator().alphaValue = 0
        }, completionHandler: {
            TouchBarController.shared.restoreMainBar()
        })
    }

    private func stop() {
        subscription = nil
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        view = nil
        statusView = nil
        answers = nil
        openButton = nil
        commandsPage = nil
        statsView = nil
        nav = nil
    }

    private func tick() {
        // Something else (a preset reload, another panel) took the bar back.
        if isOpen, TouchBarController.shared.subBarOwner !== self {
            stop()
            return
        }
        switch page {
        case .status:
            statusView?.needsDisplay = true
            refresh() // another session may be the one asking now
        case .stats:
            today.refresh(ifOlderThan: 15)
            statsView?.needsDisplay = true
        case .commands: break
        }
    }

    private func refresh() {
        let model = ClaudeStatusModel.shared
        let waiting = model.mood == .waiting
        let byKey = !waiting || model.answersByKey
        // Only when they change: setting them lays the row out again.
        for (view, hidden) in [(answers, !waiting || !byKey), (openButton, !waiting || byKey)] where view?.isHidden != hidden {
            view?.isHidden = hidden
        }
    }

    private func moodChanged() {
        refresh()
        let mood = ClaudeStatusModel.shared.mood
        if mood == .waiting {
            setPage(.status)
        } else if openedAutomatically {
            // Answered (here or in the app): give the bar back after a moment.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self = self, self.openedAutomatically, ClaudeStatusModel.shared.mood != .waiting else { return }
                self.close()
            }
        }
    }

    /// Switches page (debug hooks).
    func show(page: Page) { setPage(page) }

    private func setPage(_ p: Page) {
        page = p
        statusView?.superview?.isHidden = p != .status
        commandsPage?.isHidden = p != .commands
        statsView?.isHidden = p != .stats
        nav?.selected = p.rawValue
        switch p {
        case .commands: loadCommands()
        case .stats:
            today.refresh(ifOlderThan: 5)
            statsView?.needsDisplay = true
        case .status: break
        }
    }

    // MARK: Commands and answers (from Claude Buddy's app delegate)

    /// The commands for the session you'd be typing into (its app decides which built-ins apply).
    private func loadCommands() {
        let target = ClaudeStatusModel.shared.commandTarget()
        let desktop = target.app?.bundleIdentifier == CommandCatalog.desktopBundleId
            || (target.meta.count > 2 && target.meta[2] == CommandCatalog.desktopBundleId)
            // No terminal in the VS Code panel, the Claude app or a wrapper: leave out terminal-only commands.
            || (target.meta.count > 7 && ["claude-vscode", "claude-desktop"].contains(target.meta[7]))
            || ClaudeStatusModel.isWrapped(target.meta)
        let project = target.meta.count > 6 ? target.meta[6].split(separator: " ").map(String.init) : []
        let config = target.meta.first.flatMap(ClaudeConfig.folder(ofTranscript:)) ?? ClaudeConfig.current
        commandsPage?.setCommands(CommandCatalog.load(desktop: desktop, projectCommands: project, config: config))
    }

    /// Types "/name" into the app running Claude (bringing it forward first), and Return if that's on.
    private func send(_ cmd: SlashCommand) {
        guard KeyTyper.allowed else {
            KeyTyper.requestAccess()
            commandsPage?.toast("Allow Stripe in Settings → Privacy & Security → Accessibility, then tap again", seconds: 5)
            return
        }
        guard let app = ClaudeStatusModel.shared.commandTarget().app else {
            commandsPage?.toast("No Claude session found. Start Claude first")
            return
        }
        let text = "/" + cmd.name, run = options.runCommands
        let name = app.localizedName ?? "Claude"
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            app.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        }
        // Only type once that app is really in front, so keystrokes never land somewhere else.
        func attempt(_ n: Int) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                DispatchQueue.main.asyncAfter(deadline: .now() + (n == 0 ? 0 : 0.15)) { [weak self] in
                    KeyTyper.type(text, pressReturn: run) {
                        self?.commandsPage?.toast(run ? "Ran \(text) in \(name)" : "Typed \(text) in \(name). Press Return to run it")
                    }
                }
            } else if n < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
            } else {
                commandsPage?.toast("Couldn't bring \(name) to the front. Click it, then tap again")
            }
        }
        attempt(0)
    }

    /// Answers the permission prompt of the waiting session: Return approves, Esc rejects.
    private func answer(approve: Bool) {
        guard KeyTyper.allowed else { KeyTyper.requestAccess(); return }
        let model = ClaudeStatusModel.shared
        // Another session may have asked since the buttons were drawn.
        guard model.answersByKey, let sid = model.waitingSessionId else { return }
        model.activate(sessionId: sid)
        let target = model.hostApp(sessionId: sid)
        func attempt(_ n: Int) {
            let front = NSWorkspace.shared.frontmostApplication
            if let target = target, front?.processIdentifier == target.processIdentifier {
                // Give the app a moment to show the chat (and its permission card) before the key.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { KeyTyper.press(approve ? 36 : 53) }
            } else if n < 30 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(n + 1) }
            }
        }
        attempt(0)
    }

    // MARK: Views

    func touchBar(_: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == self.identifier, let view = view else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = view
        return item
    }
}

/// The Status page: the mascot and what Claude is doing, on a tile; amber while
/// Claude needs you. A tap jumps to the session.
final class ClaudeStatusView: NSView {
    private let model: ClaudeStatusModel
    var onTap: (() -> Void)?

    init(model: ClaudeStatusModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = Theme.current.chrome.tileRadius
        layer?.masksToBounds = true
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heightAnchor.constraint(equalToConstant: ItemStyle.barHeight).isActive = true
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    override func accessibilityLabel() -> String? {
        let scene = model.scene()
        return "Claude, \(scene.title), \(scene.subtitle)"
    }

    override func accessibilityPerformPress() -> Bool {
        onTap?()
        return true
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    @objc private func tapped() { onTap?() }

    override func draw(_: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let scene = model.scene()
        var fill = CGColor(gray: 1, alpha: 0.1)
        if model.mood == .waiting {
            // Pulses so it's seen from the corner of the eye.
            let k = 0.5 + 0.5 * sin(scene.t * 2 * .pi / 1.2)
            fill = CGColor(srgbRed: 1, green: 0.55, blue: 0.15, alpha: CGFloat(scene.t < 10 ? 0.16 + 0.2 * k : 0.12 + 0.08 * k))
        }
        c.setFillColor(fill)
        c.fill(bounds)
        MascotRenderer.draw(c, bounds: bounds, scene: scene, compact: false)
    }
}

/// The Stats page: tiles like the Battery panel's, laid out left to right;
/// a tile that doesn't fit is left out.
final class ClaudeStatsTilesView: NSView {
    private let model: ClaudeStatusModel
    private let today: TodayStats

    init(model: ClaudeStatusModel, today: TodayStats) {
        self.model = model
        self.today = today
        super.init(frame: .zero)
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func accessibilityValue() -> Any? {
        tiles().map { "\($0.caption) \($0.value)\($0.detail)" }.joined(separator: ", ")
    }

    override var isFlipped: Bool { true }

    private struct Tile {
        var caption: String
        var value: String
        var detail = ""
        var gauge: Double?
        var dim = false
    }

    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
    private static let detailFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private static let gaugeWidth: CGFloat = 44

    private func tiles() -> [Tile] {
        var out: [Tile] = []
        let (details, limits) = model.detailInfo()
        if let u = model.accountUsage() {
            // Reset time when known, else how old the figure is once it's past fresh.
            let age = Date().timeIntervalSince(u.at)
            let asOf = age > ClaudeLimits.freshFor ? " · \(Self.ago(age))" : ""
            func limit(_ name: String, _ used: Double?, _ reset: Double?) {
                guard let used = used else { return }
                out.append(Tile(caption: reset.map { "\(name) · ↻ \(DetailsRenderer.resetIn($0))" } ?? name + asOf,
                                value: "\(Int(used.rounded()))%", gauge: used / 100))
            }
            limit("5 HOURS", u.fiveHour, u.fiveReset)
            limit("WEEK", u.week, u.weekReset)
        } else if ClaudeUsageSource.current == .desktop {
            // The app saves its usage only when it checks it (e.g. Settings › Usage).
            let caption = DesktopApp.lastUsageSample().map { "PLAN USAGE · APP SAVED IT \(Self.ago(Date().timeIntervalSince($0)))" }
                ?? "PLAN USAGE"
            out.append(Tile(caption: caption, value: "", detail: "open Settings › Usage in the Claude app", dim: true))
        } else if let why = ClaudeUsageAPI.problem {
            out.append(Tile(caption: "PLAN USAGE", value: "", detail: why, dim: true))
        } else if case .installed = ClaudeHooks.state(of: ClaudeConfig.current) {
            out.append(Tile(caption: "PLAN USAGE", value: "", detail: "after Claude's next reply", dim: true))
        } else {
            out.append(Tile(caption: "PLAN USAGE", value: "", detail: "connect Claude Code in Settings", dim: true))
        }
        if let d = details, d.contextTokens > 0 {
            if let limit = limits?.contextLimit {
                out.append(Tile(caption: "CONTEXT", value: compactTokens(d.contextTokens), detail: " / \(compactTokens(limit))",
                                gauge: Double(d.contextTokens) / Double(limit)))
            } else {
                out.append(Tile(caption: "CONTEXT", value: compactTokens(d.contextTokens)))
            }
        }
        let t = today.totals
        out.append(Tile(caption: "TODAY", value: compactTokens(t.tokens), detail: " tokens · \(t.prompts) prompts"))
        if let d = details, !d.model.isEmpty {
            out.append(Tile(caption: d.effort.isEmpty ? "MODEL" : "MODEL · \(d.effort.uppercased())", value: d.modelName,
                            detail: d.project.isEmpty ? "" : "  \(d.project)"))
        }
        // Whose usage this is: Claude Code's login, or the Claude app (which names no one locally).
        if ClaudeUsageSource.current == .desktop {
            out.append(Tile(caption: "USAGE FROM", value: "", detail: "Claude app"))
        } else if let a = ClaudeAccount.current() {
            out.append(Tile(caption: a.plan.isEmpty ? "CLAUDE CODE" : "CLAUDE CODE · \(a.plan.uppercased())", value: "", detail: a.name))
        }
        return out
    }

    private static func ago(_ s: Double) -> String {
        let m = Int(s / 60)
        if m < 60 { return "\(m)M AGO" }
        if m < 24 * 60 { return "\(m / 60)H AGO" }
        return "\(m / 1440)D AGO"
    }

    override func draw(_: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let w = DetailsRenderer.width
        var x: CGFloat = 0
        let pad = PanelTile.padding
        for tile in tiles() {
            let content = max(w(tile.caption, PanelTile.captionFont),
                              (tile.gauge == nil ? 0 : Self.gaugeWidth + 6) + w(tile.value, Self.valueFont) + w(tile.detail, Self.detailFont))
            let width = ceil(content) + 2 * pad
            guard x + width <= bounds.width + 0.5 else { break }
            let rect = CGRect(x: x, y: 0, width: width, height: bounds.height)
            let chrome = Theme.current.chrome
            c.setFillColor(chrome.tileFill.cgColor)
            c.addPath(CGPath(roundedRect: rect, cornerWidth: chrome.tileRadius, cornerHeight: chrome.tileRadius, transform: nil))
            c.fillPath()
            DetailsRenderer.text(tile.caption, PanelTile.captionFont, chrome.captionText, at: NSPoint(x: x + pad, y: 3))
            var vx = x + pad
            if let g = tile.gauge {
                DetailsRenderer.gauge(c, x: vx, y: 19, pct: g, width: Self.gaugeWidth)
                vx += Self.gaugeWidth + 6
            }
            DetailsRenderer.text(tile.value, Self.valueFont, .white, at: NSPoint(x: vx, y: 12))
            vx += w(tile.value, Self.valueFont)
            DetailsRenderer.text(tile.detail, Self.detailFont, tile.dim ? chrome.captionText : chrome.secondaryText,
                                 at: NSPoint(x: vx, y: 14))
            x += width + 6
        }
    }
}
