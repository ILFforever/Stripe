//
//  PanelControls.swift
//  Stripe
//
//  What the panels that open across the bar are built from (Battery Overview, the
//  CPU page, Now Playing, Claude, ChoiceBar), so they look and behave alike.
//
//  - BarPanel: puts a panel in place of the main bar, keeps it up to date, and
//    brings the main bar back.
//  - PanelSlab, PanelRow, PanelTile, PanelDivider, PanelSpacer, PanelMeter: the
//    raised background, its row with the back chevron, and the tiles on it.
//  - PanelBackButton, PanelActionButton, PanelSegments: controls in the panels'
//    own look rather than AppKit's: rounded like the tiles, a highlight while a
//    finger is on them, a haptic click when it lands, and the action when it
//    lifts inside (sliding off cancels). All are PanelPressViews.
//  - DismissArea: the empty rest of the bar, which closes the panel.
//

import Cocoa

/// A panel over the main bar: fades in, refreshes on a timer while it shows
/// (paused while the displays sleep), and fades out to the main bar.
class BarPanel: NSObject, NSTouchBarDelegate {
    private let identifier: NSTouchBarItem.Identifier
    private var view: NSView?
    private var timer: RepeatingTimer?

    var isOpen: Bool { timer != nil }

    init(name: String) {
        identifier = NSTouchBarItem.Identifier("com.ilfforever.stripe." + name)
    }

    /// Brings the shown views up to date.
    func refresh() {}
    /// The panel is off the bar: drop its contents.
    func closed() {}

    func present(_ view: NSView, refreshingEvery interval: TimeInterval, tolerance: TimeInterval) {
        self.view = view
        view.alphaValue = 0
        TouchBarController.shared.showSubBar(identifiers: [identifier], delegate: self)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            view.animator().alphaValue = 1
        }
        timer = RepeatingTimer(interval: interval, tolerance: tolerance) { [weak self] in self?.update() }
    }

    /// Fades the panel out, then brings back the main bar.
    func close() {
        guard isOpen, let view = view else { return }
        stopTimer()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            view.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // Unless it was reopened while fading out.
            guard let self = self, self.view === view, !self.isOpen else { return }
            self.view = nil
            self.closed()
            TouchBarController.shared.restoreMainBar()
        })
    }

    /// Refreshes, unless something else (a preset reload) has taken the bar back.
    func update() {
        guard isOpen else { return }
        guard TouchBarController.shared.subBarOwner === self else {
            stopTimer()
            view = nil
            closed()
            return
        }
        refresh()
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func touchBar(_: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == self.identifier, let view = view else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = view
        return item
    }
}

/// Empty room that stretches, standing in for the top-apps tile when it's off.
final class PanelSpacer: NSView {
    init() {
        super.init(frame: .zero)
        setContentHuggingPriority(.init(1), for: .horizontal)
        heightAnchor.constraint(equalToConstant: ItemStyle.barHeight).isActive = true
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// A panel's contents in a row, with the back chevron and a divider at the `side` end.
/// Spare room goes to the one view that hugs almost not at all, so the chevron stays at the end.
final class PanelRow: NSStackView {
    /// `backGap`: the space between the chevron and the divider, when not the row's 6.
    init(_ views: [NSView], back side: Align, backGap: CGFloat? = nil, onClose: @escaping () -> Void) {
        super.init(frame: .zero)
        let back = PanelBackButton(pointing: side, action: onClose), divider = PanelDivider()
        setViews(side == .left ? [back, divider] + views : views + [divider, back], in: .leading)
        orientation = .horizontal
        distribution = .fill
        spacing = 6
        if let gap = backGap { setCustomSpacing(gap, after: side == .left ? back : divider) }
        edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        setHuggingPriority(.init(1), for: .horizontal)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// The raised background a panel sits on, spanning the bar, so the panel reads
/// as a layer over the main bar.
final class PanelSlab: NSView {
    init(content: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.07).cgColor
        layer?.cornerRadius = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: ItemStyle.barHeight),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        // Take the bar's full width.
        setContentHuggingPriority(.init(1), for: .horizontal)
    }

    /// Pinned to the width the bar gives the panel, so its edges and the back
    /// button stay put as the tiles' contents change.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        fullWidth?.isActive = false
        fullWidth = superview.map { widthAnchor.constraint(equalTo: $0.widthAnchor) }
        fullWidth?.isActive = true
    }

    private var fullWidth: NSLayoutConstraint?

    /// Called after each layout, e.g. to drop tiles that no longer fit.
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// The thin vertical line between a panel's back button and its tiles.
final class PanelDivider: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 1, height: 18) }

    override func draw(_: NSRect) {
        NSColor(white: 1, alpha: 0.25).setFill()
        bounds.fill()
    }
}

/// A chevron pointing toward the bar's edge that closes the panel: a rounded
/// highlight fades in while pressed, and the chevron nudges toward the edge.
final class PanelBackButton: PanelPressView {
    private let symbol: String
    /// Which way the chevron nudges while pressed: toward the bar's edge.
    private let nudge: CGFloat
    private let onTap: () -> Void

    override var pressed: Bool {
        didSet {
            guard pressed != oldValue else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = pressed ? 0.08 : 0.2
                context.allowsImplicitAnimation = true
                layer?.backgroundColor = NSColor(white: 1, alpha: pressed ? 0.22 : 0).cgColor
            }
        }
    }

    init(pointing side: Align, action: @escaping () -> Void) {
        symbol = side == .left ? "chevron.left" : "chevron.right"
        nudge = side == .left ? -2 : 2
        onTap = action
        super.init(frame: .zero)
        layer?.cornerRadius = Theme.current.chrome.tileRadius
        setAccessibilityLabel("Back")
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 34, height: ItemStyle.barHeight) }

    override func draw(_: NSRect) {
        drawCentered(NSImage.symbol(symbol, size: 15, weight: .semibold, color: NSColor(white: 1, alpha: 0.9)), dx: pressed ? nudge : 0)
    }

    override func released(at _: NSPoint) {
        HapticFeedback.instance.tap(type: .back)
        onTap()
    }
}

/// One section of a panel: a small caption over its content, on a rounded card.
final class PanelTile: NSView {
    static let padding: CGFloat = 10

    /// `width`: a fixed width. `stretches`: takes up whatever room is left over.
    /// `compressible`: sized by its content, which may give up room when there's none.
    init(caption: NSTextField, content: NSView, width: CGFloat? = nil, stretches: Bool = false,
         compressible: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.current.chrome.tileFill.cgColor
        layer?.cornerRadius = Theme.current.chrome.tileRadius

        let stack = NSStackView(views: [caption, content])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: ItemStyle.barHeight),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PanelTile.padding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PanelTile.padding),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        caption.setContentCompressionResistancePriority(compressible ? .defaultLow : .required, for: .horizontal)
        if let width = width {
            widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        setContentCompressionResistancePriority(compressible ? .defaultLow : .required, for: .horizontal)
        // Like DismissArea: the bar widens a view only if it hugs almost not at all.
        let hugging: NSLayoutConstraint.Priority = stretches ? .init(1) : .required
        setContentHuggingPriority(hugging, for: .horizontal)
        stack.setHuggingPriority(hugging, for: .horizontal)
        content.setContentHuggingPriority(hugging, for: .horizontal)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static let captionFont = NSFont.systemFont(ofSize: 9, weight: .semibold)

    static func caption(_ text: String = "") -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = captionFont
        label.textColor = Theme.current.chrome.captionText
        return label
    }

    static func value() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }

    /// Values in white, the rest in gray.
    static func text(_ parts: [(String, Bool)]) -> NSAttributedString {
        text(parts.map { ($0.0, $0.1, nil) })
    }

    /// The same, with a color of its own for any part that has one.
    static func text(_ parts: [(String, Bool, NSColor?)]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (string, isValue, color) in parts {
            result.append(NSAttributedString(string: string, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: isValue ? 14 : 12, weight: isValue ? .semibold : .regular),
                .foregroundColor: color ?? (isValue ? NSColor.white : Theme.current.chrome.secondaryText),
            ]))
        }
        return result
    }

    /// A top-apps entry: the app's small icon and its figure.
    static func appEntry(icon: NSImage?, name: String, figure: String) -> NSStackView {
        let entry = NSStackView()
        entry.orientation = .horizontal
        entry.spacing = 4
        if let icon = icon {
            let image = NSImageView(image: icon)
            image.imageScaling = .scaleProportionallyUpOrDown
            image.widthAnchor.constraint(equalToConstant: 14).isActive = true
            image.heightAnchor.constraint(equalToConstant: 14).isActive = true
            image.setAccessibilityLabel(name)
            entry.addArrangedSubview(image)
        }
        let value = PanelTile.value()
        value.attributedStringValue = text([(figure, true)])
        entry.addArrangedSubview(value)
        return entry
    }
}

/// A thin level meter for a panel tile: a track and a fill in `color`.
final class PanelMeter: NSView {
    var fraction: CGFloat { didSet { needsDisplay = true } }
    var color: NSColor { didSet { needsDisplay = true } }
    /// The width of a meter beside a tile's value.
    static let tileWidth: CGFloat = 44

    init(fraction: CGFloat, color: NSColor, width: CGFloat? = nil) {
        self.fraction = fraction
        self.color = color
        super.init(frame: .zero)
        heightAnchor.constraint(equalToConstant: Theme.current.chrome.trackHeight).isActive = true
        if let width = width { widthAnchor.constraint(equalToConstant: width).isActive = true }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_: NSRect) {
        StripeReadout.drawBar(in: bounds, fraction: fraction, color: color, least: bounds.height)
    }
}

/// Fills the unused part of an expanded bar; tapping it closes the popover or panel.
/// It has no intrinsic width, so the stack stretches it over the leftover space.
class DismissArea: NSView {
    private let onTap: () -> Void

    init(onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentCompressionResistancePriority(.init(1), for: .horizontal)
        heightAnchor.constraint(equalToConstant: ItemStyle.barHeight).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Close")
        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func accessibilityPerformPress() -> Bool {
        onTap()
        return true
    }

    @objc private func tapped() {
        onTap()
    }
}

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
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func accessibilityPerformPress() -> Bool {
        let middle = NSPoint(x: bounds.midX, y: bounds.midY)
        guard pressBegan(at: middle) else { return false }
        released(at: middle)
        return true
    }

    /// Draws `image` in the middle, `dx` points across from it.
    func drawCentered(_ image: NSImage?, dx: CGFloat = 0) {
        guard let image = image else { return }
        let size = image.size
        image.draw(in: NSRect(x: (bounds.width - size.width) / 2 + dx, y: (bounds.height - size.height) / 2, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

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
        setAccessibilityLabel(title)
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
        let glyph = NSImage.symbol(symbol, size: 12, weight: .bold, color: .white)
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
    /// What each segment is, for VoiceOver.
    private let names: [String]
    var selected: Int { didSet { needsDisplay = true } }
    var onChange: ((Int) -> Void)?
    private static let segmentWidth: CGFloat = 38

    init(_ glyphs: [Glyph], names: [String] = [], selected: Int = 0) {
        self.glyphs = glyphs
        self.names = names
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

    override func accessibilityLabel() -> String? { "Page" }

    override func accessibilityValue() -> Any? {
        names.indices.contains(selected) ? names[selected] : "\(selected + 1) of \(glyphs.count)"
    }

    /// Steps to the next segment.
    override func accessibilityPerformPress() -> Bool {
        guard !glyphs.isEmpty else { return false }
        choose((selected + 1) % glyphs.count)
        return true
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
            guard let image = NSImage.symbol(name, size: 13, weight: .semibold, color: NSColor(white: 1, alpha: alpha)) else { return }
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
        choose(segment(at: point))
    }

    private func choose(_ index: Int) {
        guard index != selected else { return }
        selected = index
        onChange?(index)
    }
}
