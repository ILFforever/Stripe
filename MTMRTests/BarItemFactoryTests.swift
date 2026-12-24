//
//  BarItemFactoryTests.swift
//  StripeTests
//
//  Preset JSON → the item on the bar: its class, look and actions, and the
//  identifiers `tap NAME` and the debug hooks search.
//
//  Only items that start nothing when built are built here. The rest (timers,
//  processes, audio listeners, PerformanceStats, location…) are checked by
//  identifier alone, which needs only parsing.
//

import AppKit
import Foundation
import Testing

/// Builds a preset's first item as the bar would, without a bar.
@MainActor
private func build(_ json: String) throws -> NSTouchBarItem? {
    let definition = try #require(parseItem("[ \(json) ]"))
    return BarItemFactory(bar: nil).createItem(forIdentifier: .init("test.item"), definition: definition)
}

@MainActor
private func button(_ json: String) throws -> CustomButtonTouchBarItem {
    try #require(try build(json) as? CustomButtonTouchBarItem)
}

@Suite struct IdentifierBaseTests {
    @Test(arguments: [
        (#"{ "type": "staticButton", "title": "A" }"#, "com.toxblh.mtmr.staticButton."),
        (#"{ "type": "escape" }"#, "com.toxblh.mtmr.staticButton."),
        (#"{ "type": "appleScriptTitledButton", "source": { "inline": "" } }"#, "com.toxblh.mtmr.appleScriptButton."),
        (#"{ "type": "shellScriptTitledButton", "source": { "inline": "" } }"#, "com.toxblh.mtmr.shellScriptButton."),
        (#"{ "type": "timeButton" }"#, "com.toxblh.mtmr.timeButton."),
        (#"{ "type": "battery" }"#, "com.toxblh.mtmr.battery."),
        (#"{ "type": "cpu" }"#, "com.toxblh.mtmr.cpu."),
        (#"{ "type": "gpu" }"#, "com.ilfforever.stripe.gpu."),
        (#"{ "type": "performance" }"#, "com.ilfforever.stripe.performance."),
        (#"{ "type": "dock" }"#, "com.toxblh.mtmr.dock"),
        (#"{ "type": "volume" }"#, "com.toxblh.mtmr.volume"),
        (#"{ "type": "mute" }"#, "com.ilfforever.stripe.mute."),
        (#"{ "type": "play" }"#, "com.ilfforever.stripe.playPause."),
        (#"{ "type": "brightness" }"#, "com.toxblh.mtmr.brightness"),
        (#"{ "type": "keyboardBrightness" }"#, "com.toxblh.mtmr.keyboardBrightness"),
        (#"{ "type": "weather" }"#, "com.toxblh.mtmr.weather"),
        (#"{ "type": "yandexWeather" }"#, "com.toxblh.mtmr.yandexWeather"),
        (#"{ "type": "currency" }"#, "com.toxblh.mtmr.currency"),
        (#"{ "type": "inputsource" }"#, "com.toxblh.mtmr.inputsource."),
        (#"{ "type": "music" }"#, "com.toxblh.mtmr.music."),
        (#"{ "type": "group" }"#, "com.toxblh.mtmr.groupBar."),
        (#"{ "type": "popover" }"#, "com.ilfforever.stripe.popover."),
        (#"{ "type": "cluster" }"#, "com.ilfforever.stripe.cluster."),
        (#"{ "type": "cards" }"#, "com.ilfforever.stripe.cards."),
        (#"{ "type": "nightShift" }"#, "com.toxblh.mtmr.nightShift."),
        (#"{ "type": "dnd" }"#, "com.toxblh.mtmr.dnd."),
        (#"{ "type": "pomodoro" }"#, "com.toxblh.mtmr.pomodoro."),
        (#"{ "type": "network" }"#, "com.toxblh.mtmr.network"),
        (#"{ "type": "darkMode" }"#, "com.toxblh.mtmr.darkmode"),
        (#"{ "type": "swipe", "direction": "left", "fingers": 2 }"#, "com.toxblh.mtmr.swipe."),
        (#"{ "type": "upnext" }"#, "com.connorgmeehan.mtmrup.next."),
        (#"{ "type": "claude" }"#, "com.ilfforever.stripe.claude."),
        (#"{ "type": "caffeinate" }"#, "com.ilfforever.stripe.caffeinate."),
        (#"{ "type": "timer" }"#, "com.ilfforever.stripe.timer."),
        (#"{ "type": "audioOutput" }"#, "com.ilfforever.stripe.audioOutput."),
        (#"{ "type": "disk" }"#, "com.ilfforever.stripe.disk."),
        (#"{ "type": "clipboard" }"#, "com.ilfforever.stripe.clipboard."),
        (#"{ "type": "shortcut", "name": "A" }"#, "com.ilfforever.stripe.shortcut."),
        (#"{ "type": "bluetooth" }"#, "com.ilfforever.stripe.bluetooth."),
        (#"{ "type": "temperature" }"#, "com.ilfforever.stripe.temperature."),
    ])
    func staysTheSame(json: String, identifier: String) {
        #expect(parseItem("[ \(json) ]")?.type.identifierBase == identifier)
    }
}

@MainActor
@Suite struct BarItemFactoryTests {
    // MARK: Classes

    @Test func staticButton() throws {
        let item = try button(#"{ "type": "staticButton", "title": "Hi" }"#)
        #expect(type(of: item) == CustomButtonTouchBarItem.self)
        #expect(item.identifier.rawValue == "test.item")
        #expect(item.title == "Hi")
        #expect(item.actions.isEmpty)
        #expect(item.isBordered)
    }

    @Test func escapeKey() throws {
        let item = try button(#"{ "type": "escape" }"#)
        #expect(item.title == "esc")
        #expect(item.actions.map { $0.trigger } == [.singleTap])
        #expect(item.holdRepeat == nil)
    }

    @Test func unknownType() throws {
        #expect(try button(#"{ "type": "noSuchThing" }"#).title == "unknown")
    }

    @Test func volumeKeysRepeatWhileHeld() throws {
        let up = try button(#"{ "type": "volumeUp" }"#)
        #expect(up.holdRepeat?.level == .volume)
        #expect(up.holdRepeat?.direction == 1)
        #expect(up.image != nil)
        #expect(try button(#"{ "type": "volumeDown" }"#).holdRepeat?.direction == -1)
        #expect(try button(#"{ "type": "next" }"#).holdRepeat == nil)
    }

    @Test func folder() throws {
        let item = try button(#"{ "type": "group", "title": "Apps", "items": [ { "type": "escape" } ] }"#)
        #expect(item is GroupBarItem)
        #expect(item.title == "Apps")
        #expect(item.style.symbol == "folder.fill")
        #expect(item.actions.map { $0.trigger } == [.singleTap])
    }

    @Test func popover() throws {
        let item = try button(#"{ "type": "popover", "title": "More", "items": [ { "type": "escape" } ] }"#)
        #expect(item is PopoverBarItem)
        #expect(item.title == "More")
        #expect(item.actions.map { $0.trigger } == [.singleTap])
    }

    @Test func pomodoro() throws {
        let item = try button(#"{ "type": "pomodoro", "design": "pill" }"#)
        #expect(item is PomodoroBarItem)
        #expect(item.actions.map { $0.trigger } == [.singleTap, .longTap])
        #expect(item.backgroundColor == PomodoroBarItem.pillColor)
        #expect(item.style.cornerRadius == StripeKeys.pillRadius)
    }

    @Test func shortcut() throws {
        let item = try button(##"{ "type": "shortcut", "name": "Tidy", "design": "color", "color": "#FF0000" }"##)
        #expect((item as? ShortcutBarItem)?.design == .color)
        #expect(item.title == "Tidy")
        #expect(item.backgroundColor == .red)
        #expect(item.style.fontWeight == .semibold)
    }

    @Test func caffeinate() throws {
        let item = try button(#"{ "type": "caffeinate" }"#)
        defer { tearDownItems([item]) }
        #expect(item is CaffeinateBarItem)
        #expect(item.style.activeBackground == StripeKeys.toggleColors["caffeinate"])
        #expect(item.actions.map { $0.trigger } == [.singleTap])
    }

    @Test func timer() throws {
        let item = try button(#"{ "type": "timer", "design": "quiet" }"#)
        defer { tearDownItems([item]) }
        #expect(item is TimerBarItem)
        #expect(!item.isBordered)
        #expect(item.actions.map { $0.trigger } == [.singleTap, .longTap])
    }

    @Test func swipe() throws {
        #expect(try build(#"{ "type": "swipe", "direction": "left", "fingers": 2 }"#) is SwipeItem)
    }

    @Test func dockWithABadFilterSaysSo() throws {
        let item = try button(#"{ "type": "dock", "filter": "(" }"#)
        #expect(type(of: item) == CustomButtonTouchBarItem.self)
        #expect(item.title == "Bad regex")
    }

    /// They build their own items through the bar, so there's nothing to build without one.
    @Test func groupsAndCardsNeedABar() throws {
        #expect(try build(#"{ "type": "cluster", "items": [ { "type": "escape" } ] }"#) == nil)
        #expect(try build(#"{ "type": "cards", "cards": [ { "items": [ { "type": "escape" } ] } ] }"#) == nil)
    }

    // MARK: Look

    @Test func generalKeys() throws {
        let item = try button("""
            { "type": "staticButton", "title": "A", "bordered": false, "background": "#FF0000", "glass": true,
              "glassTint": "#00FF00", "width": 77, "symbol": "star" }
            """)
        #expect(!item.isBordered)
        #expect(item.backgroundColor == .red)
        #expect(item.glass == true)
        #expect(item.glassTint != nil)
        #expect(item.image != nil)
        #expect(item.style.symbol == "star")
        #expect(item.view.constraints.contains { $0.firstAttribute == .width && $0.constant == 77 })
    }

    @Test func stripeAndMTMRLooks() throws {
        #expect(try button(#"{ "type": "staticButton", "title": "A" }"#).style.cornerRadius == StripeKeys.pillRadius)
        let plain = try button(#"{ "type": "staticButton", "title": "A", "theme": "mtmr" }"#)
        #expect(plain.theme.name == .mtmr)
        #expect(plain.style.cornerRadius == nil)
        #expect(Theme.building == nil) // only while the item is being built
    }

    // MARK: Actions

    @Test func presetActionsReplaceTheItemsOwn() throws {
        var tapped = 0
        let parsed = try #require(parseItem(#"[ { "type": "pomodoro" } ]"#))
        let definition = BarItemDefinition(type: parsed.type,
                                           actions: [Action(trigger: .singleTap, value: .custom(closure: { tapped += 1 }))],
                                           action: .none, legacyLongAction: .none, additionalParameters: [:])
        let item = try #require(BarItemFactory(bar: nil).createItem(forIdentifier: .init("test.item"), definition: definition)
            as? CustomButtonTouchBarItem)
        // The item's own hold stays; its own tap (which starts the timer) is gone.
        #expect(item.actions.map { $0.trigger } == [.longTap, .singleTap])
        item.actions.last?.closure?()
        #expect(tapped == 1)
    }

    @Test func legacyActionsReplaceTheItemsOwn() throws {
        var calls: [String] = []
        let parsed = try #require(parseItem(#"[ { "type": "pomodoro" } ]"#))
        let definition = BarItemDefinition(type: parsed.type, actions: [],
                                           action: .custom(closure: { calls.append("tap") }),
                                           legacyLongAction: .custom(closure: { calls.append("hold") }), additionalParameters: [:])
        let item = try #require(BarItemFactory(bar: nil).createItem(forIdentifier: .init("test.item"), definition: definition)
            as? CustomButtonTouchBarItem)
        #expect(item.actions.map { $0.trigger } == [.singleTap, .longTap])
        item.actions.forEach { $0.closure?() }
        #expect(calls == ["tap", "hold"])
    }

    @Test func actionsFromJSONKeepTheirTriggers() throws {
        let item = try button("""
            { "type": "staticButton", "title": "A", "action": "keyPress", "keycode": 1, "actions": [
              { "trigger": "doubleTap", "action": "openUrl", "url": "https://example.com" },
              { "trigger": "longTap", "action": "hidKey", "keycode": 0 } ] }
            """)
        #expect(item.actions.map { $0.trigger } == [.singleTap, .doubleTap, .longTap])
        #expect(item.actions.allSatisfy { $0.closure != nil })
        #expect(item.holdRepeat == nil) // a media key repeats only as the tap action
    }

    @Test func emptyActionsDoNothing() {
        let factory = BarItemFactory(bar: nil)
        #expect(factory.closure(for: Action.Value.none) == nil)
        let blank = Action(trigger: .singleTap, value: .shellScript(executable: "/bin/bash", parameters: ["-c", " "]))
        #expect(factory.closure(for: blank) == nil)
        let command = Action(trigger: .singleTap, value: .shellScript(executable: "/bin/bash", parameters: ["-c", "true"]))
        #expect(factory.closure(for: command) != nil)
    }

    // MARK: Lifetime

    /// An action holding its item strongly keeps it (and its work) alive after the bar drops it.
    @Test(arguments: [
        #"{ "type": "staticButton", "title": "A", "action": "keyPress", "keycode": 1 }"#,
        #"{ "type": "volumeUp" }"#,
        #"{ "type": "group", "items": [ { "type": "escape" } ] }"#,
        #"{ "type": "popover", "items": [ { "type": "escape" } ] }"#,
        #"{ "type": "pomodoro" }"#,
        #"{ "type": "shortcut", "name": "Tidy" }"#,
        #"{ "type": "caffeinate" }"#,
        #"{ "type": "timer" }"#,
    ])
    func itemsAreFreed(json: String) throws {
        weak var dropped: NSTouchBarItem?
        try autoreleasepool {
            let item = try #require(try build(json))
            dropped = item
            tearDownItems([item])
        }
        #expect(dropped == nil)
    }
}
