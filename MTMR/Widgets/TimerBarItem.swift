//
//  TimerBarItem.swift
//  Stripe
//
//  A countdown timer and stopwatch, simpler than the Pomodoro.
//
//    { "type": "timer" }
//    { "type": "timer", "presets": [5, 10, 25], "stopwatch": true }
//
//  Tap while idle: the lengths open across the bar ("presets", in minutes;
//  5, 10 and 25 by default), and "Stopwatch" unless "stopwatch" is false.
//  Picking one starts it. While running, a tap pauses or resumes and a hold
//  stops it. When a countdown ends it chimes and shows Done until tapped.
//
//  There's one timer (TimerClock), so it keeps running while the bar is
//  rebuilt (an app switch, a preset reload); every timer key shows it.
//

import AppKit

final class TimerBarItem: CustomButtonTouchBarItem, TearDownable {
    private let presets: [Double]
    private let stopwatch: Bool
    private let closeSide: Align
    private var observer: NSObjectProtocol?

    init(identifier: NSTouchBarItem.Identifier, presets: [Double], stopwatch: Bool, closeSide: Align) {
        self.presets = presets
        self.stopwatch = stopwatch
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.tapped() })
        actions.append(ItemAction(trigger: .longTap) { TimerClock.shared.stop() })
        observer = NotificationCenter.default.addObserver(forName: TimerClock.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        if let observer = observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    override var style: ItemStyle {
        didSet { refresh() }
    }

    private func tapped() {
        let clock = TimerClock.shared
        switch clock.state {
        case .idle:
            var choices = presets.map { minutes in
                ChoiceBar.Choice(caption: "Timer", value: TimerBarItem.lengthValue(minutes * 60),
                                 action: { TimerClock.shared.start(seconds: minutes * 60) })
            }
            if stopwatch {
                choices.append(ChoiceBar.Choice(caption: "Stopwatch", value: ChoiceBar.text("Start"),
                                                action: { TimerClock.shared.startStopwatch() }))
            }
            ChoiceBar(choices: choices, closeSide: closeSide).open()
        case .done:
            clock.stop()
        default:
            clock.pauseOrResume()
        }
    }

    /// "5 min" as a tile value: the figure in white, its unit in gray.
    static func lengthValue(_ seconds: TimeInterval) -> NSAttributedString {
        let parts = TimerClock.lengthName(seconds).split(separator: " ").map(String.init)
        let result = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            let isNumber = Double(part) != nil
            let piece = isNumber ? ChoiceBar.value(part) : ChoiceBar.value("", unit: part)
            if index > 0, isNumber { result.append(NSAttributedString(string: " ")) }
            result.append(piece)
        }
        return result
    }

    private func refresh() {
        let clock = TimerClock.shared
        let readouts = theme.readouts
        let running: Bool
        switch clock.state {
        case .idle:
            running = false
            attributedTitle = NSAttributedString()
            image = style.symbol == nil ? stripeSymbol("timer") : style.symbolImage
        case let .counting(end, total):
            running = true
            let left = max(0, end.timeIntervalSinceNow)
            image = TimerBarItem.ring(remaining: left / total, color: readouts.timer)
            attributedTitle = StripeReadout.figure(TimerClock.clock(left))
        case let .paused(left, total):
            running = true
            image = TimerBarItem.ring(remaining: left / total, color: StripeReadout.dim)
            attributedTitle = StripeReadout.figure(TimerClock.clock(left), color: StripeReadout.dim)
        case let .stopwatch(start):
            running = true
            image = stripeSymbol("stopwatch")?.tinted(readouts.timer)
            attributedTitle = StripeReadout.figure(TimerClock.clock(-start.timeIntervalSinceNow, up: false))
        case let .stopwatchPaused(elapsed):
            running = true
            image = stripeSymbol("stopwatch")?.tinted(StripeReadout.dim)
            attributedTitle = StripeReadout.figure(TimerClock.clock(elapsed, up: false), color: StripeReadout.dim)
        case .done:
            running = false
            image = stripeSymbol("checkmark.circle.fill")?.tinted(readouts.timerDone)
            attributedTitle = StripeReadout.figure("Done", color: readouts.timerDone)
        }
        // Room for "00:00", so the key doesn't jump each second (an hour or more is wider).
        minimumTitleWidth = attributedTitle.length > 0 ? ceil(StripeReadout.figure("00:00").size().width) : 0
        setBuiltInActive(running)
    }

    private static func ring(remaining: Double, color: NSColor) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let inset = rect.insetBy(dx: 1.5, dy: 1.5)
            let track = NSBezierPath(ovalIn: inset)
            track.lineWidth = 2.4
            NSColor(white: 1, alpha: 0.22).setStroke()
            track.stroke()
            guard remaining > 0 else { return true }
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: rect.midX, y: rect.midY), radius: inset.width / 2, startAngle: 90,
                          endAngle: 90 - 360 * CGFloat(min(remaining, 1)), clockwise: true)
            arc.lineWidth = 2.4
            arc.lineCapStyle = .round
            color.setStroke()
            arc.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Stripe's one timer, shared by every timer key.
final class TimerClock {
    static let shared = TimerClock()
    static let didChange = Notification.Name("com.ilfforever.stripe.timer")

    enum State {
        case idle
        case counting(end: Date, total: TimeInterval)
        case paused(left: TimeInterval, total: TimeInterval)
        case stopwatch(start: Date)
        case stopwatchPaused(elapsed: TimeInterval)
        case done
    }

    private(set) var state = State.idle {
        didSet { NotificationCenter.default.post(name: TimerClock.didChange, object: nil) }
    }

    private var ticker: RepeatingTimer?

    func start(seconds: TimeInterval) {
        state = .counting(end: Date().addingTimeInterval(seconds), total: max(seconds, 1))
        tick()
    }

    func startStopwatch() {
        state = .stopwatch(start: Date())
        tick()
    }

    func pauseOrResume() {
        switch state {
        case let .counting(end, total): state = .paused(left: max(0, end.timeIntervalSinceNow), total: total)
        case let .paused(left, total): state = .counting(end: Date().addingTimeInterval(left), total: total)
        case let .stopwatch(start): state = .stopwatchPaused(elapsed: -start.timeIntervalSinceNow)
        case let .stopwatchPaused(elapsed): state = .stopwatch(start: Date().addingTimeInterval(-elapsed))
        case .idle, .done: return
        }
        tick()
    }

    func stop() {
        state = .idle
        tick()
    }

    /// While running, redraws once a second (in step with when it started or
    /// resumed, so the shown second changes on time) and ends a countdown. The
    /// timer pauses while the displays sleep and catches up on waking; the
    /// countdown itself goes by the clock, so it still ends on time.
    private func tick() {
        ticker?.invalidate()
        ticker = nil
        switch state {
        case .counting, .stopwatch:
            // Also while a finger is on the bar.
            ticker = RepeatingTimer(interval: 1, tolerance: 0.05, common: true) { [weak self] in self?.fire() }
        default:
            return
        }
    }

    private func fire() {
        if case let .counting(end, _) = state, end.timeIntervalSinceNow <= 0.05 {
            ticker?.invalidate()
            ticker = nil
            state = .done
            NSSound(named: "Glass")?.play()
            return
        }
        NotificationCenter.default.post(name: TimerClock.didChange, object: nil)
    }

    /// "4:05", or "1:02:05" from an hour. A countdown rounds `up` (it shows
    /// 0:01 until it ends); a stopwatch rounds down.
    static func clock(_ seconds: TimeInterval, up: Bool = true) -> String {
        let whole = max(0, Int(up ? seconds.rounded(.up) : seconds.rounded(.down)))
        let hours = whole / 3600, minutes = whole / 60 % 60, secs = whole % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    /// "5 min", "1 h 30 min", or "45 s" under a minute.
    static func lengthName(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "\(Int(seconds)) s" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
