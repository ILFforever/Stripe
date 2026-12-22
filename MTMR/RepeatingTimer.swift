//
//  RepeatingTimer.swift
//  Stripe
//
//  The timers behind the bar's readouts (the clock, toggles that poll their
//  state, CPU and GPU figures, Claude's animation). Each one:
//
//  - has a tolerance, so macOS can wake once for several of them;
//  - stops while nobody can see the bar (the displays are asleep, or another
//    user's session is in front), and fires as soon as they wake, so what
//    shows is up to date straight away;
//  - can fire on a boundary of its interval (the clock: on the minute), not
//    whenever it happened to start.
//

import AppKit

/// Whether the bar can be seen: false while the displays sleep (the Touch Bar
/// goes dark with them) or while another user's session is active.
final class BarActivity {
    static let shared = BarActivity()
    /// Posted on the main queue when `isAwake` changes, and on waking from sleep.
    static let didChange = Notification.Name("com.ilfforever.stripe.barActivityDidChange")

    private(set) var isAwake = true
    private var screensAsleep = false
    private var sessionInactive = false

    private init() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensAsleep = true
            self?.update()
        }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensAsleep = false
            self?.update()
        }
        center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sessionInactive = true
            self?.update()
        }
        center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sessionInactive = false
            self?.update()
        }
        // Timers stand still while the Mac sleeps; let them catch up on waking.
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            NotificationCenter.default.post(name: BarActivity.didChange, object: nil)
        }
    }

    private func update() {
        let awake = !screensAsleep && !sessionInactive
        guard awake != isAwake else { return }
        isAwake = awake
        NotificationCenter.default.post(name: BarActivity.didChange, object: nil)
    }
}

/// A repeating timer on the main run loop for work that only matters while the
/// bar can be seen. Invalidated when it goes away, so an item holding one only
/// has to drop it (or call `invalidate`) in tearDown.
final class RepeatingTimer {
    private let interval: TimeInterval
    private let tolerance: TimeInterval
    private let alignment: TimeInterval?
    private let modes: [RunLoop.Mode]
    private let pausesWhileAsleep: Bool
    private let firesOnWake: Bool
    private let block: () -> Void
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var invalidated = false

    /// - Parameters:
    ///   - tolerance: how late a firing may be, so the system can group wakeups;
    ///     a tenth of the interval if not given.
    ///   - aligned: fire on whole multiples of the interval since the epoch (a
    ///     one-minute clock ticks at :00), and again when the system clock changes.
    ///   - common: keep firing while a finger is on the bar (the run loop is then
    ///     tracking touches, and default-mode timers wait).
    ///   - pausesWhileAsleep: stop while the displays sleep, firing on wake.
    ///   - firesOnWake: false for steps rather than readouts (a deck turning to its
    ///     next card): the first firing is then a whole interval after waking.
    init(interval: TimeInterval, tolerance: TimeInterval? = nil, aligned: Bool = false, common: Bool = false,
         pausesWhileAsleep: Bool = true, firesOnWake: Bool = true, _ block: @escaping () -> Void) {
        self.interval = max(interval, 0.01)
        self.tolerance = tolerance ?? interval / 10
        alignment = aligned ? self.interval : nil
        modes = common ? [.common] : [.default]
        self.pausesWhileAsleep = pausesWhileAsleep
        self.firesOnWake = firesOnWake
        self.block = block
        if pausesWhileAsleep {
            observers.append(NotificationCenter.default.addObserver(forName: BarActivity.didChange, object: nil, queue: .main) {
                [weak self] _ in self?.activityChanged()
            })
        }
        if aligned {
            observers.append(NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) {
                [weak self] _ in self?.restart(firingNow: true)
            })
        }
        if !pausesWhileAsleep || BarActivity.shared.isAwake { schedule() }
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        invalidated = true
        timer?.invalidate()
        timer = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    private func activityChanged() {
        if BarActivity.shared.isAwake {
            restart(firingNow: firesOnWake)
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func restart(firingNow: Bool) {
        guard !invalidated else { return }
        timer?.invalidate()
        timer = nil
        if firingNow { block() }
        // The block may have invalidated this timer.
        guard !invalidated, BarActivity.shared.isAwake || !pausesWhileAsleep else { return }
        schedule()
    }

    private func schedule() {
        let timer: Timer
        if let unit = alignment {
            // One shot to the next boundary, then the next; a repeating timer would drift.
            let now = Date().timeIntervalSince1970
            let next = (floor(now / unit) + 1) * unit + 0.01
            timer = Timer(fire: Date(timeIntervalSince1970: next), interval: 0, repeats: false) { [weak self] _ in
                guard let self = self, !self.invalidated else { return }
                self.timer = nil
                self.block()
                guard !self.invalidated else { return }
                self.schedule()
            }
        } else {
            timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.block() }
        }
        timer.tolerance = tolerance
        for mode in modes { RunLoop.main.add(timer, forMode: mode) }
        self.timer = timer
    }
}

/// Fires once, at a time on the clock, whether or not the bar can be seen: the
/// end of a countdown, which must not wait for a RepeatingTimer's next tick.
///
/// A plain Timer stands still while the Mac sleeps, and would then fire late by
/// as long as it slept. This one is set again on waking, and when the clock changes.
final class DeadlineTimer {
    private let date: Date
    private let block: () -> Void
    private var timer: Timer?
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    init(at date: Date, _ block: @escaping () -> Void) {
        self.date = date
        self.block = block
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
                               (NotificationCenter.default, Notification.Name.NSSystemClockDidChange)] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.schedule()
            }))
        }
        schedule()
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
        observers.forEach { $0.center.removeObserver($0.token) }
        observers = []
    }

    /// A date already past fires on the next turn of the run loop, never from `init`.
    private func schedule() {
        timer?.invalidate()
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.invalidate()
            self.block()
        }
        // Also while a finger is on the bar.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
