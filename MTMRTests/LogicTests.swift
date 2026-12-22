//
//  LogicTests.swift
//  StripeTests
//
//  Pure logic outside the parser.
//

import Foundation
import Testing

@Suite struct TimeWindowTests {
    private func at(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: hour, minute: minute))!
    }

    @Test func insideAndOutside() {
        #expect(ItemCondition.isNow(within: "09:00-17:00", now: at(9, 0)))
        #expect(ItemCondition.isNow(within: "09:00-17:00", now: at(16, 59)))
        #expect(!ItemCondition.isNow(within: "09:00-17:00", now: at(17, 0)))
        #expect(!ItemCondition.isNow(within: "09:00-17:00", now: at(8, 59)))
    }

    @Test func wrapsPastMidnight() {
        #expect(ItemCondition.isNow(within: "22:00-06:00", now: at(23, 30)))
        #expect(ItemCondition.isNow(within: "22:00-06:00", now: at(5, 59)))
        #expect(!ItemCondition.isNow(within: "22:00-06:00", now: at(12, 0)))
    }

    @Test func malformedWindowAlwaysHolds() {
        #expect(ItemCondition.isNow(within: "nonsense", now: at(3, 0)))
        #expect(ItemCondition.isNow(within: "25:00-26:00", now: at(3, 0)))
    }

    @Test func conditionWithoutChecksHolds() {
        #expect(ItemCondition().isSatisfied(frontmost: nil))
        // An app rule can't match when no app is frontmost.
        #expect(!ItemCondition(app: "Safari").isSatisfied(frontmost: nil))
        #expect(ItemCondition(notApp: "Safari").isSatisfied(frontmost: nil))
    }
}

@Suite struct ClockTests {
    @Test func secondsInFormat() {
        #expect(TimeTouchBarItem.showsSeconds("HH:mm:ss"))
        #expect(TimeTouchBarItem.showsSeconds("h:mm:ss a"))
        #expect(!TimeTouchBarItem.showsSeconds("HH:mm"))
        #expect(!TimeTouchBarItem.showsSeconds("EEE d MMM HH:mm"))
        // Quoted text isn't a field.
        #expect(!TimeTouchBarItem.showsSeconds("HH:mm 'secs'"))
        #expect(TimeTouchBarItem.showsSeconds("'at' HH:mm:ss"))
    }
}

@Suite struct ColorTests {
    @Test func hexColors() {
        #expect("#FF0000".hexColor != nil)
        #expect("#00FF0080".hexColor.map { abs($0.alphaComponent - 0.5) < 0.01 } == true)
    }
}
