//
//  PanelControls.swift
//  Stripe
//
//  Controls for panels, in the panels' own look rather than AppKit's: rounded
//  like the tiles, a highlight while a finger is on them, a haptic click when it
//  lands, and the action when it lifts inside (sliding off cancels), as
//  PanelBackButton does.
//
//  - PanelActionButton: an icon and a label on a tinted fill (Claude's Yes / No).
//  - PanelSegments: a few icons on one tile, the chosen one lit (Claude's pages).
//

import Cocoa

/// Tracks a press the way the bar's keys do; subclasses draw `pressed`.
class PanelPressView: NSView {
    var pressed = false {
        didSet { if pressed != oldValue { needsDisplay = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let press = NSPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        press.allowedTouchTypes = .direct
        addGestureRecognizer(press)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    /// Where the press landed, for views with several parts.
    private(set) var pressPoint = NSPoint.zero

    /// The finger went down at `point` (in this view); return false to ignore the press.
    func pressBegan(at _: NSPoint) -> Bool { true }
    /// The finger lifted inside.
    func released(at _: NSPoint) {}

    @objc private func handlePress(_ recognizer: NSPressGestureRecognizer) {
        let point = recognizer.location(in: self)
        let inside = bounds.contains(point)
        switch recognizer.state {
        case .began:
            guard pressBegan(at: point) else { return }
            pressPoint = point
            pressed = true
            HapticFeedback.instance.tap(type: .click)
        case .changed:
            pressed = inside
        case .ended:
            let wasPressed = pressed
            pressed = false
            if inside, wasPressed { released(at: pressPoint) }
        default:
            pressed = false
        }
    }
}

/// An icon and a label on a tinted, rounded fill; lighter while pressed.
final class PanelActionButton: PanelPressView {
    private let symbol: String
    private let title: String
    private let tint: NSColor
    private let action: () -> Void
    private static let font = NSFont.systemFont(ofSize: 13, weight: .semibold)

    init(symbol: String, title: String, tint: NSColor, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.tint = tint
        self.action = action
        super.init(frame: .zero)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let text = NSAttributedString(string: title, attributes: [.font: Self.font]).size().width
        return NSSize(width: ceil(text) + 14 + 5 + 2 * 12, height: ItemStyle.barHeight)
    }

    override func draw(_: NSRect) {
        let fill = pressed ? tint.blended(withFraction: 0.25, of: .white) ?? tint : tint
        fill.setFill()
        let radius = Theme.current.chrome.tileRadius
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        let text = NSAttributedString(string: title, attributes: [.font: Self.font, .foregroundColor: NSColor.white])
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        let glyphSize = glyph?.size ?? .zero
        let width = glyphSize.width + 5 + text.size().width
        var x = (bounds.width - width) / 2
        glyph?.draw(in: NSRect(x: x, y: (bounds.height - glyphSize.height) / 2, width: glyphSize.width, height: glyphSize.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        x += glyphSize.width + 5
        text.draw(at: NSPoint(x: x, y: (bounds.height - text.size().height) / 2))
    }

    override func released(at _: NSPoint) { action() }
}

/// A few icons on one tile, like a segmented control in the panels' look: the
/// chosen one sits on a lighter pill; a pressed one lights up too.
final class PanelSegments: PanelPressView {
    /// Each segment: an image (drawn as is) or an SF Symbol name, and what it's for.
    enum Glyph { case image(NSImage), symbol(String), text(String) }

    private let glyphs: [Glyph]
    var selected: Int { didSet { needsDisplay = true } }
    var onChange: ((Int) -> Void)?
    private static let segmentWidth: CGFloat = 38

    init(_ glyphs: [Glyph], selected: Int = 0) {
        self.glyphs = glyphs
        self.selected = selected
        super.init(frame: .zero)
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(glyphs.count) * Self.segmentWidth + 4, height: ItemStyle.barHeight)
    }

    private func segment(at point: NSPoint) -> Int {
        min(max(Int((point.x - 2) / Self.segmentWidth), 0), glyphs.count - 1)
    }

    private func rect(of index: Int) -> NSRect {
        NSRect(x: 2 + CGFloat(index) * Self.segmentWidth, y: 2, width: Self.segmentWidth, height: bounds.height - 4)
    }

    override func draw(_: NSRect) {
        let chrome = Theme.current.chrome
        chrome.tileFill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: chrome.tileRadius, yRadius: chrome.tileRadius).fill()
        for index in glyphs.indices {
            let lit = index == selected
            let touching = pressed && segment(at: pressPoint) == index
            if lit || touching {
                NSColor(white: 1, alpha: lit ? (touching ? 0.32 : 0.24) : 0.14).setFill()
                NSBezierPath(roundedRect: rect(of: index), xRadius: 5, yRadius: 5).fill()
            }
            draw(glyphs[index], in: rect(of: index), lit: lit)
        }
    }

    private func draw(_ glyph: Glyph, in rect: NSRect, lit: Bool) {
        let alpha: CGFloat = lit ? 1 : 0.6
        switch glyph {
        case let .image(image):
            let size = NSSize(width: 22, height: 15)
            image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
        case let .symbol(name):
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(white: 1, alpha: alpha)]))
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
            let size = image.size
            image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        case let .text(text):
            let string = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: NSColor(white: 1, alpha: alpha)])
            let size = string.size()
            string.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        }
    }

    override func released(at point: NSPoint) {
        let index = segment(at: point)
        guard index != selected else { return }
        selected = index
        onChange?(index)
    }
}
