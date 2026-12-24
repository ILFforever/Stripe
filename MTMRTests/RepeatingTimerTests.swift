//
//  RepeatingTimerTests.swift
//  StripeTests
//
//  RepeatingTimer and BarActivity, driven by posting the workspace's sleep and
//  wake notifications and spinning the main run loop.
//

import AppKit
import Foundation
import Testing

@MainActor
@Suite(.serialized) struct RepeatingTimerTests {
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Spins until `done`, for as long as a busy machine may need.
    func spin(until done: () -> Bool) {
        let limit = Date().addingTimeInterval(10)
        while !done(), Date() < limit { spin(0.01) }
    }

    private func post(_ name: Notification.Name) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
    }

    @Test func repeats() {
        var count = 0
        let timer = RepeatingTimer(interval: 0.05, tolerance: 0) { count += 1 }
        spin { count >= 4 }
        timer.invalidate()
        #expect(count >= 4)
        let stopped = count
        spin(0.15)
        #expect(count == stopped)
    }

    @Test func goingAwayStopsIt() {
        var count = 0
        var timer: RepeatingTimer? = RepeatingTimer(interval: 0.05, tolerance: 0) { count += 1 }
        _ = timer
        timer = nil
        spin(0.2)
        #expect(count == 0)
    }

    @Test func pausesWhileAsleepAndFiresOnWake() {
        var count = 0
        let timer = RepeatingTimer(interval: 0.05, tolerance: 0) { count += 1 }
        defer { timer.invalidate() }
        post(NSWorkspace.screensDidSleepNotification)
        #expect(!BarActivity.shared.isAwake)
        let asleep = count
        spin(0.25)
        #expect(count == asleep)
        post(NSWorkspace.screensDidWakeNotification)
        #expect(BarActivity.shared.isAwake)
        #expect(count == asleep + 1) // at once, on waking
        spin { count > asleep + 1 }
        #expect(count > asleep + 1)
    }

    @Test func keepsRunningWhenAskedTo() {
        var count = 0
        let timer = RepeatingTimer(interval: 0.05, tolerance: 0, pausesWhileAsleep: false) { count += 1 }
        defer { timer.invalidate() }
        post(NSWorkspace.screensDidSleepNotification)
        spin { count >= 3 }
        #expect(count >= 3) // still asleep
        post(NSWorkspace.screensDidWakeNotification)
    }

    @Test func alignedFiresOnBoundaries() {
        func past(_ time: TimeInterval) -> TimeInterval { time.truncatingRemainder(dividingBy: 0.5) }
        // Started well after a boundary, a timer that wasn't aligned would keep firing there.
        spin { (0.3 ..< 0.4).contains(past(Date().timeIntervalSince1970)) }
        var fired: [TimeInterval] = []
        let timer = RepeatingTimer(interval: 0.5, tolerance: 0, aligned: true) {
            fired.append(Date().timeIntervalSince1970)
        }
        spin { fired.count >= 3 }
        timer.invalidate()
        #expect(fired.count >= 3)
        for time in fired {
            #expect(past(time) < 0.25, "fired \(past(time))s after a boundary")
        }
    }
}
