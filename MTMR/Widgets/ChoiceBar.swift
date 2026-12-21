//
//  ChoiceBar.swift
//  Stripe
//
//  A row of choices that opens across the bar from a key, like a popover's
//  controls: the timer's lengths, the output devices, the screenshot kinds,
//  clipboard entries, Bluetooth batteries. Tapping a choice closes the row and
//  runs it; ✕ (at the key's end of the bar) or a tap on the empty rest closes
//  it. Choices without an action are readouts, drawn without a key.
//
//  Like popovers, it takes over the main bar (TouchBarController.showSubBar),
//  since only one system-modal bar shows at a time.
//

import AppKit

final class ChoiceBar: NSObject, NSTouchBarDelegate {
    struct Choice {
        var title: String
        var symbol: String?
        /// A picture of its own in place of a symbol (an app icon).
        var image: NSImage?
        /// Lit as the one in effect.
        var isCurrent = false
        /// Nil: a readout, not a button.
        var action: (() -> Void)?
    }

    /// The row on the bar, kept alive while it shows.
    private static var shown: ChoiceBar?

    private let choices: [Choice]
    private let closeSide: Align
    private let rowIdentifier = NSTouchBarItem.Identifier("com.ilfforever.stripe.choices." + UUID().uuidString)
    private var items: [NSTouchBarItem] = []

    /// `closeSide`: the end of the bar the ✕ sits at (the opening key's side).
    init(choices: [Choice], closeSide: Align) {
        self.choices = choices
        self.closeSide = closeSide
    }

    func open() {
        ChoiceBar.shown = self
        TouchBarController.shared.showSubBar(identifiers: [rowIdentifier], delegate: self)
    }

    func close() {
        guard ChoiceBar.shown === self else { return }
        ChoiceBar.shown = nil
        // Unless something else (an app switch) has replaced the row already.
        if TouchBarController.shared.subBarOwner === self { TouchBarController.shared.restoreMainBar() }
    }

    func touchBar(_: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == rowIdentifier else { return nil }
        let theme = Theme.current
        let row = NSStackView(views: choices.compactMap { makeChoice($0).view })
        row.orientation = .horizontal
        row.spacing = theme.choices.spacing
        // Scrolls when the choices are wider than the bar (a long clipboard history).
        // The scroller follows the row's laid-out width through a constraint: the
        // keys only reach their real width once on the bar, so a width measured
        // here comes up short and cut the last choice off under the ✕.
        let scroller = NSScrollView(frame: NSRect(x: 0, y: 0, width: row.fittingSize.width, height: 30))
        scroller.documentView = row
        scroller.drawsBackground = false
        scroller.contentView.drawsBackground = false
        scroller.hasHorizontalScroller = false
        row.translatesAutoresizingMaskIntoConstraints = false
        let clip = scroller.contentView
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            row.topAnchor.constraint(equalTo: clip.topAnchor),
            row.heightAnchor.constraint(equalToConstant: 30),
            scroller.heightAnchor.constraint(equalToConstant: 30),
        ])
        let natural = scroller.widthAnchor.constraint(equalTo: row.widthAnchor)
        natural.priority = .defaultHigh
        natural.isActive = true
        let views: [NSView] = [scroller]
        let closeView: NSView = CloseButtonView(theme: theme.closeButton) { [weak self] in self?.close() }
        let dismissArea: NSView = DismissArea { [weak self] in self?.close() }
        var all: [NSView] = views
        if closeSide == .left {
            all.insert(closeView, at: 0)
            all.append(dismissArea)
        } else {
            all.insert(dismissArea, at: 0)
            all.append(closeView)
        }
        let stack = NSStackView(views: all)
        stack.orientation = .horizontal
        stack.spacing = theme.choices.spacing
        if closeSide == .left {
            stack.setCustomSpacing(theme.closeButton.gap, after: closeView)
        } else if let last = views.last {
            stack.setCustomSpacing(theme.closeButton.gap, after: last)
        }
        // Keep the round ✕ whole where it meets the bar's end.
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = stack
        return item
    }

    private func makeChoice(_ choice: Choice) -> NSTouchBarItem {
        let identifier = NSTouchBarItem.Identifier("com.ilfforever.stripe.choice." + UUID().uuidString)
        let button = CustomButtonTouchBarItem(identifier: identifier, title: "")
        button.attributedTitle = ChoiceBar.title(choice.title, maxWidth: Theme.current.choices.maxTextWidth)
        if let image = choice.image {
            button.image = image
        } else if let symbol = choice.symbol {
            button.image = button.stripeSymbol(symbol)
        }
        if let action = choice.action {
            button.actions.append(ItemAction(trigger: .singleTap) { [weak self] in
                self?.close()
                action()
            })
            if choice.isCurrent { button.backgroundColor = Theme.current.choices.current }
        } else {
            button.isBordered = false
        }
        items.append(button)
        return button
    }

    /// The choice's text on one line, cut short with "…" past `maxWidth`.
    static func title(_ text: String, maxWidth: CGFloat) -> NSAttributedString {
        // Only the start can show, so long text (a copied file) isn't measured whole.
        let line = String(text.prefix(300).split(whereSeparator: \.isNewline).joined(separator: " "))
            .trimmingCharacters(in: .whitespaces)
        let full = line.defaultTouchbarAttributedString
        guard full.size().width > maxWidth else { return full }
        let characters = Array(line)
        var low = 0, high = characters.count
        while low < high { // the longest start that fits with "…"
            let middle = (low + high + 1) / 2
            if (String(characters[0 ..< middle]).trimmingCharacters(in: .whitespaces) + "…")
                .defaultTouchbarAttributedString.size().width <= maxWidth {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return (String(characters[0 ..< low]).trimmingCharacters(in: .whitespaces) + "…").defaultTouchbarAttributedString
    }
}
