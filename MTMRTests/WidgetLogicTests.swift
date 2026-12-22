//
//  WidgetLogicTests.swift
//  StripeTests
//
//  What widgets read and how they word it: replies from the web, figures and
//  units, and what VoiceOver says.
//

import AppKit
import Foundation
import Testing

@Suite struct WeatherReplyTests {
    private func parse(_ json: String) -> WeatherBarItem.Reading? { WeatherBarItem.parse(Data(json.utf8)) }

    @Test func fullReply() {
        let reading = parse(#"{"weather":[{"icon":"10d"}],"main":{"temp":31.9,"temp_min":26.4,"temp_max":33.5}}"#)
        #expect(reading == .init(temperature: 31, icon: "10d", low: 26, high: 34))
    }

    @Test func wholeNumbersAndMissingParts() {
        #expect(parse(#"{"main":{"temp":7}}"#) == .init(temperature: 7))
    }

    @Test(arguments: ["", "[]", "<html>", #"{"cod":401,"message":"Invalid API key"}"#, #"{"main":{"temp":"warm"}}"#])
    func otherRepliesAreSkipped(json: String) {
        #expect(parse(json) == nil)
    }

    @Test func oddSettingsStillMakeAURL() throws {
        let url = try #require(WeatherBarItem.url(latitude: 13.7, longitude: 100.5, units: "a b", apiKey: "k&x"))
        #expect(url.query == "lat=13.7&lon=100.5&units=a%20b&appid=k%26x")
    }

    @Test func yandexPage() {
        let page = #"<div class="fact__temp"><span class="temp__value">+5</span></div>"condition":"rain""#
        #expect(YandexWeatherBarItem.parse(page) == "🌧 +5°C")
        #expect(YandexWeatherBarItem.parse(#"fact__temp temp__value">−2<"#) == "? −2°C")
        #expect(YandexWeatherBarItem.parse("<html></html>") == nil)
    }
}

@Suite struct CurrencyTests {
    @Test func reply() {
        let data = Data(#"{"data":{"currency":"BTC","rates":{"USD":"64000.5","BAD":3}}}"#.utf8)
        #expect(CurrencyBarItem.parse(data, to: "USD") == 64000.5)
        #expect(CurrencyBarItem.parse(data, to: "EUR") == nil)
        #expect(CurrencyBarItem.parse(data, to: "BAD") == nil)
        #expect(CurrencyBarItem.parse(Data("[1]".utf8), to: "USD") == nil)
    }

    @Test func oddCurrencyStillMakesAURL() {
        #expect(CurrencyBarItem.url(from: "U S&D")?.query == "currency=U%20S%26D")
    }

    @Test func text() {
        #expect(CurrencyBarItem.text(1.23456, from: "EUR", to: "USD", full: false) == "€1.23")
        #expect(CurrencyBarItem.text(1.23456, from: "EUR", to: "USD", full: true) == "€$‣1.2346")
        #expect(CurrencyBarItem.text(2, from: "XXX", to: "YYY", full: true) == "XXXYYY‣2.0")
    }
}

@Suite struct NetworkUnitsTests {
    @Test func fittingUnit() {
        func text(_ speed: UInt64) -> String { NetworkBarItem.readable(speed, units: "dynamic") }
        #expect(text(0) == "0 B/s")
        #expect(text(1023) == "1023 B/s")
        #expect(text(1536) == "1.5 KB/s")
        #expect(text(1_048_576) == "1.0 MB/s")
        #expect(text(3_221_225_472) == "3.00 GB/s")
    }

    @Test func fixedUnit() {
        #expect(NetworkBarItem.readable(512, units: "KB/s") == "0.5 KB/s")
        #expect(NetworkBarItem.readable(2048, units: "B/s") == "2048 B/s")
        #expect(NetworkBarItem.readable(0, units: "GB/s") == "0.00 GB/s")
    }
}

@MainActor
@Suite struct SpokenTests {
    @Test func titlesAsWords() {
        #expect(CustomButtonTouchBarItem.spoken(NSAttributedString(string: "Focus\n  Hold: 5 min ")) == "Focus, Hold: 5 min")
        let clock = NSMutableAttributedString(attributedString: StripeReadout.figure("10:30"))
        clock.append(StripeReadout.stacked(StripeReadout.small("Tue"), StripeReadout.small("22 Dec")))
        #expect(CustomButtonTouchBarItem.spoken(clock) == "10:30 Tue, 22 Dec")
    }

    private func item(_ json: String) throws -> CustomButtonTouchBarItem {
        let definition = try #require(parseItem("[\(json)]"))
        return try #require(BarItemFactory(bar: nil).createItem(forIdentifier: .init("spoken"), definition: definition) as? CustomButtonTouchBarItem)
    }

    @Test func plainKeyIsItsTitle() throws {
        let key = try item(#"{ "type": "staticButton", "title": "Hello" }"#)
        #expect(key.spokenLabel == "Hello")
        #expect(key.spokenValue == nil)
    }

    @Test func iconOnlyKeyIsNamedForItsType() throws {
        #expect(try item(#"{ "type": "volumeUp" }"#).spokenLabel == ItemCatalog.info(for: "volumeUp").name)
    }

    @Test func toggleSaysItsState() throws {
        let key = try item(#"{ "type": "caffeinate" }"#)
        #expect(key.spokenLabel == "Keep awake")
        #expect(key.spokenValue == "off")
        key.setBuiltInActive(true)
        #expect(key.spokenValue == "on")
    }

    @Test func theButtonPassesItOnAndPresses() throws {
        let key = try item(#"{ "type": "staticButton", "title": "Hello" }"#)
        var taps = 0
        key.actions = [ItemAction(trigger: .singleTap) { taps += 1 }]
        let cell = try #require((key.view as? NSButton)?.cell)
        #expect(cell.accessibilityLabel() == "Hello")
        #expect(cell.accessibilityPerformPress())
        #expect(taps == 1)
    }

    @Test func panelControls() {
        var backs = 0
        let back = PanelBackButton(pointing: .left) { backs += 1 }
        #expect(back.accessibilityLabel() == "Back")
        #expect(back.accessibilityPerformPress())
        #expect(backs == 1)
        let pages = PanelSegments([.text("a"), .text("b")], names: ["First", "Second"])
        #expect(pages.accessibilityValue() as? String == "First")
        _ = pages.accessibilityPerformPress()
        #expect(pages.accessibilityValue() as? String == "Second")
    }
}

@Suite struct AccentTests {
    @Test func hex() {
        #expect(Accent.green == NSColor(srgbRed: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255, alpha: 1))
    }
}

@MainActor
struct CoveredCardTests {
    @Test func onlyTheTopCardIsInSight() {
        let items = [NSView(), NSView()]
        let look = CardsView.Look(fill: nil, glass: false, glassTint: nil, cornerRadius: 6)
        let deck = CardsView(cards: items.map { (views: [$0], look: look, row: CardRow()) }, options: CardsOptions())
        deck.frame = NSRect(x: 0, y: 0, width: 200, height: 30)
        deck.layoutSubtreeIfNeeded()
        #expect(items.map(\.isOutOfSight) == [false, true])
        // Seen as soon as it starts to come up, not once it has landed.
        deck.advance(1)
        #expect(!items[1].isOutOfSight)
        // A finger pulling the next card up shows it too.
        deck.advance(-1)
        deck.drag(to: 0)
        #expect(items.map(\.isOutOfSight) == [false, true])
        deck.drag(to: -30)
        #expect(items.map(\.isOutOfSight) == [false, false])
    }
}

@MainActor
struct StripSliderTests {
    @Test func knobCoversTheTracksEndsWithoutBeingClipped() throws {
        let slider = CustomSlider(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        (slider.minValue, slider.maxValue) = (0, 100)
        let cell = try #require(slider.cell as? StripSliderCell)
        let track = cell.barRect(flipped: true).insetBy(dx: StripSliderCell.trackInset, dy: 0)
        slider.doubleValue = 0
        let low = cell.knobRect(flipped: true).insetBy(dx: 1, dy: 1) // as drawn
        slider.doubleValue = 100
        let high = cell.knobRect(flipped: true).insetBy(dx: 1, dy: 1)
        #expect(low.minX < track.minX && low.minX >= 0)
        #expect(high.maxX > track.maxX && high.maxX <= slider.bounds.maxX)
    }
}
