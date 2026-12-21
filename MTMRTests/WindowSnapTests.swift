//
//  WindowSnapTests.swift
//  StripeTests
//
//  Where each window layout puts a window, on a screen's usable area.
//

import AppKit
import Testing

@Suite struct WindowSnapTests {
    // A 1512 × 945 usable area above a 37 pt menu bar, on a screen starting at x = 100.
    private let area = NSRect(x: 100, y: 0, width: 1512, height: 945)

    private func rect(_ target: WindowSnap.Target) -> NSRect {
        WindowSnap.rect(for: target.region!, in: area)
    }

    @Test func halvesMeetAndFill() {
        let left = rect(.left), right = rect(.right)
        #expect(left == NSRect(x: 100, y: 0, width: 756, height: 945))
        #expect(right == NSRect(x: 856, y: 0, width: 756, height: 945))
        #expect(rect(.full) == area)
    }

    @Test func thirdsMeetWithoutGaps() {
        let a = rect(.leftThird), b = rect(.centerThird), c = rect(.rightThird)
        #expect(a.minX == area.minX && c.maxX == area.maxX)
        #expect(a.maxX == b.minX && b.maxX == c.minX)
        #expect(a.width == 504 && b.width == 504 && c.width == 504)
        #expect([a, b, c].allSatisfy { $0.minY == area.minY && $0.height == area.height })
    }

    @Test func quartersSitInTheirCorners() {
        // Cocoa measures up from the bottom: the top quarters have the higher y.
        #expect(rect(.topLeft) == NSRect(x: 100, y: 473, width: 756, height: 472))
        #expect(rect(.topRight) == NSRect(x: 856, y: 473, width: 756, height: 472))
        #expect(rect(.bottomLeft) == NSRect(x: 100, y: 0, width: 756, height: 473))
        #expect(rect(.bottomRight) == NSRect(x: 856, y: 0, width: 756, height: 473))
    }

    @Test func centerIsSixtyBySeventyInTheMiddle() {
        let center = rect(.center)
        #expect(abs(center.width - 0.6 * area.width) <= 1)
        #expect(abs(center.height - 0.7 * area.height) <= 1)
        #expect(abs(center.midX - area.midX) <= 1 && abs(center.midY - area.midY) <= 1)
    }

    @Test func everyLayoutButNextDisplayHasARegion() {
        #expect(WindowSnap.Target.layouts.count == 12)
        #expect(WindowSnap.Target.allCases.filter { $0.region == nil } == [.nextDisplay])
        #expect(Set(WindowSnap.Target.layouts) == Set(WindowSnap.Target.allCases))
    }
}

@Suite struct ShortcutParsingTests {
    @Test func todayIsTheDefault() {
        guard case let .shortcut(name, .today, color)? = parseItem(#"[ { "type": "shortcut", "name": " Focus " } ]"#)?.type else {
            Issue.record("today design"); return
        }
        #expect(name == "Focus")
        #expect(color == nil)
    }

    @Test func colorDesignTakesAColor() {
        let json = ##"[ { "type": "shortcut", "name": "Focus", "design": "color", "color": "#FF0000" } ]"##
        guard case let .shortcut(_, .color, color)? = parseItem(json)?.type else {
            Issue.record("color design"); return
        }
        #expect(color?.redComponent == 1)
    }
}
