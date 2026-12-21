//
//  WindowLayouts.swift
//  Stripe
//
//  The layout key's panel (`"type": "windowSnap", "to": "choose"`): every
//  WindowSnap target as a tile with a tiny screen picture, its part filled.
//  Tapping one moves the front window there.
//

import AppKit

enum WindowLayouts {
    /// Opens the layouts across the bar, the back chevron at `closeSide`.
    static func open(closeSide: Align) {
        let choices: [ChoiceBar.Choice] = WindowSnap.Target.layouts.map { target in
            var choice = ChoiceBar.Choice(caption: "", value: NSAttributedString(), action: { WindowSnap.snap(target) })
            // The next display has no part of the screen to draw: its symbol instead.
            choice.picture = target.region.map { WindowLayoutPicture(region: $0) } ?? symbolView(target.symbol)
            return choice
        }
        ChoiceBar(choices: choices, closeSide: closeSide).open()
    }

    private static func symbolView(_ name: String) -> NSView {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white])))
        let view = NSImageView(image: image ?? NSImage())
        view.setContentHuggingPriority(.required, for: .horizontal)
        return view
    }
}

/// A tiny screen: an outline with the part a layout takes filled.
final class WindowLayoutPicture: NSView {
    static let size = NSSize(width: 30, height: 20)
    private let region: CGRect

    init(region: CGRect) {
        self.region = region
        super.init(frame: NSRect(origin: .zero, size: WindowLayoutPicture.size))
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: WindowLayoutPicture.size.width),
            heightAnchor.constraint(equalToConstant: WindowLayoutPicture.size.height),
        ])
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize { WindowLayoutPicture.size }

    override func draw(_: NSRect) {
        let line: CGFloat = 1.5
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: line / 2, dy: line / 2), xRadius: 3, yRadius: 3)
        outline.lineWidth = line
        NSColor(white: 1, alpha: 0.75).setStroke()
        outline.stroke()
        // Inside the outline, with a hairline gap so the fill reads as a window.
        let inner = bounds.insetBy(dx: line + 1, dy: line + 1)
        let fill = WindowSnap.rect(for: region, in: inner)
        NSColor(white: 1, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: fill, xRadius: 1, yRadius: 1).fill()
    }
}
