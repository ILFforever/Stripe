//
//  Theme.swift
//  Stripe
//
//  How Stripe draws what it draws itself. Two themes:
//
//  - Stripe: the current look.
//  - MTMR: the classic look, restoring how MTMR drew the things it had: a text
//    battery ("⚡️64%" with the time raised beside it), "⏳" placeholders while
//    widgets load, static play/pause and mute icons, and plain sliders.
//
//  Chosen per item ("theme": "mtmr"; Stripe when unset), in Settings on the
//  item's Style tab. Features new in Stripe (groups, popovers, the Battery
//  Overview…) look the same in both, and styles set on an item in the preset
//  always win over the theme.
//

import AppKit

/// The colors Stripe's own designs share: Apple's dark-mode system colors, at
/// fixed values, so a reading looks the same whatever the Mac's appearance.
enum Accent {
    static let green = rgb(0x30D158)
    static let yellow = rgb(0xFFD60A)
    static let orange = rgb(0xFF9F0A)
    static let red = rgb(0xFF453A)
    static let cyan = rgb(0x64D2FF)
    static let blue = rgb(0x0A84FF)
    static let indigo = rgb(0x5E5CE6)
    /// The tile standing in for artwork when nothing plays.
    static let emptyArtwork = rgb(0x2C2C2E)

    static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

struct Theme {
    enum Name: String, CaseIterable {
        case stripe, mtmr

        var title: String {
            switch self {
            case .stripe: return "Stripe"
            case .mtmr: return "MTMR"
            }
        }
    }

    let name: Name

    /// The battery as a drawn icon (Stripe) rather than text (MTMR).
    var drawnBattery = true
    /// Widgets stay hidden until their first value, then fade in (Stripe),
    /// rather than showing "⏳" meanwhile (MTMR).
    var fadeInFirstTitle = true
    /// Play/pause lights the half a tap will do (Stripe); MTMR's icon is static.
    var litPlayPause = true
    /// Mute's icon follows the volume (Stripe); MTMR's is a static mute icon.
    var liveMuteIcon = true
    /// Sliders sit on a panel with icons at each end (Stripe); MTMR's are plain.
    var sliderPanels = true
    /// Keys and buttons drawn Stripe's way (see StripeKeys); MTMR's as MTMR drew them.
    var restyledKeys = true
    /// Readouts and toggles in Stripe's designs (clock with its date, CPU with a
    /// meter, colored network arrows, toggles lit when on…); MTMR's as it had them.
    var stripeWidgets = true

    struct CloseButton {
        var background: NSColor
        var glyph: NSColor
        var diameter: CGFloat
        var glyphSize: CGFloat
        /// Extra space between the close button and the controls it closes.
        var gap: CGFloat
    }

    var closeButton: CloseButton

    /// How a deck of cards (CardsBarItem) looks and moves.
    struct Deck {
        /// Space between a card's edges and its widest row.
        var padding: CGFloat = 8
        /// How much more of each card behind the top one shows at the deck's edge;
        /// a deck that moves up or down shows one card behind, by less, as the bar is only 30 points tall.
        var edgeStep: CGFloat = 3
        var verticalEdgeStep: CGFloat = 2
        /// The top card's scale and shade, then the cards one and two behind it.
        var scales: [CGFloat] = [1, 0.88, 0.78]
        var shades: [Float] = [0, 0.38, 0.58]
        /// Marks a card's edge behind a solid (not glass) deck, which has no bright rim.
        var outline = NSColor(white: 1, alpha: 0.16)
        /// While cards move, the deck's left edge blurs over this width, by this
        /// radius, and its last points fade out, so nothing ends on a hard line.
        var softEdgeWidth: CGFloat = 22
        var softEdgeBlur: CGFloat = 4
        var fadeWidth: CGFloat = 2
        var duration: CFTimeInterval = 0.4
        /// A drag has to go a third of the card, and at least this far, to change cards.
        var minimumSwipe: CGFloat = 44
        /// The least room a slider, or a scrolling strip (Dock, Up Next), gets on a card.
        var sliderWidth: CGFloat = 160
        var stripWidth: CGFloat = 200
    }

    var deck = Deck()

    /// A row of choices opened across the bar (ChoiceBar): timer lengths, output
    /// devices, screenshot kinds, clipboard entries.
    struct Choices {
        /// The key of the choice in effect (the current output device).
        var current = Accent.blue
        var spacing: CGFloat = 8
        /// The widest a text choice (a clipboard entry) gets before it's cut short.
        var maxTextWidth: CGFloat = 160
    }

    var choices = Choices()

    /// Colors of Stripe's own readouts and timers.
    struct Readouts {
        /// A timer counting down, and one that has finished.
        var timer = Accent.orange
        var timerDone = Accent.green
        /// Running low (disk space, a device's battery) and nearly out.
        var low = Accent.orange
        var critical = Accent.red
    }

    var readouts = Readouts()

    /// What the widgets Stripe draws itself share, so they match each other (and
    /// the system's own keys) and a theme can change them in one place.
    struct Chrome {
        /// The standard key's rounding, for keys and slider panels Stripe draws.
        var keyRadius: CGFloat = 6
        /// The gray of a key Stripe draws (a slider's panel).
        var keyFill = NSColor(white: 1, alpha: 0.14)
        /// Tiles and controls inside a panel (Battery Overview, Claude, panel buttons).
        var tileRadius: CGFloat = 7
        var tileFill = NSColor(white: 1, alpha: 0.1)
        /// A tile's small caption above its value, and the units and words beside a value.
        var captionText = NSColor(white: 1, alpha: 0.5)
        var secondaryText = NSColor(white: 1, alpha: 0.6)
        /// A thin progress track (a song's): its height and its unfilled part.
        var trackHeight: CGFloat = 3
        var track = NSColor(white: 1, alpha: 0.22)
    }

    var chrome = Chrome()

    /// Matches macOS's own Touch Bar controls (measured from the system volume
    /// control): a small light-gray circle with a bold black ✕.
    static let stripe = Theme(
        name: .stripe,
        closeButton: CloseButton(
            background: NSColor(srgbRed: 0xC0 / 255, green: 0xC0 / 255, blue: 0xC0 / 255, alpha: 1),
            glyph: .black,
            diameter: 22,
            glyphSize: 10,
            gap: 20
        )
    )

    static let mtmr = Theme(name: .mtmr, drawnBattery: false, fadeInFirstTitle: false, litPlayPause: false,
                            liveMuteIcon: false, sliderPanels: false, restyledKeys: false, stripeWidgets: false, closeButton: stripe.closeButton)

    static func named(_ name: Name) -> Theme {
        return name == .mtmr ? mtmr : stripe
    }

    /// The theme of the item being built (BarItemFactory.createItem sets
    /// it around each item), else Stripe's. Items keep the one they were built
    /// with (CustomButtonTouchBarItem.theme).
    static var current: Theme {
        return building ?? stripe
    }

    static var building: Theme?
}

/// Stripe's look for keys and buttons. Only fills in what the preset leaves
/// unset, so an item's own settings always win.
enum StripeKeys {
    /// Text buttons are pills.
    static let pillTypes: Set<String> = ["staticButton", "appleScriptTitledButton", "inputsource", "shortcut"]
    static let pillRadius = ItemStyle.barHeight / 2
    static let standardRadius = Theme.stripe.chrome.keyRadius

    /// SF Symbols in place of MTMR's pictures, matching the system's own keys.
    static let symbols = [
        "brightnessDown": "sun.min", "brightnessUp": "sun.max",
        "illuminationDown": "light.min", "illuminationUp": "light.max",
        "delete": "delete.left",
        "sleep": "moon.zzz", "displaySleep": "display",
        "volumeDown": "speaker.wave.1.fill", "volumeUp": "speaker.wave.3.fill",
        "close": "chevron.left",
    ]

    static let caffeinateColor = Accent.rgb(0xA0612B)
    /// Toggles sit on a key in Stripe's design, lit in their own color while on.
    static let toggleColors: [String: NSColor] = [
        "dnd": Accent.indigo,
        "nightShift": Accent.rgb(0xC4721A),
        "darkMode": Accent.blue,
        "mute": Accent.rgb(0xC0392B),
        "caffeinate": caffeinateColor,
        // Lit while it runs.
        "shortcut": Accent.rgb(0x7D3CC8),
    ]
    /// Toggles MTMR drew without a key, which Stripe puts on one.
    static let keyedToggles: Set<String> = ["dnd", "nightShift", "darkMode"]
    /// Items MTMR put on a key, which Stripe sits straight on the bar: readouts,
    /// and a folder's close chevron.
    static let bareReadouts: Set<String> = ["network", "weather", "yandexWeather", "currency", "close"]

    /// Names a key with an icon and no title of its own (volume up, next) after its type, for VoiceOver, in either theme.
    static func nameKey(_ button: CustomButtonTouchBarItem, definition: BarItemDefinition) {
        let type = definition.typeName
        if button.title.isEmpty, button.keyName == nil, Swift.type(of: button).spokenName == nil, !pillTypes.contains(type) {
            button.keyName = ItemCatalog.info(for: type).name
        }
    }

    static func apply(to button: CustomButtonTouchBarItem, definition: BarItemDefinition) {
        let type = definition.typeName
        var style = button.style
        if Theme.current.stripeWidgets {
            if let color = toggleColors[type], style.activeBackground == nil { style.activeBackground = color }
            if keyedToggles.contains(type), definition.additionalParameters[.bordered] == nil,
               definition.additionalParameters[.background] == nil {
                button.isBordered = true
            }
            // Readouts sit straight on the bar, like the CPU.
            if bareReadouts.contains(type), definition.additionalParameters[.bordered] == nil,
               definition.additionalParameters[.background] == nil {
                button.isBordered = false
            }
        }
        // A folder shows its icon beside its name.
        if type == "group", Theme.current.stripeWidgets, style.symbol == nil, definition.additionalParameters[.image] == nil {
            style.symbol = "folder.fill"
        }
        if let symbol = symbols[type], style.symbol == nil {
            style.symbol = symbol
        }
        // An icon stands in for MTMR's "del" and "☕️", the built-in one or the preset's.
        if ["delete", "sleep", "displaySleep"].contains(type), definition.additionalParameters[.title] == nil { button.title = "" }
        // The Shortcut's Color design: a standard key in its color, the name in semibold.
        if case .shortcut(_, design: .color, _) = definition.type {
            style.fontWeight = style.fontWeight ?? .semibold
            style.iconColor = style.iconColor ?? .white // solid, as template symbols draw dimmed on a color
            if style.cornerRadius == nil { style.cornerRadius = standardRadius }
        }
        if type == "escape" || type == "group" || pillTypes.contains(type) {
            style.fontWeight = style.fontWeight ?? .medium
        }
        if pillTypes.contains(type), style.cornerRadius == nil {
            style.cornerRadius = pillRadius
        }
        // The Pomodoro's Start pill: a dark red pill.
        if case .pomodoro(_, _, design: .pill) = definition.type {
            if style.cornerRadius == nil { style.cornerRadius = pillRadius }
            if definition.additionalParameters[.background] == nil { button.backgroundColor = PomodoroBarItem.pillColor }
        }
        // Drawn by Stripe at the standard key's rounding: the system's key has a
        // minimum width and doesn't center a narrower picture in it.
        if type == "performance", style.cornerRadius == nil {
            style.cornerRadius = standardRadius
        }
        button.style = style
    }
}
