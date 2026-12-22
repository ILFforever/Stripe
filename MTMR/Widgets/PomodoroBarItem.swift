//
//  PomodoroBarItem.swift
//  MTMR
//
//  Created by Daniel Apatin on 10.05.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  A focus timer: a tap starts (or stops) the focus time, a hold the break. A
//  notification comes when either ends, also with the displays asleep.
//
//    { "type": "pomodoro" }
//    { "type": "pomodoro", "workTime": 1500, "restTime": 600, "design": "ready" }
//
//  Times in seconds. "design": "icon" (default), "ready", "stacked" or "pill".
//

import Cocoa

class PomodoroBarItem: CustomButtonTouchBarItem, TearDownable {
    func tearDown() {
        stopTimers()
    }

    override class var spokenName: String? { "Pomodoro" }

    static let identifier = "com.toxblh.mtmr.pomodoro."

    /// Stripe's designs ("design"); the MTMR theme keeps its tomato.
    enum Design: String {
        /// A timer icon; while running, a ring emptying beside the time left.
        case icon
        /// An empty ring and the focus length, so it shows what a tap starts.
        case ready
        /// Two lines: what a tap and a hold start; while running, when it ends.
        case stacked
        /// A dark red "Focus" pill; while running, it fills as the time passes.
        case pill
    }

    /// The Start pill's color while idle (Theme's StripeKeys sets it).
    static let pillColor = Accent.rgb(0x5C1F1B)

    private enum TimeTypes {
        case work
        case rest
        case none
    }

    private let defaultTitle = "🍅 "
    private let workTime: TimeInterval
    private let restTime: TimeInterval
    private var typeTime: TimeTypes = .none {
        didSet { setBuiltInActive(typeTime != .none) }
    }
    /// Redraws the time left once a second; paused while the displays sleep.
    private var ticker: RepeatingTimer?
    /// Ends the countdown and sends its alert on time, displays asleep or not.
    private var deadline: DeadlineTimer?
    private var end: Date?

    private var timeLeft: Int = 0
    private var timeLeftString: String {
        return String(format: "%.2i:%.2i", timeLeft / 60, timeLeft % 60)
    }

    private let design: Design

    init(identifier: NSTouchBarItem.Identifier, workTime: TimeInterval, restTime: TimeInterval, design: Design = .icon) {
        self.workTime = workTime
        self.restTime = restTime
        self.design = design
        super.init(identifier: identifier, title: defaultTitle)
        if design == .stacked, theme.stripeWidgets { contentPadding = 10 } // room around the two lines
        showIdle()
        // Measured again whenever the key is rebuilt, e.g. once the preset's style is applied.
        finishViewConfiguration = { [weak self] in self?.holdWidth() }
        holdWidth()
        actions.append(contentsOf: [
            ItemAction(trigger: .singleTap) { [weak self] in self?.startStopWork() },
            ItemAction(trigger: .longTap) { [weak self] in self?.startStopRest() }
        ])
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func startStopWork() {
        typeTime = .work
        startStopTimer()
    }

    func startStopRest() {
        typeTime = .rest
        startStopTimer()
    }

    private func startStopTimer() {
        end == nil ? start() : reset()
    }

    private func start() {
        let end = Date().addingTimeInterval(TimeInterval(Int(typeTime == .work ? workTime : restTime)))
        self.end = end
        ticker = RepeatingTimer(interval: 1, tolerance: 0.1, common: true) { [weak self] in self?.tick() }
        deadline = DeadlineTimer(at: end) { [weak self] in self?.finish() }
        tick()

        NSSound.beep()
    }

    private func finish() {
        if typeTime != .none {
            sendNotification()
        }

        reset()
    }

    private func reset() {
        typeTime = .none
        stopTimers()
        showIdle()
    }

    private func stopTimers() {
        ticker?.invalidate()
        ticker = nil
        deadline?.invalidate()
        deadline = nil
        end = nil
    }

    /// The whole seconds shown before `end`: 0 through its last second.
    static func secondsLeft(until end: Date, now: Date = Date()) -> Int {
        max(0, Int(end.timeIntervalSince(now).rounded(.down)))
    }

    /// The idle look in the chosen design; MTMR: the tomato.
    private func showIdle() {
        guard theme.stripeWidgets else {
            title = defaultTitle
            return
        }
        activeFill = nil
        switch design {
        case .icon:
            title = ""
            if style.symbol == nil { image = stripeSymbol("timer") }
        case .ready:
            image = StripeReadout.countdownRing(remaining: 0, color: Accent.red, track: NSColor(white: 1, alpha: 0.35))
            attributedTitle = StripeReadout.figure(PomodoroBarItem.clock(workTime), color: StripeReadout.dim)
        case .stacked:
            if style.symbol == nil { image = stripeSymbol("timer")?.tinted(Accent.red) }
            attributedTitle = StripeReadout.twoLines("Focus \(PomodoroBarItem.minutes(workTime))",
                                                     "Hold: \(PomodoroBarItem.minutes(restTime)) break", bottomFont: .systemFont(ofSize: 9))
        case .pill:
            if style.symbol == nil {
                image = NSImage.symbol("play.fill", size: 10, weight: .bold, color: Accent.rgb(0xFF6961))
            }
            let text = NSMutableAttributedString(string: "Focus", attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white,
            ])
            text.append(NSAttributedString(string: " \(Int(workTime / 60))", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .regular), .foregroundColor: StripeReadout.dim,
            ]))
            attributedTitle = text
        }
    }

    /// The running look in the chosen design; red while working, green resting.
    private func showRunning() {
        guard theme.stripeWidgets else {
            title = defaultTitle + " " + timeLeftString
            return
        }
        let total = max(typeTime == .work ? workTime : restTime, 1)
        let remaining = Double(timeLeft) / total
        let color = typeTime == .rest ? Accent.green : Accent.red
        switch design {
        case .icon, .ready:
            image = StripeReadout.countdownRing(remaining: remaining, color: color)
            attributedTitle = StripeReadout.figure(timeLeftString)
        case .stacked:
            image = StripeReadout.countdownRing(remaining: remaining, color: color)
            let end = DateFormatter.localizedString(from: Date().addingTimeInterval(TimeInterval(timeLeft)),
                                                    dateStyle: .none, timeStyle: .short)
            attributedTitle = StripeReadout.twoLines("\(timeLeftString) left", "\(typeTime == .rest ? "Break" : "Focus") · ends \(end)",
                                                     topFont: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                                                     bottomFont: .systemFont(ofSize: 9))
        case .pill:
            image = nil
            attributedTitle = StripeReadout.figure(timeLeftString)
            activeFill = progressFill(done: 1 - remaining, color: color.blended(withFraction: 0.45, of: .black) ?? color)
        }
    }

    private var widthConstraint: NSLayoutConstraint?
    private var measuring = false

    /// Fixes the key at the wider of its idle and running looks, so it doesn't
    /// change size when tapped. The Icon design is left alone: a small
    /// idle key is the point of it.
    private func holdWidth() {
        guard theme.stripeWidgets, design != .icon, !measuring, let button = view as? NSButton else { return }
        measuring = true
        defer { measuring = false }
        showIdle()
        let idle = button.intrinsicContentSize.width
        // The running look at its widest: the longer of the two times.
        let left = timeLeft
        timeLeft = Int(max(workTime, restTime))
        showRunning()
        let running = button.intrinsicContentSize.width
        timeLeft = left
        typeTime == .none ? showIdle() : showRunning()
        widthConstraint?.isActive = false
        // A little slack for the end time, whose width varies with the hour.
        // A fixed width, not a minimum: nothing about a tap (the shorter running
        // text, the press) may move the keys beside it.
        widthConstraint = view.widthAnchor.constraint(equalToConstant: ceil(max(idle, running)) + 4)
        // Just under required, so a "width" set in the preset still wins.
        widthConstraint?.priority = .init(999)
        widthConstraint?.isActive = true
    }

    /// The pill's background: `color` up to `done` of its width, the key's gray after.
    private func progressFill(done: Double, color: NSColor) -> NSColor? {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return nil }
        let image = NSImage(size: size, flipped: false) { rect in
            CustomButtonTouchBarItem.standardKeyColor.setFill()
            rect.fill()
            color.setFill()
            NSRect(x: 0, y: 0, width: rect.width * CGFloat(min(max(done, 0), 1)), height: rect.height).fill()
            return true
        }
        return NSColor(patternImage: image)
    }

    /// "25 min", or "90 s" under a minute.
    private static func minutes(_ seconds: TimeInterval) -> String {
        seconds >= 60 ? "\(Int(seconds / 60)) min" : "\(Int(seconds)) s"
    }

    /// "25:00".
    private static func clock(_ seconds: TimeInterval) -> String {
        String(format: "%.2i:%.2i", Int(seconds) / 60, Int(seconds) % 60)
    }

    private func tick() {
        guard let end = end else { return }
        timeLeft = PomodoroBarItem.secondsLeft(until: end)
        showRunning()
    }

    private func sendNotification() {
        let notification: NSUserNotification = NSUserNotification()
        notification.title = "Pomodoro"
        notification.informativeText = typeTime == .work ? "it's time to rest your mind!" : "It's time to work!"
        notification.soundName = "Submarine"
        NSUserNotificationCenter.default.deliver(notification)
    }
}
