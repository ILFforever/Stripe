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
//  5, 10, 15, 25 and 45 by default), the last one used marked, and
//  "Stopwatch" unless "stopwatch" is false. Picking one starts it. While
//  running or paused, a tap opens its controls (time left, Pause or Resume,
//  +1 min, Stop) and a hold stops it. When a countdown ends it chimes and
//  shows Done until tapped.
//
//  "design": "today" (default; an icon, a ring and the time while running)
//  or "quiet" (no key, just the time; its panels are plain strips).
//
//  There's one timer (TimerClock), so it keeps running while the bar is
//  rebuilt (an app switch, a preset reload); every timer key shows it.
//

import AppKit

final class TimerBarItem: CustomButtonTouchBarItem, TearDownable {
    /// The key's look (Design canvas, "Timer designs": A and D).
    enum Design: String { case today, quiet }

    private let presets: [Double]
    private let stopwatch: Bool
    private let design: Design
    private let closeSide: Align
    private var observer: NSObjectProtocol?

    /// The length (seconds) started last, marked in the lengths panel.
    private static let lastLengthKey = "timer.lastLength"

    init(identifier: NSTouchBarItem.Identifier, presets: [Double], stopwatch: Bool, design: Design = .today, closeSide: Align) {
        self.presets = presets
        self.stopwatch = stopwatch
        self.design = design
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        if design == .quiet, theme.stripeWidgets { isBordered = false }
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
        switch TimerClock.shared.state {
        case .idle: openLengths()
        case .done: TimerClock.shared.stop()
        default: openControls()
        }
    }

    /// The lengths to start, the last one used marked, and the stopwatch.
    private func openLengths() {
        let last = UserDefaults.standard.double(forKey: TimerBarItem.lastLengthKey)
        let quiet = design == .quiet
        var choices = presets.map { minutes -> ChoiceBar.Choice in
            let seconds = minutes * 60
            let start = {
                UserDefaults.standard.set(seconds, forKey: TimerBarItem.lastLengthKey)
                TimerClock.shared.start(seconds: seconds)
            }
            if quiet { return ChoiceBar.Choice(caption: "", value: TimerBarItem.lengthValue(seconds), action: start) }
            // Whole minutes under an hour read as a number under "MINUTES".
            let wholeMinutes = minutes < 60 && minutes == minutes.rounded()
            return ChoiceBar.Choice(caption: wholeMinutes ? "Minutes" : "Timer",
                                    value: wholeMinutes ? ChoiceBar.value(String(Int(minutes))) : TimerBarItem.lengthValue(seconds),
                                    mark: seconds == last ? "Last" : nil, action: start)
        }
        if stopwatch {
            choices.append(quiet
                ? ChoiceBar.Choice(caption: "", value: ChoiceBar.text("Stopwatch"), action: { TimerClock.shared.startStopwatch() })
                : ChoiceBar.Choice(caption: "Stopwatch", value: ChoiceBar.text("Start"), action: { TimerClock.shared.startStopwatch() }))
        }
        ChoiceBar(choices: choices, closeSide: closeSide, strip: quiet).open()
    }

    /// A running or paused timer's controls: time left (live), pause or resume, a minute more, stop.
    private func openControls() {
        let clock = TimerClock.shared
        let orange = theme.readouts.timer
        var countdown = false, paused = false
        switch clock.state {
        case .counting: countdown = true
        case .paused: countdown = true; paused = true
        case .stopwatchPaused: paused = true
        default: break
        }
        let status = ChoiceBar.Choice(
            caption: countdown ? "Timer" : "Stopwatch", value: TimerBarItem.statusValue(),
            mark: paused ? "Paused" : "Running", markColor: paused ? StripeReadout.dim : orange,
            live: { TimerBarItem.statusValue() })
        var choices = [status]
        choices.append(ChoiceBar.Choice(caption: "", value: paused ? ChoiceBar.control("play.fill", "Resume") : ChoiceBar.control("pause.fill", "Pause"),
                                        action: { TimerClock.shared.pauseOrResume() }))
        if countdown {
            choices.append(ChoiceBar.Choice(caption: "", value: ChoiceBar.control("plus", "1 min"), action: { TimerClock.shared.add(seconds: 60) }))
        }
        choices.append(ChoiceBar.Choice(caption: "", value: ChoiceBar.control("stop.fill", countdown ? "Stop" : "Reset", color: theme.readouts.critical),
                                        action: { TimerClock.shared.stop() }))
        ChoiceBar(choices: choices, closeSide: closeSide, strip: design == .quiet).open()
    }

    /// "4:59 of 5:00", or the stopwatch's time.
    private static func statusValue() -> NSAttributedString {
        switch TimerClock.shared.state {
        case let .counting(end, total):
            return ChoiceBar.value(TimerClock.clock(max(0, end.timeIntervalSinceNow)), unit: "of " + TimerClock.clock(total))
        case let .paused(left, total):
            return ChoiceBar.value(TimerClock.clock(left), unit: "of " + TimerClock.clock(total))
        case let .stopwatch(start):
            return ChoiceBar.value(TimerClock.clock(-start.timeIntervalSinceNow, up: false))
        case let .stopwatchPaused(elapsed):
            return ChoiceBar.value(TimerClock.clock(elapsed, up: false))
        case .idle, .done:
            return ChoiceBar.text("Stopped", dim: true)
        }
    }

    /// "5 min" as a tile value: the figure in white, its unit in gray.
    static func lengthValue(_ seconds: TimeInterval) -> NSAttributedString {
        let parts = TimerClock.lengthName(seconds).split(separator: " ").map(String.init)
        let result = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            let isNumber = Double(part) != nil
            let piece = isNumber ? ChoiceBar.value(part) : ChoiceBar.value("", unit: part)
            if index > 0 { result.append(NSAttributedString(string: " ")) }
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
        if design == .quiet, theme.stripeWidgets {
            // Just the time while it runs; a dim icon at rest.
            switch clock.state {
            case .idle:
                image = style.symbol == nil ? stripeSymbol("timer")?.tinted(StripeReadout.dim) : style.symbolImage
            case .done:
                image = nil
            default:
                image = nil
                let color: NSColor
                if case .paused = clock.state { color = StripeReadout.dim } else if case .stopwatchPaused = clock.state { color = StripeReadout.dim } else { color = readouts.timer }
                attributedTitle = NSAttributedString(string: attributedTitle.string, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .semibold), .foregroundColor: color,
                ])
            }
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

    /// More time on a countdown, running or paused.
    func add(seconds: TimeInterval) {
        switch state {
        case let .counting(end, total): state = .counting(end: end.addingTimeInterval(seconds), total: total + seconds)
        case let .paused(left, total): state = .paused(left: left + seconds, total: total + seconds)
        default: return
        }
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
