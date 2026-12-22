import Foundation
import Testing

@Suite struct ParseConfig {
    @Test func buttonNoAction() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "staticButton",  "title": "Pew" } ]
        """.utf8))
        guard case .staticButton("Pew")? = result.first?.type else { Issue.record("not a button"); return }
        #expect(result.first?.actions.count == 0)
    }

    @Test func buttonKeyCodeAction() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "staticButton",  "title": "Pew", "actions": [ { "trigger": "singleTap", "action": "hidKey", "keycode": 123 } ] } ]
        """.utf8))
        guard case .staticButton("Pew")? = result.first?.type else { Issue.record("not a button"); return }
        guard case .hidKey(keycode: 123)? = result.first?.actions.first(where: { $0.trigger == .singleTap })?.value else {
            Issue.record("no hidKey action"); return
        }
    }

    @Test func buttonKeyCodeLegacyAction() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "staticButton",  "title": "Pew", "action": "hidKey", "keycode": 123 } ]
        """.utf8))
        guard case .staticButton("Pew")? = result.first?.type else { Issue.record("not a button"); return }
        guard case .hidKey(keycode: 123)? = result.first?.legacyAction else { Issue.record("no legacy action"); return }
    }

    @Test func predefinedItem() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "escape" } ]
        """.utf8))
        guard case .staticButton("esc")? = result.first?.type else { Issue.record("not esc"); return }
        guard case .keyPress(keycode: 53)? = result.first?.actions.first(where: { $0.trigger == .singleTap })?.value else {
            Issue.record("no keyPress 53"); return
        }
    }

    @Test func extendedWidthForPredefinedItem() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [  { "type": "escape", "width": 110} ]
        """.utf8))
        guard case .staticButton("esc")? = result.first?.type else { Issue.record("not esc"); return }
        guard case .keyPress(keycode: 53)? = result.first?.actions.first(where: { $0.trigger == .singleTap })?.value else {
            Issue.record("no keyPress 53"); return
        }
        guard case .width(110)? = result.first?.additionalParameters[.width] else { Issue.record("no width"); return }
    }

    @Test func cards() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [ { "type": "cards", "loop": true, "width": 120,
                "cards": [ [ { "type": "staticButton", "title": "A" } ], [ { "type": "cpu" }, { "type": "battery" } ] ] } ]
        """.utf8))
        guard case let .cards(cards, options)? = result.first?.type else { Issue.record("not cards"); return }
        #expect(cards.map { $0.items.count } == [1, 2])
        #expect(options.loop)
        guard case .width(120)? = result.first?.additionalParameters[.width] else { Issue.record("no width"); return }
    }

    @Test func cardsDefaults() throws {
        let result = try JSONDecoder().decode([BarItemDefinition].self, from: Data("""
            [ { "type": "cards" } ]
        """.utf8))
        guard case let .cards(cards, options)? = result.first?.type else { Issue.record("not cards"); return }
        #expect(cards.isEmpty)
        #expect(!options.loop)
    }
}
