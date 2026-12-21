//
//  PresetParsingTests.swift
//  StripeTests
//
//  The preset file → item definitions: both preset formats, defaults for
//  each kind of item, the keys every item takes, and fixed-action keys.
//

import AppKit
import Foundation
import Testing

@Suite struct PresetDocumentTests {
    @Test func plainListIsMTMRsFormat() throws {
        let document = try #require(Data(#"[ { "type": "escape" } ]"#.utf8).presetDocument())
        #expect(document.bar == BarSettings())
        let items = try JSONSerialization.jsonObject(with: document.items) as? [Any]
        #expect(items?.count == 1)
    }

    @Test func stripeDocumentHasBarSettings() throws {
        let json = """
        { "stripe": 1,
          "bar": { "glassKeys": true, "glassStyle": "strong", "background": { "gradient": ["#000000", "#FFFFFF"] } },
          "items": [ { "type": "escape" }, { "type": "staticButton", "title": "A" } ] }
        """
        let document = try #require(Data(json.utf8).presetDocument())
        #expect(document.bar.glassKeys)
        #expect(document.bar.glassStyle == .strong)
        guard case let .gradient(colors) = document.bar.background else { Issue.record("no gradient"); return }
        #expect(colors.count == 2)
        #expect(parseItems(json)?.count == 2)
    }

    @Test func badBarSettingsFallBackToDefaults() throws {
        let json = #"{ "bar": { "glassStyle": "nonsense", "background": { "pattern": "nope" } }, "items": [] }"#
        let document = try #require(Data(json.utf8).presetDocument())
        #expect(document.bar.glassStyle == .balanced)
        #expect(document.bar.background == BarBackground.none)
    }

    @Test func commentsAreStripped() {
        let json = """
        [
          // the escape key
          { "type": "escape" }, /* and a button */ { "type": "staticButton", "title": "A" }
        ]
        """
        #expect(parseItems(json)?.count == 2)
    }

    @Test func invalidPresetIsNil() {
        #expect(parseItems("[ { \"type\": ") == nil)
        #expect(parseItems(#"{ "items": "not a list" }"#) == nil)
    }

    @Test func unknownTypeBecomesUnknownButton() {
        let item = parseItem(#"[ { "type": "noSuchThing" } ]"#)
        guard case .staticButton("unknown")? = item?.type else { Issue.record("not the unknown button"); return }
        #expect(item?.typeName == "noSuchThing")
    }
}

@Suite struct ItemDefaultsTests {
    @Test func clock() {
        guard case let .timeButton(format, timeZone, locale)? = parseItem(#"[ { "type": "timeButton" } ]"#)?.type else {
            Issue.record("not a clock"); return
        }
        #expect(format == "HH:mm")
        #expect(timeZone == nil)
        #expect(locale == nil)
    }

    @Test func scriptIntervals() {
        guard case let .shellScriptTitledButton(source, interval)? =
                parseItem(#"[ { "type": "shellScriptTitledButton", "source": { "inline": "date" } } ]"#)?.type else {
            Issue.record("not a shell script button"); return
        }
        #expect(source.string == "date")
        #expect(interval == 1800)
    }

    @Test func readoutIntervals() {
        guard case .cpu(5, _)? = parseItem(#"[ { "type": "cpu" } ]"#)?.type else { Issue.record("cpu"); return }
        guard case .gpu(2, _)? = parseItem(#"[ { "type": "gpu" } ]"#)?.type else { Issue.record("gpu"); return }
        guard case .brightness(0.5)? = parseItem(#"[ { "type": "brightness" } ]"#)?.type else { Issue.record("brightness"); return }
        guard case .brightness(2)? = parseItem(#"[ { "type": "brightness", "refreshInterval": 2 } ]"#)?.type else {
            Issue.record("brightness interval"); return
        }
    }

    @Test func currency() {
        guard case let .currency(interval, from, to, full)? = parseItem(#"[ { "type": "currency" } ]"#)?.type else {
            Issue.record("not currency"); return
        }
        #expect(interval == 600)
        #expect(from == "RUB")
        #expect(to == "USD")
        #expect(!full)
    }

    @Test func batteryOptionsAndRanges() {
        let json = #"[ { "type": "battery", "showTime": true, "panelGraphHours": 12, "panelBarMinutes": 1000 } ]"#
        guard case let .battery(options)? = parseItem(json)?.type else { Issue.record("not battery"); return }
        #expect(options.showTime)
        #expect(options.panel.graphHours == 12)
        // Out of range (5...240): the default stays.
        #expect(options.panel.barMinutes == BatteryOptions().panel.barMinutes)
    }

    @Test func groupHoldsItsItems() {
        let json = #"[ { "type": "group", "items": [ { "type": "escape" }, { "type": "timeButton" } ] } ]"#
        guard case let .group(items)? = parseItem(json)?.type else { Issue.record("not a group"); return }
        #expect(items.count == 2)
    }

    @Test func performanceDesign() {
        guard case .performance(.graph, _)? = parseItem(#"[ { "type": "performance", "design": "graph" } ]"#)?.type else {
            Issue.record("graph design"); return
        }
        guard case .performance(.chip, _)? = parseItem(#"[ { "type": "performance", "design": "?" } ]"#)?.type else {
            Issue.record("default design"); return
        }
    }
}

@Suite struct GeneralParameterTests {
    @Test func alignDefaultsToCenter() {
        #expect(parseItem(#"[ { "type": "staticButton", "title": "A" } ]"#)?.align == .center)
        #expect(parseItem(#"[ { "type": "staticButton", "title": "A", "align": "right" } ]"#)?.align == .right)
        // escape sits on the left unless the preset says otherwise.
        #expect(parseItem(#"[ { "type": "escape" } ]"#)?.align == .left)
    }

    @Test func titleBorderedAndGlass() {
        let item = parseItem(#"[ { "type": "escape", "title": "Esc", "bordered": false, "glass": true } ]"#)
        guard case .title("Esc")? = item?.additionalParameters[.title] else { Issue.record("title"); return }
        guard case .bordered(false)? = item?.additionalParameters[.bordered] else { Issue.record("bordered"); return }
        guard case .glass(true)? = item?.additionalParameters[.glass] else { Issue.record("glass"); return }
    }

    @Test func whenCondition() {
        let item = parseItem(#"[ { "type": "escape", "when": { "app": "Safari", "time": "09:00-17:00" } } ]"#)
        guard case let .when(condition)? = item?.additionalParameters[.when] else { Issue.record("no when"); return }
        #expect(condition.app == "Safari")
        #expect(condition.time == "09:00-17:00")
        #expect(condition.script == nil)
    }
}

@Suite struct FixedActionTests {
    /// A key with a fixed action (escape) keeps it unless the preset gives one for the same trigger.
    @Test func presetActionReplacesBuiltInForSameTrigger() {
        let json = #"[ { "type": "escape", "actions": [ { "trigger": "singleTap", "action": "keyPress", "keycode": 48 } ] } ]"#
        let taps = parseItem(json)?.actions.filter { $0.trigger == .singleTap } ?? []
        #expect(taps.count == 1)
        guard case .keyPress(48)? = taps.first?.value else { Issue.record("not the preset's action"); return }
    }

    @Test func presetActionForOtherTriggerIsAdded() {
        let json = #"[ { "type": "escape", "actions": [ { "trigger": "longTap", "action": "keyPress", "keycode": 48 } ] } ]"#
        let actions = parseItem(json)?.actions ?? []
        guard case .keyPress(53)? = actions.first(where: { $0.trigger == .singleTap })?.value else {
            Issue.record("built-in tap lost"); return
        }
        guard case .keyPress(48)? = actions.first(where: { $0.trigger == .longTap })?.value else {
            Issue.record("preset hold missing"); return
        }
    }

    @Test func legacyActionAlsoReplacesTheTap() {
        let json = #"[ { "type": "escape", "action": "keyPress", "keycode": 48 } ]"#
        let item = parseItem(json)
        #expect(item?.actions.contains { $0.trigger == .singleTap } == false)
        guard case .keyPress(48)? = item?.legacyAction else { Issue.record("legacy action"); return }
    }
}

@Suite struct ItemKeysTests {
    /// Reloads reuse items whose JSON didn't change, whatever the order of its keys.
    @Test func keyOrderDoesNotMatter() throws {
        let a = try #require(TouchBarController.itemKeys(of: Data(#"[ { "type": "staticButton", "title": "A", "width": 40 } ]"#.utf8)))
        let b = try #require(TouchBarController.itemKeys(of: Data(#"[ { "width": 40, "title": "A", "type": "staticButton" } ]"#.utf8)))
        #expect(a == b)
    }

    @Test func changedItemsDiffer() throws {
        let keys = try #require(TouchBarController.itemKeys(of: Data(#"""
            { "items": [ { "type": "staticButton", "title": "A" }, { "type": "staticButton", "title": "B" } ] }
            """#.utf8)))
        #expect(keys.count == 2)
        #expect(keys[0] != keys[1])
    }
}
