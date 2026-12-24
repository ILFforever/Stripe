//
//  EnergyTests.swift
//  StripeTests
//
//  Countdowns that end while the displays sleep, script queues, network
//  reports and the weather's location: everything short of the hardware.
//

import AppKit
import CoreLocation
import Foundation
import Testing

/// Nested in RepeatingTimerTests, which is serialized: these post the same sleep
/// and wake notifications, and BarActivity is shared.
extension RepeatingTimerTests {
    private func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func workspace(_ name: Notification.Name) {
        NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
    }

    @Test func stepsWaitAnIntervalAfterWaking() {
        var count = 0
        let timer = RepeatingTimer(interval: 0.2, tolerance: 0, firesOnWake: false) { count += 1 }
        defer { timer.invalidate() }
        workspace(NSWorkspace.screensDidSleepNotification)
        workspace(NSWorkspace.screensDidWakeNotification)
        #expect(count == 0)
        spin { count > 0 }
        #expect(count == 1)
    }

    @Test func deadlineFiresOnceWhileAsleep() {
        var count = 0
        let deadline = DeadlineTimer(at: Date().addingTimeInterval(0.5)) { count += 1 }
        defer { deadline.invalidate() }
        workspace(NSWorkspace.screensDidSleepNotification)
        defer { workspace(NSWorkspace.screensDidWakeNotification) }
        wait(0.1)
        #expect(count == 0)
        workspace(NSWorkspace.didWakeNotification) // sets it again; still once
        spin { count > 0 }
        #expect(count == 1)
        workspace(NSWorkspace.didWakeNotification)
        wait(0.05)
        #expect(count == 1)
    }

    @Test func invalidatedDeadlineStaysQuiet() {
        var count = 0
        let deadline = DeadlineTimer(at: Date().addingTimeInterval(0.05)) { count += 1 }
        deadline.invalidate()
        workspace(NSWorkspace.didWakeNotification)
        wait(0.15)
        #expect(count == 0)
    }

    @Test func countdownChimesWithDisplaysAsleep() {
        let clock = TimerClock()
        var chimes = 0
        clock.chime = { chimes += 1 }
        workspace(NSWorkspace.screensDidSleepNotification)
        clock.start(seconds: 0.2)
        spin { chimes > 0 }
        #expect(chimes == 1)
        if case .done = clock.state {} else { Issue.record("not done: \(clock.state)") }
        workspace(NSWorkspace.screensDidWakeNotification)
        wait(0.05)
        #expect(chimes == 1)
    }

    @Test func pausedCountdownDoesNotChime() {
        let clock = TimerClock()
        var chimes = 0
        clock.chime = { chimes += 1 }
        clock.start(seconds: 0.2)
        clock.pauseOrResume()
        wait(0.35)
        #expect(chimes == 0)
        clock.pauseOrResume()
        spin { chimes > 0 }
        #expect(chimes == 1)
    }
}

@Suite struct PomodoroTimeTests {
    @Test func secondsLeftGoesByTheClock() {
        let end = Date(timeIntervalSince1970: 10_000)
        func left(_ before: TimeInterval) -> Int { PomodoroBarItem.secondsLeft(until: end, now: end.addingTimeInterval(-before)) }
        #expect(left(1499.99) == 1499)
        #expect(left(60) == 60)
        #expect(left(0.5) == 0)
        #expect(left(-3600) == 0) // slept past the end
    }
}

@Suite struct ScriptQueueTests {
    @Test func slowScriptOnlyDelaysItself() {
        let slow = ScriptQueues.queue(for: "test slow"), quick = ScriptQueues.queue(for: "test quick")
        let release = DispatchSemaphore(value: 0), ran = DispatchSemaphore(value: 0), ranAgain = DispatchSemaphore(value: 0)
        slow.async { release.wait() }
        slow.async { ranAgain.signal() }
        quick.async { ran.signal() }
        #expect(ran.wait(timeout: .now() + 5) == .success)
        #expect(ranAgain.wait(timeout: .now() + 0.1) == .timedOut) // never overlaps itself
        release.signal()
        #expect(ranAgain.wait(timeout: .now() + 5) == .success)
    }

    @Test func rebuiltItemSharesItsQueue() {
        let first = ScriptQueues.queue(for: "test same")
        #expect(ScriptQueues.queue(for: "test same") === first)
        #expect(ScriptQueues.queue(for: "test other") !== first)
    }
}

@Suite struct NetworkTests {
    private let header = """
                input          (en0)           output
       packets  errs      bytes    packets  errs      bytes colls

    """

    @Test func readsTheLastReport() {
        let one = NetworkBarItem.speeds(in: "        75     0      18306         83     0      58003     0\n")
        #expect(one?.down == 18306 && one?.up == 58003)
        let both = NetworkBarItem.speeds(in: header + "  75 0 18306 83 0 58003 0\n  55 0 18284 37 0 2565 0\n")
        #expect(both?.down == 18284 && both?.up == 2565)
    }

    @Test func headersAreNotReports() {
        #expect(NetworkBarItem.speeds(in: header) == nil)
        #expect(NetworkBarItem.speeds(in: "") == nil)
    }

    @Test func primaryInterfacePrefersIPv4() {
        #expect(PrimaryInterface.choose(from: [["PrimaryInterface": "en7"], ["PrimaryInterface": "en0"]]) == "en7")
        #expect(PrimaryInterface.choose(from: [nil, ["PrimaryInterface": "en0"]]) == "en0")
        #expect(PrimaryInterface.choose(from: [nil, [:]]) == nil)
    }
}

@MainActor
@Suite struct WeatherLocationTests {
    private final class Log {
        var updating = false
        var ready = 0
    }

    private func make(_ log: Log, patience: TimeInterval = 30) -> WeatherLocation {
        WeatherLocation(updates: { log.updating = $0 }, patience: patience, ready: { log.ready += 1 })
    }

    private func fix(_ latitude: Double, age: TimeInterval = 0) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 100), altitude: 0,
                   horizontalAccuracy: 100, verticalAccuracy: -1, timestamp: Date().addingTimeInterval(-age))
    }

    @Test func recentFixStopsUpdates() {
        let log = Log(), place = make(log)
        place.locate()
        #expect(log.updating)
        place.received(fix(13))
        #expect(!log.updating)
        #expect(log.ready == 1)
        place.locate() // the next weather refresh
        #expect(log.updating)
        place.received(fix(14))
        #expect(!log.updating)
        #expect(log.ready == 2)
    }

    @Test func oldFixIsUsedWhileWaitingForANewOne() {
        let log = Log(), place = make(log)
        place.locate()
        place.received(fix(13, age: 86400))
        #expect(log.updating)
        #expect(log.ready == 1)
        place.received(fix(13.001)) // same place: no second request
        #expect(!log.updating)
        #expect(log.ready == 1)
    }

    @Test func movedSinceTheOldFixAsksAgain() {
        let log = Log(), place = make(log)
        place.locate()
        place.received(fix(13, age: 86400))
        place.received(fix(18))
        #expect(log.ready == 2)
    }

    @Test func firstSearchKeepsTryingButRefreshesDoNot() {
        let log = Log(), place = make(log)
        place.locate()
        place.failed(CLError(.locationUnknown))
        #expect(log.updating)
        place.received(fix(13))
        place.locate()
        place.failed(CLError(.locationUnknown)) // the last place will do
        #expect(!log.updating)
        #expect(log.ready == 2)
    }

    @Test func refusalStops() {
        let log = Log(), place = make(log)
        place.locate()
        place.failed(CLError(.denied))
        #expect(!log.updating)
    }

    @Test func refreshGivesUpWaiting() {
        let log = Log(), place = make(log, patience: 0.05)
        place.locate()
        place.received(fix(13))
        place.locate()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        #expect(!log.updating)
        #expect(log.ready == 2)
    }
}
