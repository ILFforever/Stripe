//
//  LinkedStyles.swift
//  Stripe
//
//  Named styles that items use by reference. A preset lists them under
//  "styles", and an item picks one with "useStyle":
//
//    { "stripe": 1,
//      "styles": { "Accent": { "background": "#0A84FF", "cornerRadius": 15, "fontWeight": "semibold" } },
//      "items": [ { "type": "staticButton", "title": "Deploy", "useStyle": "Accent" },
//                 { "type": "dnd", "useStyle": "Accent", "background": "#333333" } ] }
//
//  Editing a style changes every item that uses it. Anything an item sets
//  itself wins over its style (the second item keeps its own background).
//  Styles hold looks: what an item is and does (its type, items, actions,
//  conditions, position) can't come from a style. Each preset has its own
//  styles; a per-app preset doesn't see the main preset's.
//

import Foundation

enum LinkedStyles {
    /// The item key naming the style it uses.
    static let key = "useStyle"

    /// Keys a style can't set: what an item is, holds, does and where it sits.
    static let excludedKeys: Set<String> = ["type", "items", "cards", "actions", "action", "longAction", "align", "when",
                                            "activeWhen", "matchAppId", key]

    /// The look keys "New Style from This Item" moves into a style: the Style
    /// tab's rows (off and on), glass, and the key's shape.
    static let lookKeys: [String] = [
        "symbol", "iconColor", "background", "bordered", "style", "cornerRadius", "glass", "glassTint",
        "fontSize", "fontWeight", "textColor", "monospacedDigits", "pressedBackground",
        "activeBackground", "activeSymbol", "activeIconColor", "activeTextColor", "activeTitle",
    ]

    /// `items` (a preset's item list, as JSON) with each item's style filled in
    /// under its own settings, inside groups, popovers, folders and cards too.
    static func apply(_ styles: [String: Any], to items: [Any]) -> [Any] {
        items.map { apply(styles, toItem: $0) }
    }

    private static func apply(_ styles: [String: Any], toItem value: Any) -> Any {
        guard var item = value as? [String: Any] else { return value }
        if let name = item[key] as? String, let style = styles[name] as? [String: Any] {
            for (styleKey, styleValue) in style where !excludedKeys.contains(styleKey) && item[styleKey] == nil {
                item[styleKey] = styleValue
            }
        }
        if let children = item["items"] as? [Any] {
            item["items"] = apply(styles, to: children)
        }
        // A deck's cards: lists of items, or objects holding their items.
        if let cards = item["cards"] as? [Any] {
            item["cards"] = cards.map { card -> Any in
                if let list = card as? [Any] { return apply(styles, to: list) }
                return apply(styles, toItem: card)
            }
        }
        return item
    }
}
