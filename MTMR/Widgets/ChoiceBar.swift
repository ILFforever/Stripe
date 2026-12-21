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
        /// Nil: a readout, not a button.
        var action: (() -> Void)?

        init(caption: String, value: NSAttributedString, mark: String? = nil, action: (() -> Void)? = nil) {
            self.caption = caption
            self.value = value
            self.mark = mark
            self.action = action
        }
    }

    /// The panel on the bar, kept alive while it shows.
    private static var shown: ChoiceBar?

    private let choices: [Choice]
    private let closeSide: Align
    private let rowIdentifier = NSTouchBarItem.Identifier("com.ilfforever.stripe.choices." + UUID().uuidString)
    private var slab: NSView?

    /// `closeSide`: the end of the bar the back chevron sits at (the opening key's side).
    init(choices: [Choice], closeSide: Align) {
        self.choices = choices
        self.closeSide = closeSide
    }

    /// Closes whichever panel is showing, as a tap on the empty rest does (debug "back").
    static func closeShown() { shown?.close() }

    func open() {
        ChoiceBar.shown = self
        TouchBarController.shared.showSubBar(identifiers: [rowIdentifier], delegate: self)
    }

    /// Fades the panel out, then brings back the main bar.
    func close() {
        guard ChoiceBar.shown === self else { return }
        ChoiceBar.shown = nil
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
            ChoiceTile(choice) { [weak self] in
                self?.close()
                choice.action?()
            }
        }
        let row = NSStackView(views: tiles)
        row.orientation = .horizontal
        row.spacing = 6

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
        let views: [NSView] = closeSide == .left ? [back, divider, scroller, rest] : [rest, scroller, divider, back]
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
    private let tappable: Bool
    private let onTap: () -> Void

    init(_ choice: ChoiceBar.Choice, onTap: @escaping () -> Void) {
        tappable = choice.action != nil
        self.onTap = onTap
        super.init(frame: .zero)
        let chrome = Theme.current.chrome

        let caption = PanelTile.caption()
        let captionText = NSMutableAttributedString(string: choice.caption.uppercased(), attributes: [
            .font: caption.font!, .foregroundColor: chrome.captionText,
        ])
        if let mark = choice.mark {
            captionText.append(NSAttributedString(string: (choice.caption.isEmpty ? "" : " · ") + mark.uppercased(), attributes: [
                .font: caption.font!, .foregroundColor: Theme.current.choices.current,
            ]))
        }
        caption.attributedStringValue = captionText
        let value = PanelTile.value()
        value.attributedStringValue = choice.value

        let stack = NSStackView(views: [caption, value])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: ItemStyle.barHeight),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 84),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PanelTile.padding),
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
        (pressed ? NSColor(white: 1, alpha: 0.22) : chrome.tileFill).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: chrome.tileRadius, yRadius: chrome.tileRadius).fill()
    }

    override func pressBegan(at _: NSPoint) -> Bool { tappable }

    override func released(at _: NSPoint) { onTap() }
}
