//
//  ChoiceBar.swift
//  Stripe
//
//  A panel of choices that opens across the bar from a key: the timer's
//  lengths, the output devices, the screenshot kinds, clipboard entries,
//  Bluetooth batteries, temperatures. It looks like the CPU page: a slab over
//  the main bar, a back chevron and a divider at the key's end, and tiles with
//  a small caption over a value. Tapping a tile closes the panel and runs it;
//  the chevron or a tap on the empty rest closes it. Tiles without an action
//  are readouts.
//
//  Like popovers, it takes over the main bar (TouchBarController.showSubBar),
//  since only one system-modal bar shows at a time.
//

import AppKit

final class ChoiceBar: NSObject, NSTouchBarDelegate {
    struct Choice {
        /// The small uppercase line ("CPU", "TIMER").
        var caption: String
        /// The tile's value, as `ChoiceBar.value` or `ChoiceBar.text` make it.
        var value: NSAttributedString
        /// A word after the caption in the accent color, marking the one in effect ("IN USE").
        var mark: String?
        /// The mark's color; the accent (blue) when nil. A state reads in its own color ("NORMAL" green).
        var markColor: NSColor?
        /// A whole caption in place of `caption` and `mark`, for several colors ("LAST 10 MIN · CPU SSD").
        var captionText: NSAttributedString?
        /// Drawn beside the value: a meter, a graph. Give it a width and a height.
        var accessory: NSView?
        /// Leads the tile, before the caption and value: an icon in a ring. Give it a width and a height.
        var leading: NSView?
        /// Read again each second while the panel shows (a running timer's time left).
        var live: (() -> NSAttributedString)?
        /// Nil: a readout, not a button.
        var action: (() -> Void)?
        /// Run instead of `action` when the tile is held (half a second or more): pinning a copy.
        var holdAction: (() -> Void)?
        /// Filled with the accent color, like an active toggle: the one in effect.
        var lit = false
        /// Drawn faded: a lesser choice (a virtual output).
        var dimmed = false
        /// A divider before the tile, starting a group.
        var dividerBefore = false
        /// A picture shown alone and centered, in place of the caption and value (a window layout). Give it a width and a height.
        var picture: NSView?

        init(caption: String, value: NSAttributedString, mark: String? = nil, markColor: NSColor? = nil,
             captionText: NSAttributedString? = nil, accessory: NSView? = nil, live: (() -> NSAttributedString)? = nil,
             action: (() -> Void)? = nil) {
            self.live = live
            self.caption = caption
            self.value = value
            self.mark = mark
            self.markColor = markColor
            self.captionText = captionText
            self.accessory = accessory
            self.action = action
        }
    }

    /// The panel on the bar, kept alive while it shows.
    private static var shown: ChoiceBar?

    private let choices: [Choice]
    private let closeSide: Align
    /// Readings on one plain strip, divided by lines, instead of tiles.
    private let strip: Bool
    /// A control after the tiles, by the chevron (a volume slider). Not in the scroller, so it keeps its touches.
    private let end: NSView?
    private let rowIdentifier = NSTouchBarItem.Identifier("com.ilfforever.stripe.choices." + UUID().uuidString)
    private var slab: NSView?
    /// Updates the live values each second while the panel shows.
    private var ticker: RepeatingTimer?

    /// `closeSide`: the end of the bar the back chevron sits at (the opening key's side).
    /// `strip`: the choices as one plain line of readings ("CPU 52°  |  SSD 40°") rather than tiles.
    /// `end`: a control after the tiles and a divider, by the chevron.
    init(choices: [Choice], closeSide: Align, strip: Bool = false, end: NSView? = nil) {
        self.choices = choices
        self.closeSide = closeSide
        self.strip = strip
        self.end = end
    }

    /// Closes whichever panel is showing, as a tap on the empty rest does (debug "back").
    static func closeShown() { shown?.close() }

    /// Taps the showing panel's `index`th tile (from 1), as a finger would (debug "choose N").
    static func chooseShown(_ index: Int) {
        guard let panel = shown, panel.choices.indices.contains(index - 1),
              let action = panel.choices[index - 1].action else { return }
        panel.close()
        action()
    }

    func open() {
        ChoiceBar.shown = self
        TouchBarController.shared.showSubBar(identifiers: [rowIdentifier], delegate: self)
    }

    /// Fades the panel out, then brings back the main bar.
    func close() {
        guard ChoiceBar.shown === self else { return }
        ChoiceBar.shown = nil
        ticker?.invalidate()
        ticker = nil
        // Holds the panel strongly until it has faded: `shown` was its only other
        // owner, so with a weak capture it was gone by the end of the fade and
        // the bar stayed blank.
        let restore = {
            // Unless something else (an app switch) has replaced the panel already.
            if TouchBarController.shared.subBarOwner === self { TouchBarController.shared.restoreMainBar() }
        }
        guard let slab = slab else { return restore() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            slab.animator().alphaValue = 0
        }, completionHandler: restore)
    }

    func touchBar(_: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == rowIdentifier else { return nil }
        let tiles = choices.map { choice in
            let tile = ChoiceTile(choice, plain: strip) { [weak self] in
                self?.close()
                choice.action?()
            }
            if let hold = choice.holdAction {
                tile.onHold = { [weak self] in
                    self?.close()
                    hold()
                }
            }
            return tile
        }
        let liveTiles = zip(choices, tiles).compactMap { choice, tile in choice.live.map { (tile, $0) } }
        if !liveTiles.isEmpty {
            ticker = RepeatingTimer(interval: 1, tolerance: 0.05, common: true) { [weak self] in
                guard self.map({ ChoiceBar.shown === $0 }) == true else { return }
                for (tile, value) in liveTiles { tile.setValue(value()) }
            }
        }
        var rowViews: [NSView] = []
        for (index, tile) in tiles.enumerated() {
            if index > 0, strip || choices[index].dividerBefore { rowViews.append(PanelDivider()) }
            rowViews.append(tile)
        }
        let row = NSStackView(views: rowViews)
        row.orientation = .horizontal
        row.spacing = strip ? 2 : 6

        // Scrolls when the tiles are wider than the bar (a long clipboard history).
        // The scroller follows the row's laid-out width through a constraint: the
        // tiles only reach their real width once on the bar.
        let scroller = NSScrollView(frame: NSRect(x: 0, y: 0, width: row.fittingSize.width, height: ItemStyle.barHeight))
        scroller.documentView = row
        scroller.drawsBackground = false
        scroller.contentView.drawsBackground = false
        scroller.hasHorizontalScroller = false
        row.translatesAutoresizingMaskIntoConstraints = false
        let clip = scroller.contentView
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            row.topAnchor.constraint(equalTo: clip.topAnchor),
            row.heightAnchor.constraint(equalToConstant: ItemStyle.barHeight),
            scroller.heightAnchor.constraint(equalToConstant: ItemStyle.barHeight),
        ])
        let natural = scroller.widthAnchor.constraint(equalTo: row.widthAnchor)
        natural.priority = .defaultHigh
        natural.isActive = true
        scroller.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let back = PanelBackButton(pointing: closeSide) { [weak self] in self?.close() }
        let divider = PanelDivider()
        let rest = DismissArea { [weak self] in self?.close() }
        // The tiles sit by the chevron, at the key's end of the bar.
        var views: [NSView] = closeSide == .left ? [back, divider, scroller, rest] : [rest, scroller, divider, back]
        if let end = end {
            // Mirrors with the side: tiles | control | chevron, or chevron | control | tiles.
            views.insert(contentsOf: closeSide == .left ? [end, PanelDivider()] : [PanelDivider(), end],
                         at: 2)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.distribution = .fill
        stack.spacing = 6
        stack.setCustomSpacing(4, after: closeSide == .left ? back : divider)
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        stack.setHuggingPriority(.init(1), for: .horizontal)
        let slab = PanelSlab(content: stack)
        self.slab = slab

        slab.alphaValue = 0
        DispatchQueue.main.async {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                slab.animator().alphaValue = 1
            }
        }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = slab
        return item
    }

    // MARK: Values

    /// A figure in the panels' look: the value in white (or `color`), its unit in gray.
    static func value(_ figure: String, unit: String? = nil, color: NSColor = .white) -> NSAttributedString {
        let result = NSMutableAttributedString(string: figure, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: color,
        ])
        if let unit = unit {
            // Symbols sit against the figure ("52°C", "80%"), words apart ("5 min").
            let gap = figure.isEmpty || !(unit.first?.isLetter ?? false) ? "" : " "
            result.append(NSAttributedString(string: gap + unit, attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: Theme.current.chrome.secondaryText,
            ]))
        }
        return result
    }

    /// An SF Symbol and a word as a tile's value ("⏸ Pause"), in `color`.
    static func control(_ symbol: String, _ word: String, color: NSColor = .white) -> NSAttributedString {
        let result = NSMutableAttributedString()
        if let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))) {
            let attachment = NSTextAttachment()
            attachment.image = glyph
            attachment.bounds = NSRect(x: 0, y: -1.5, width: glyph.size.width, height: glyph.size.height)
            result.append(NSAttributedString(attachment: attachment))
            result.append(NSAttributedString(string: " "))
        }
        result.append(NSAttributedString(string: word, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: color,
        ]))
        return result
    }

    /// Words as a tile's value, on one line, cut short with "…" past `maxWidth`;
    /// `dim` for a note rather than a value ("Nothing copied yet").
    static func text(_ text: String, maxWidth: CGFloat = Theme.current.choices.maxTextWidth, dim: Bool = false) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: dim ? .regular : .medium),
            .foregroundColor: dim ? Theme.current.chrome.secondaryText : NSColor.white,
        ]
        return NSAttributedString(string: fitted(text, maxWidth: maxWidth, attributes: attributes), attributes: attributes)
    }

    /// The choice's text on one line in the key font, cut short with "…" past `maxWidth`.
    static func title(_ text: String, maxWidth: CGFloat) -> NSAttributedString {
        fitted(text, maxWidth: maxWidth, attributes: nil).defaultTouchbarAttributedString
    }

    private static func fitted(_ text: String, maxWidth: CGFloat, attributes: [NSAttributedString.Key: Any]?) -> String {
        func width(_ string: String) -> CGFloat {
            attributes.map { NSAttributedString(string: string, attributes: $0).size().width }
                ?? string.defaultTouchbarAttributedString.size().width
        }
        // Only the start can show, so long text (a copied file) isn't measured whole.
        let line = String(text.prefix(300).split(whereSeparator: \.isNewline).joined(separator: " "))
            .trimmingCharacters(in: .whitespaces)
        guard width(line) > maxWidth else { return line }
        let characters = Array(line)
        var low = 0, high = characters.count
        while low < high { // the longest start that fits with "…"
            let middle = (low + high + 1) / 2
            if width(String(characters[0 ..< middle]).trimmingCharacters(in: .whitespaces) + "…") <= maxWidth {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return String(characters[0 ..< low]).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// One tile of a ChoiceBar: a caption over a value on the panels' rounded fill,
/// lighter while a finger is on it. Readouts don't respond to touches.
private final class ChoiceTile: PanelPressView {
    private var valueLabel: NSTextField?
    private let tappable: Bool
    private let plain: Bool
    private let lit: Bool
    private let onTap: () -> Void
    /// Set by the panel when the choice has a hold action.
    var onHold: (() -> Void)?
    private var pressStart = Date.distantPast

    /// `plain`: no fill, the caption as a gray word beside the value (a strip's reading).
    init(_ choice: ChoiceBar.Choice, plain: Bool = false, onTap: @escaping () -> Void) {
        tappable = choice.action != nil || choice.holdAction != nil
        self.plain = plain
        lit = choice.lit
        self.onTap = onTap
        super.init(frame: .zero)
        if choice.dimmed { alphaValue = 0.6 }
        let chrome = Theme.current.chrome
        if plain {
            let label = NSTextField(labelWithAttributedString: NSAttributedString(string: choice.caption, attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: chrome.secondaryText,
            ]))
            let value = PanelTile.value()
            value.attributedStringValue = choice.value
            valueLabel = value
            label.isHidden = choice.caption.isEmpty
            let stack = NSStackView(views: [label, value])
            stack.orientation = .horizontal
            stack.alignment = .firstBaseline
            stack.spacing = 5
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: ItemStyle.barHeight),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PanelTile.padding),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PanelTile.padding),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            setContentHuggingPriority(.required, for: .horizontal)
            setContentCompressionResistancePriority(.required, for: .horizontal)
            return
        }

        // A picture alone, centered, with a little room each side (a window layout).
        if let picture = choice.picture {
            picture.translatesAutoresizingMaskIntoConstraints = false
            addSubview(picture)
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: ItemStyle.barHeight),
                widthAnchor.constraint(greaterThanOrEqualTo: picture.widthAnchor, constant: 10),
                widthAnchor.constraint(greaterThanOrEqualToConstant: 40),
                picture.centerXAnchor.constraint(equalTo: centerXAnchor),
                picture.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            let snug = widthAnchor.constraint(equalTo: picture.widthAnchor, constant: 10)
            snug.priority = .defaultHigh
            snug.isActive = true
            setContentHuggingPriority(.required, for: .horizontal)
            setContentCompressionResistancePriority(.required, for: .horizontal)
            return
        }

        let caption = PanelTile.caption()
        let captionText = NSMutableAttributedString(string: choice.caption.uppercased(), attributes: [
            .font: caption.font!, .foregroundColor: choice.lit ? NSColor(white: 1, alpha: 0.75) : chrome.captionText,
        ])
        if let mark = choice.mark {
            captionText.append(NSAttributedString(string: (choice.caption.isEmpty ? "" : " · ") + mark.uppercased(), attributes: [
                .font: caption.font!, .foregroundColor: choice.markColor ?? Theme.current.choices.current,
            ]))
        }
        caption.attributedStringValue = choice.captionText ?? captionText
        // No caption: the value alone, centered (a control: "Pause").
        caption.isHidden = choice.captionText == nil && choice.caption.isEmpty && choice.mark == nil
        let value = PanelTile.value()
        value.attributedStringValue = choice.value
        valueLabel = value

        // An accessory (a meter, a graph) sits beside the value: a 30 pt tile has no room under it.
        var valueLine: NSView = value
        if let accessory = choice.accessory {
            let line = NSStackView(views: [value, accessory])
            line.orientation = .horizontal
            line.alignment = .centerY
            line.spacing = 8
            valueLine = line
        }
        let texts = NSStackView(views: [caption, valueLine])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        var stack = texts
        if let lead = choice.leading {
            stack = NSStackView(views: [lead, texts])
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 6
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: ItemStyle.barHeight),
            widthAnchor.constraint(greaterThanOrEqualToConstant: choice.leading == nil ? 84 : 0),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: choice.leading == nil ? PanelTile.padding : 4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        let trailing = stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PanelTile.padding)
        trailing.priority = .init(999) // gives way to the minimum width
        trailing.isActive = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_: NSRect) {
        let chrome = Theme.current.chrome
        if plain, !pressed { return }
        let accent = Theme.current.choices.current
        let fill = lit ? (pressed ? accent.blended(withFraction: 0.2, of: .white) ?? accent : accent)
            : (pressed ? NSColor(white: 1, alpha: 0.22) : chrome.tileFill)
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: chrome.tileRadius, yRadius: chrome.tileRadius).fill()
    }

    func setValue(_ value: NSAttributedString) {
        valueLabel?.attributedStringValue = value
    }

    override func pressBegan(at _: NSPoint) -> Bool {
        pressStart = Date()
        return tappable
    }

    override func released(at _: NSPoint) {
        if let onHold = onHold, Date().timeIntervalSince(pressStart) >= 0.5 { onHold() } else { onTap() }
    }
}

/// A thin level meter for a panel tile: a track and a fill in `color`.
final class PanelMeter: NSView {
    var fraction: CGFloat { didSet { needsDisplay = true } }
    var color: NSColor { didSet { needsDisplay = true } }

    init(fraction: CGFloat, color: NSColor) {
        self.fraction = fraction
        self.color = color
        super.init(frame: .zero)
        heightAnchor.constraint(equalToConstant: Theme.current.chrome.trackHeight).isActive = true
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_: NSRect) {
        let radius = bounds.height / 2
        Theme.current.chrome.track.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        guard fraction > 0 else { return }
        color.setFill()
        let filled = NSRect(x: 0, y: 0, width: max(bounds.height, bounds.width * min(fraction, 1)), height: bounds.height)
        NSBezierPath(roundedRect: filled, xRadius: radius, yRadius: radius).fill()
    }
}
