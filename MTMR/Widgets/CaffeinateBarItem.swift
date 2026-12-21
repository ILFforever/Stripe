//
//  CaffeinateBarItem.swift
//  Stripe
//
//  A toggle that keeps the Mac awake, like `caffeinate`, lit while on.
//
//    { "type": "caffeinate" }
//    { "type": "caffeinate", "display": false, "minutes": 60 }
//    { "type": "caffeinate", "design": "choose" }
//
//  "display" (default true) keeps the screen on too; false only stops the Mac
//  from sleeping. "minutes" turns it off by itself after that long.
//
//  "design" (Design canvas, "Caffeinate designs"):
//  - "today" (default): a cup; on, the key fills brown with a full cup.
//  - "timeLeft": on with an auto-off, the time left sits beside the cup and
//    the brown drains across the key as it runs out.
//  - "choose": a tap opens lengths (30 min, 1 h, 2 h, Until off, While
//    charging) and a hold switches on with no limit. On, it's a brown pill
//    with "Awake" and the time left; a tap opens the time left, +30 min and
//    Turn off. "minutes" isn't used.
//
//  The power assertion belongs to Caffeinate, not to the key, so it stays on
//  while the bar is rebuilt (an app switch, a preset reload). macOS drops it
//  when Stripe quits.
//

import AppKit
import IOKit.ps
import IOKit.pwr_mgt

final class CaffeinateBarItem: CustomButtonTouchBarItem, TearDownable {
    /// The key's look (Design canvas, "Caffeinate designs": A, B and C).
    enum Design: String { case today, timeLeft, choose }

    private let display: Bool
    private let minutes: Double?
    private let design: Design
    private let closeSide: Align
    private var observer: NSObjectProtocol?
    /// Redraws the time left (and the draining fill) while on with an end.
    private var ticker: RepeatingTimer?
    /// Whether the pill rounding is ours (Choose, while on), not the preset's.
    private var addedPill = false

    init(identifier: NSTouchBarItem.Identifier, display: Bool, minutes: Double?, design: Design = .today, closeSide: Align = .right) {
        self.display = display
        self.minutes = minutes
        self.design = design
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        // On a standard key, lit in StripeKeys.toggleColors["caffeinate"] while on.
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.tapped() })
        if design == .choose {
            actions.append(ItemAction(trigger: .longTap) { [weak self] in
                guard let self = self, !Caffeinate.shared.isOn else { return }
                Caffeinate.shared.turnOn(display: self.display, for: nil)
            })
        }
        observer = NotificationCenter.default.addObserver(forName: Caffeinate.didChange, object: nil, queue: .main) { [weak self] _ in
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
        ticker?.invalidate()
        ticker = nil
    }

    // The preset's style replaces the item's after init.
    override var style: ItemStyle {
        didSet { if design != .today { refresh() } }
    }

    private func tapped() {
        let caffeinate = Caffeinate.shared
        switch design {
        case .today, .timeLeft:
            if caffeinate.isOn {
                caffeinate.turnOff()
            } else {
                caffeinate.turnOn(display: display, for: minutes.map { $0 * 60 })
            }
        case .choose:
            caffeinate.isOn ? openControls() : openLengths()
        }
    }

    // MARK: Choose's panels

    /// The lengths to stay awake for.
    private func openLengths() {
        let display = self.display
        let caption = "Keep awake"
        var choices = [30.0, 60, 120].map { minutes -> ChoiceBar.Choice in
            ChoiceBar.Choice(caption: caption, value: TimerBarItem.lengthValue(minutes * 60),
                             action: { Caffeinate.shared.turnOn(display: display, for: minutes * 60) })
        }
        choices.append(ChoiceBar.Choice(caption: caption, value: ChoiceBar.text("Until off"),
                                        action: { Caffeinate.shared.turnOn(display: display, for: nil) }))
        // On battery it can't start: shown faded with "Not charging", and not tappable.
        let charging = !Caffeinate.onBattery
        var whileCharging = ChoiceBar.Choice(caption: charging ? caption : "Not charging", value: ChoiceBar.text("While charging", dim: !charging),
                                             action: charging ? { Caffeinate.shared.turnOnWhileCharging(display: display) } : nil)
        whileCharging.dimmed = !charging
        choices.append(whileCharging)
        ChoiceBar(choices: choices, closeSide: closeSide).open()
    }

    /// While on: the time left (live), half an hour more, and off.
    private func openControls() {
        let timed = Caffeinate.shared.end != nil
        var choices = [ChoiceBar.Choice(caption: "Awake", value: CaffeinateBarItem.statusValue(),
                                        live: timed ? { CaffeinateBarItem.statusValue() } : nil)]
        if timed {
            choices.append(ChoiceBar.Choice(caption: "", value: ChoiceBar.control("plus", "30 min"),
                                            action: { Caffeinate.shared.add(seconds: 30 * 60) }))
        }
        choices.append(ChoiceBar.Choice(caption: "", value: ChoiceBar.control("power", "Turn off", color: theme.readouts.critical),
                                        action: { Caffeinate.shared.turnOff() }))
        ChoiceBar(choices: choices, closeSide: closeSide).open()
    }

    /// "37:12 left", or how it stays on.
    private static func statusValue() -> NSAttributedString {
        let caffeinate = Caffeinate.shared
        if let left = caffeinate.timeLeft { return ChoiceBar.value(TimerClock.clock(left), unit: "left") }
        return ChoiceBar.text(caffeinate.whileCharging ? "While charging" : "Until off")
    }

    // MARK: Key

    /// "37m" under an hour, "1:05" from an hour; minutes rounded up.
    static func shortTimeLeft(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        return minutes < 60 ? "\(minutes)m" : String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    private var brown: NSColor { style.activeBackground ?? StripeKeys.toggleColors["caffeinate"]! }

    private func refresh() {
        let caffeinate = Caffeinate.shared
        let on = caffeinate.isOn
        if style.symbol == nil { image = stripeSymbol(on ? "cup.and.saucer.fill" : "cup.and.saucer") }
        let left = caffeinate.timeLeft
        switch design {
        case .today:
            break
        case .timeLeft:
            // A key we draw, so the fill can stop part way across.
            if theme.stripeWidgets, style.cornerRadius == nil { setRadius(StripeKeys.standardRadius) }
            if on, let left = left {
                attributedTitle = StripeReadout.figure(CaffeinateBarItem.shortTimeLeft(left))
                minimumTitleWidth = ceil(StripeReadout.figure("0:00").size().width)
                activeFill = drainFill(remaining: left / max(caffeinate.total ?? left, 1))
            } else {
                attributedTitle = NSAttributedString()
                minimumTitleWidth = 0
                activeFill = nil
            }
        case .choose:
            if on {
                if theme.stripeWidgets, style.cornerRadius == nil {
                    addedPill = true
                    setRadius(StripeKeys.pillRadius)
                }
                let text = NSMutableAttributedString(string: "Awake", attributes: [
                    .font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white,
                ])
                if let left = left {
                    text.append(NSAttributedString(string: " " + CaffeinateBarItem.shortTimeLeft(left), attributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .regular),
                        .foregroundColor: NSColor(white: 1, alpha: 0.8),
                    ]))
                }
                attributedTitle = text
            } else {
                if addedPill, style.cornerRadius == StripeKeys.pillRadius {
                    addedPill = false
                    setRadius(nil)
                }
                attributedTitle = NSAttributedString()
            }
        }
        setBuiltInActive(on)
        // Ticks only while something on the key counts down.
        let counting = design != .today && on && left != nil
        if counting, ticker == nil {
            ticker = RepeatingTimer(interval: 1, tolerance: 0.1, common: true) { [weak self] in self?.refresh() }
        } else if !counting, ticker != nil {
            ticker?.invalidate()
            ticker = nil
        }
    }

    private func setRadius(_ radius: CGFloat?) {
        guard style.cornerRadius != radius else { return }
        var rounded = style
        rounded.cornerRadius = radius
        style = rounded
    }

    /// The key's background: brown for the share of time left, the key's gray after.
    private func drainFill(remaining: Double) -> NSColor? {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return brown }
        let color = brown
        let image = NSImage(size: size, flipped: false) { rect in
            CustomButtonTouchBarItem.standardKeyColor.setFill()
            rect.fill()
            color.setFill()
            NSRect(x: 0, y: 0, width: (rect.width * CGFloat(min(max(remaining, 0), 1))).rounded(), height: rect.height).fill()
            return true
        }
        return NSColor(patternImage: image)
    }
}

/// The one "stay awake" power assertion Stripe holds.
final class Caffeinate {
    static let shared = Caffeinate()
    static let didChange = Notification.Name("com.ilfforever.stripe.caffeinate")

    private var assertion: IOPMAssertionID = 0
    private var offTimer: Timer?
    /// Watches for a switch to battery while on "While charging".
    private var powerSource: CFRunLoopSource?

    var isOn: Bool { assertion != 0 }
    /// When it turns itself off, if it does.
    private(set) var end: Date?
    /// The whole length it was on for, with any time added (for the draining fill).
    private(set) var total: TimeInterval?
    /// On only while the Mac is on AC power.
    private(set) var whileCharging = false

    var timeLeft: TimeInterval? { end.map { max(0, $0.timeIntervalSinceNow) } }

    /// Keeps the Mac (and with `display`, the screen) awake, for `duration` seconds if given.
    func turnOn(display: Bool, for duration: TimeInterval?) {
        release()
        let type = display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        var id: IOPMAssertionID = 0
        if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                       "Stripe: Caffeinate key" as CFString, &id) == kIOReturnSuccess {
            assertion = id
        }
        if let duration = duration, duration > 0 {
            end = Date().addingTimeInterval(duration)
            total = duration
            scheduleOff()
        }
        NotificationCenter.default.post(name: Caffeinate.didChange, object: nil)
    }

    /// Keeps the Mac awake while it's on AC power, and turns off on battery.
    /// On battery already, it doesn't turn on.
    func turnOnWhileCharging(display: Bool) {
        guard !Caffeinate.onBattery else { return turnOff() }
        turnOn(display: display, for: nil)
        guard isOn else { return }
        whileCharging = true
        let source = IOPSNotificationCreateRunLoopSource({ _ in
            DispatchQueue.main.async { Caffeinate.shared.powerChanged() }
        }, nil)?.takeRetainedValue()
        if let source = source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
        powerSource = source
        NotificationCenter.default.post(name: Caffeinate.didChange, object: nil)
    }

    /// More time before it turns off.
    func add(seconds: TimeInterval) {
        guard isOn, let current = end else { return }
        end = current.addingTimeInterval(seconds)
        total = (total ?? 0) + seconds
        scheduleOff()
        NotificationCenter.default.post(name: Caffeinate.didChange, object: nil)
    }

    func turnOff() {
        release()
        NotificationCenter.default.post(name: Caffeinate.didChange, object: nil)
    }

    static var onBattery: Bool {
        IOPSGetProvidingPowerSourceType(nil)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
    }

    private func powerChanged() {
        if whileCharging, Caffeinate.onBattery { turnOff() }
    }

    private func scheduleOff() {
        offTimer?.invalidate()
        guard let end = end else { return }
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in self?.turnOff() }
        RunLoop.main.add(timer, forMode: .common)
        offTimer = timer
    }

    private func release() {
        offTimer?.invalidate()
        offTimer = nil
        end = nil
        total = nil
        whileCharging = false
        if let source = powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        powerSource = nil
        if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }
}
