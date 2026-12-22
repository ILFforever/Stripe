//
//  ClaudeBarItem.swift
//  Stripe
//
//  Claude Code on the bar, from Claude Buddy (MIT): a key with Claude's little
//  mascot, animated by what Claude is doing, and a short status beside it:
//  "Ready", how long it has been working, "Needs you" or "Done". A tap opens the
//  Claude panel across the bar (ClaudePanel.swift); holding jumps to the app the
//  session runs in. While Claude asks for permission the panel opens by itself
//  ("openWhenNeeded", on by default) with Yes and No.
//
//    { "type": "claude", "openWhenNeeded": true, "runCommands": false, "panelCloseSide": "right",
//      "usageFrom": "cli" }   // or "desktop": the Claude app's account
//
//  Needs Claude Code's hooks (ClaudeHooks.swift); Settings installs them.
//

import Cocoa

struct ClaudeOptions: Equatable {
    enum Design: String {
        /// The mascot, what Claude is doing, and the details under it (the default).
        case wide
        /// The mascot and a few characters: Ready, the time working, Needs you, Done.
        case compact
    }

    var design = Design.wide
    /// Open the panel by itself while Claude asks for permission.
    var openWhenNeeded = true
    /// Press Return after typing a slash command, rather than leaving it to you.
    var runCommands = false
    /// Which end of the panel the back chevron sits at; nil: the item's side.
    var closeSide: Align?
    /// Whose plan usage Stats shows: Claude Code's account or the Claude app's.
    var usageFrom = ClaudeUsageSource.cli
}

final class ClaudeBarItem: CustomButtonTouchBarItem, TearDownable {
    override class var spokenName: String? { "Claude" }
    override var spokenReading: String? {
        let scene = model.scene()
        return [scene.title, scene.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private let options: ClaudeOptions
    private let model = ClaudeStatusModel.shared
    private var subscription: ClaudeTicker.Subscription?
    private var observer: NSObjectProtocol?

    private static let mascotSize = NSSize(width: 30, height: 24)
    /// The wide key's picture: the mascot and two lines, as wide as they need.
    private var picture: NSImage?
    private var shownMood: ClaudeMood?
    private static let wideHeight: CGFloat = 28
    /// Where the lines start, after the mascot.
    private static let linesX: CGFloat = 29
    /// While working the verb changes every few seconds; its column fits the longest, so the key holds still.
    private static let workingTitleWidth: CGFloat = SpinnerVerbs.all
        .map { NSAttributedString(string: $0 + "...", attributes: [.font: lineTitleFont]).size().width }.max() ?? 80
    private static let lineTitleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private static let lineDetailFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)

    /// The mascot, and what Claude is doing over the details, drawn fresh each time the key
    /// draws (so the animation only needs a redraw).
    private static func widePicture(_ model: ClaudeStatusModel, width: CGFloat) -> NSImage {
        let picture = NSImage(size: NSSize(width: width, height: wideHeight), flipped: true) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            // The mascot's drawing has a few points of margin of its own on the left; the key's padding is enough.
            let mascot = NSRect(x: -4, y: (rect.height - mascotSize.height) / 2, width: mascotSize.width, height: mascotSize.height)
            let scene = model.scene()
            MascotRenderer.draw(c, bounds: mascot, scene: scene, compact: true)
            drawLines(scene, detail: scene.subtitle, mood: model.mood, in: rect, after: linesX)
            return true
        }
        picture.cacheMode = .never
        return picture
    }

    /// What Claude is doing over the details, e.g. "Brewing..." over "Running a command · 2m 10s".
    private static func drawLines(_ scene: MascotScene, detail: String, mood: ClaudeMood, in rect: NSRect, after x: CGFloat) {
        let color: NSColor = mood == .waiting ? amber : mood == .done ? green : .white
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let title = NSAttributedString(string: scene.title, attributes: [.font: lineTitleFont, .foregroundColor: color,
                                                                          .paragraphStyle: para])
        let detail = NSAttributedString(string: detail, attributes: [
            .font: lineDetailFont, .foregroundColor: Theme.current.chrome.secondaryText, .paragraphStyle: para])
        let width = rect.maxX - x
        title.draw(with: NSRect(x: x, y: rect.minY - 1, width: width, height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        detail.draw(with: NSRect(x: x, y: rect.minY + 14.5, width: width, height: 14), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
    static let amber = NSColor(srgbRed: 1, green: 0.62, blue: 0.2, alpha: 1)
    static let green = NSColor(srgbRed: 0.45, green: 0.85, blue: 0.5, alpha: 1)

    init(identifier: NSTouchBarItem.Identifier, options: ClaudeOptions) {
        self.options = options
        ClaudeUsageSource.current = options.usageFrom
        super.init(identifier: identifier, title: "")
        // Drawn fresh every time the key draws, so the animation only needs a redraw.
        let model = self.model
        let wide = options.design == .wide
        let picture = wide ? Self.widePicture(model, width: 120) : NSImage(size: Self.mascotSize, flipped: true) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            MascotRenderer.draw(c, bounds: rect, scene: model.scene(), compact: true)
            return true
        }
        picture.cacheMode = .never
        if wide { self.picture = picture }
        image = picture
        contentPadding = wide ? 2 : 8
        if !wide { minimumTitleWidth = ceil(Self.titleFor("Needs you", color: .white).size().width) }

        let side = options.closeSide ?? .right
        let panelOptions = options
        actions.append(ItemAction(trigger: .singleTap) { ClaudePanel.shared.open(options: panelOptions, side: side) })
        actions.append(ItemAction(trigger: .longTap) { ClaudeStatusModel.shared.activateFocusApp() })

        model.tick()
        showStatus()
        subscription = ClaudeTicker.shared.subscribe(isSeen: { [weak self] in self?.view.isOutOfSight == false }) { [weak self] in
            guard let self = self else { return }
            // Its width keeps up even on a covered card, so the deck needn't resize as the card comes up.
            if !self.view.isOutOfSight { self.view.needsDisplay = true }
            self.showStatus()
        }
        observer = NotificationCenter.default.addObserver(forName: ClaudeTicker.moodChanged, object: nil, queue: .main) {
            [weak self] _ in
            guard let self = self else { return }
            if self.options.openWhenNeeded, self.model.mood == .waiting {
                ClaudePanel.shared.open(options: self.options, side: side, automatically: true)
            }
        }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        subscription = nil
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
    }

    /// The wide key fits its lines: it grows as soon as they need more room, and shrinks
    /// when Claude's state changes or it has room to spare, so it doesn't jiggle every second.
    private func fitWidth() {
        guard let picture = picture else { return }
        let scene = model.scene()
        let title = model.mood == .working ? Self.workingTitleWidth
            : NSAttributedString(string: scene.title, attributes: [.font: Self.lineTitleFont]).size().width
        let detail = NSAttributedString(string: scene.subtitle, attributes: [.font: Self.lineDetailFont]).size().width
        // In steps of 4 points, so a digit more or less doesn't move it.
        let needed = Self.linesX + (ceil(max(title, detail) / 4) * 4) + 2
        let moodChanged = shownMood != model.mood
        shownMood = model.mood
        // Shrinks when the state changes, or once it has more than a little spare room
        // (a second's digit coming and going stays within that).
        let spare = picture.size.width - needed
        guard spare < 0 || (moodChanged && spare != 0) || spare > 12 else { return }
        // A new picture at the new width: resizing one stretches what it draws.
        let resized = Self.widePicture(model, width: needed)
        self.picture = resized
        image = resized
    }

    private func showStatus() {
        fitWidth()
        guard options.design == .compact else { return }
        let (text, color): (String, NSColor)
        switch model.mood {
        case .idle: (text, color) = (ClaudeStatusModel.isNight() ? "Zzz" : "Ready", NSColor(white: 1, alpha: 0.7))
        case .waiting: (text, color) = ("Needs you", Self.amber)
        case .done: (text, color) = ("Done", Self.green)
        case .working: (text, color) = (model.shortStatus().0, .white)
        }
        attributedTitle = Self.titleFor(text, color: color)
    }

    private static func titleFor(_ text: String, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: color,
        ])
    }
}

/// One animation clock for every Claude item and the panel: reads the hooks'
/// files (at most every 0.4 s) and redraws 30 times a second while anything
/// shows Claude, a few times a second while Claude is idle and nobody looks.
final class ClaudeTicker {
    static let shared = ClaudeTicker()
    /// Posted on the main queue when Claude's mood changes (idle, working, waiting, done).
    static let moodChanged = Notification.Name("com.ilfforever.stripe.claudeMoodChanged")

    final class Subscription {
        fileprivate let id = UUID()
        fileprivate let tick: () -> Void
        fileprivate let isSeen: () -> Bool
        fileprivate init(isSeen: @escaping () -> Bool, tick: @escaping () -> Void) {
            self.isSeen = isSeen
            self.tick = tick
        }
        deinit {
            let id = self.id
            DispatchQueue.main.async {
                ClaudeTicker.shared.subscribers.removeAll { $0.id == id }
                ClaudeTicker.shared.reschedule()
            }
        }
    }

    private struct Weak { let id: UUID; weak var subscription: Subscription? }
    private var subscribers: [Weak] = []
    private var timer: Timer?
    private var interval: TimeInterval = 0

    private init() {
        ClaudeStatusModel.shared.onMoodChange = { _ in
            NotificationCenter.default.post(name: ClaudeTicker.moodChanged, object: nil)
        }
        // Nothing to animate (or poll the hooks' files for) while the displays sleep.
        NotificationCenter.default.addObserver(forName: BarActivity.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.reschedule()
            if BarActivity.shared.isAwake { self?.fire() }
        }
        // A deck turned: animate again at once, or stop. Not from inside the deck's own move.
        NotificationCenter.default.addObserver(forName: CardPlate.coverChanged, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.reschedule() }
        }
    }

    /// `isSeen`: whether what it animates is in sight. While nothing is, ticks come
    /// only often enough to notice a change of mood.
    func subscribe(isSeen: @escaping () -> Bool = { true }, _ tick: @escaping () -> Void) -> Subscription {
        let s = Subscription(isSeen: isSeen, tick: tick)
        subscribers.append(Weak(id: s.id, subscription: s))
        reschedule()
        return s
    }

    private func reschedule() {
        subscribers.removeAll { $0.subscription == nil }
        let wanted: TimeInterval = subscribers.isEmpty || !BarActivity.shared.isAwake ? 0
            : !subscribers.contains { $0.subscription?.isSeen() == true } ? 0.5
            : (ClaudeStatusModel.shared.mood == .idle && !ClaudePanel.shared.isOpen ? 1.0 / 12 : 1.0 / 30)
        guard wanted != interval else { return }
        interval = wanted
        timer?.invalidate()
        timer = nil
        guard wanted > 0 else { return }
        let t = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in self?.fire() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func fire() {
        ClaudeStatusModel.shared.tick()
        for s in subscribers { s.subscription?.tick() }
        reschedule()
    }
}

extension MascotRenderer {
    /// The mascot at rest: Claude Code's icon in Settings and the panel's Status button.
    static let icon: NSImage = NSImage(size: NSSize(width: 26, height: 18), flipped: true) { r in
        guard let c = NSGraphicsContext.current?.cgContext else { return false }
        MascotRenderer.draw(c, bounds: r, scene: MascotScene(mood: .idle, t: 0, title: "", subtitle: ""), compact: true)
        return true
    }
}
