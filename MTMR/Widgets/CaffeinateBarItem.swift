//
//  CaffeinateBarItem.swift
//  Stripe
//
//  A toggle that keeps the Mac awake, like `caffeinate`, lit while on.
//
//    { "type": "caffeinate" }
//    { "type": "caffeinate", "display": false, "minutes": 60 }
//
//  "display" (default true) keeps the screen on too; false only stops the Mac
//  from sleeping. "minutes" turns it off by itself after that long.
//
//  The power assertion belongs to Caffeinate, not to the key, so it stays on
//  while the bar is rebuilt (an app switch, a preset reload). macOS drops it
//  when Stripe quits.
//

import AppKit
import IOKit.pwr_mgt

final class CaffeinateBarItem: CustomButtonTouchBarItem, TearDownable {
    private let display: Bool
    private let minutes: Double?
    private var observer: NSObjectProtocol?

    init(identifier: NSTouchBarItem.Identifier, display: Bool, minutes: Double?) {
        self.display = display
        self.minutes = minutes
        super.init(identifier: identifier, title: "")
        // On a standard key, lit in StripeKeys.toggleColors["caffeinate"] while on.
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.toggle() })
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
    }

    private func toggle() {
        if Caffeinate.shared.isOn {
            Caffeinate.shared.turnOff()
        } else {
            Caffeinate.shared.turnOn(display: display, for: minutes.map { $0 * 60 })
        }
    }

    private func refresh() {
        let on = Caffeinate.shared.isOn
        if style.symbol == nil { image = stripeSymbol(on ? "cup.and.saucer.fill" : "cup.and.saucer") }
        setBuiltInActive(on)
    }
}

/// The one "stay awake" power assertion Stripe holds.
final class Caffeinate {
    static let shared = Caffeinate()
    static let didChange = Notification.Name("com.ilfforever.stripe.caffeinate")

    private var assertion: IOPMAssertionID = 0
    private var offTimer: Timer?

    var isOn: Bool { assertion != 0 }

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
            offTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in self?.turnOff() }
        }
        NotificationCenter.default.post(name: Caffeinate.didChange, object: nil)
    }

    func turnOff() {
        release()
        NotificationCenter.default.post(name: Caffeinate.didChange, object: nil)
    }

    private func release() {
        offTimer?.invalidate()
        offTimer = nil
        if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }
}
