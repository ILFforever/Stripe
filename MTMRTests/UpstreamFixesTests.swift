//
//  UpstreamFixesTests.swift
//  StripeTests
//
//  What came over from MTMR 0.29: sliders that hold still under a finger, and
//  Do Not Disturb by macOS's own keyboard shortcut.
//

import AppKit
import Foundation
import Testing

@MainActor
@Suite(.serialized) struct SliderTests {
    private func slider(at value: Float) -> CustomSlider {
        let slider = CustomSlider()
        slider.maxValue = 100
        slider.floatValue = value
        return slider
    }

    /// Collects values from the writer's queue.
    private final class Written: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Float] = []
        func add(_ value: Float) { lock.withLock { list.append(value) } }
        var values: [Float] { lock.withLock { list } }
    }

    @Test func followsTheSystem() {
        let slider = slider(at: 10)
        slider.showSystemValue(40)
        #expect(slider.floatValue == 40)
    }

    @Test func holdsStillWhileMovedThenCatchesUp() async throws {
        let slider = slider(at: 70)
        _ = slider.sendAction(nil, to: nil)
        slider.showSystemValue(20)
        slider.showSystemValue(30)
        #expect(slider.floatValue == 70)
        try await Task.sleep(nanoseconds: UInt64((CustomSlider.userHold + 0.5) * 1_000_000_000))
        #expect(slider.floatValue == 30)
    }

    /// On the main thread, as the sliders use it: nothing finishes until the loop is done.
    @MainActor @Test func writerSkipsToTheNewestValue() async throws {
        let written = Written()
        let writer = LatestValueWriter(label: "test") { value in
            Thread.sleep(forTimeInterval: 0.05)
            written.add(value)
        }
        for value in 1 ... 20 { writer.set(Float(value)) }
        let limit = Date().addingTimeInterval(10)
        while written.values.count < 2, Date() < limit { try await Task.sleep(nanoseconds: 20_000_000) }
        try await Task.sleep(nanoseconds: 200_000_000) // and nothing after it
        #expect(written.values == [1, 20])
    }
}

@Suite struct DoNotDisturbTests {
    @Test func readsTheFocusFile() {
        func active(_ json: String) -> Bool? { DoNotDisturb.isActive(assertions: Data(json.utf8)) }
        #expect(active(#"{"data":[{"storeAssertionRecords":[{}]}]}"#) == true)
        #expect(active(#"{"data":[{"storeAssertionRecords":[]}]}"#) == false)
        #expect(active(#"{"data":[]}"#) == false)
        #expect(active("{}") == nil)
        #expect(active("not json") == nil)
    }

    @Test func readsTheMenuBarIconOnlyWhenItFollowsFocus() {
        #expect(DoNotDisturb.isActive(menuBarSetting: 18, iconShown: true) == true)
        #expect(DoNotDisturb.isActive(menuBarSetting: nil, iconShown: false) == false)
        #expect(DoNotDisturb.isActive(menuBarSetting: 2, iconShown: true) == nil)
        #expect(DoNotDisturb.isActive(menuBarSetting: 8, iconShown: false) == nil)
        #expect(DoNotDisturb.isActive(menuBarSetting: 18, iconShown: nil) == nil)
    }

    /// A stand-in for the window server, noting what's done to it.
    private final class Fake {
        var binding: FocusHotKey.Binding?
        var enabled: Bool
        var bindWorks = true
        var posted: [FocusHotKey.Binding] = []

        init(_ binding: FocusHotKey.Binding?, enabled: Bool) {
            self.binding = binding
            self.enabled = enabled
        }

        var system: FocusHotKey.System {
            .init(binding: { self.binding }, isEnabled: { self.enabled },
                  bind: { if self.bindWorks { self.binding = $0 }; return self.bindWorks },
                  enable: { self.enabled = $0; return true },
                  post: { self.posted.append($0) }, wait: {})
        }
    }

    private let unbound = FocusHotKey.Binding(character: 73, keyCode: FocusHotKey.Binding.noKey, modifiers: 12)

    @Test func pressesTheUsersOwnKeys() {
        let own = FocusHotKey.Binding(character: 100, keyCode: 2, modifiers: 0x10_0000)
        let fake = Fake(own, enabled: true)
        #expect(FocusHotKey.press(with: fake.system))
        #expect(fake.posted == [own])
        #expect(fake.binding == own)
    }

    @Test(arguments: [true, false]) func borrowsKeysAndPutsThemBack(wasEnabled: Bool) {
        let fake = Fake(unbound, enabled: wasEnabled)
        #expect(FocusHotKey.press(with: fake.system))
        #expect(fake.posted == [.temporary])
        #expect(fake.binding == unbound)
        #expect(fake.enabled == wasEnabled)
    }

    @Test func pressesNothingWhenItCannot() {
        let unreadable = Fake(nil, enabled: true)
        #expect(!FocusHotKey.press(with: unreadable.system))
        let stuck = Fake(unbound, enabled: false)
        stuck.bindWorks = false
        #expect(!FocusHotKey.press(with: stuck.system))
        #expect(unreadable.posted.isEmpty && stuck.posted.isEmpty)
        #expect(!stuck.enabled)
    }
}
