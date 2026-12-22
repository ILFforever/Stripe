//
//  ClusterBarItem.swift
//  Stripe
//
//  Several items drawn as one key: side by side on a shared background, with
//  optional dividers, e.g. previous / play / next. Unlike a group (a folder that
//  opens a sub-bar), a cluster's items are always on the bar.
//
//    { "type": "cluster",
//      "items": [{ "type": "previous" }, { "type": "play" }, { "type": "next" }],
//      "background": "#444444", "style": "pill",   // or "bordered": false for none
//      "dividers": true, "spacing": 0, "itemWidth": 40, "padding": 6 }
//

import Cocoa

struct ClusterOptions {
    /// Thin lines between the items.
    var dividers = false
    /// Space between the items.
    var spacing: CGFloat = 0
    /// Minimum width of each item, so icon-only keys get room to tap.
    var itemWidth: CGFloat?
    /// Space between the background's edges and the first and last items.
    var padding: CGFloat?
}

class ClusterBarItem: NSCustomTouchBarItem, TearDownable {
    private var children: [(item: NSTouchBarItem, definition: BarItemDefinition)] = []
    /// Passed in rather than read from `TouchBarController.shared`, which isn't
    /// available yet while the bar loads its first preset during its own init.
    private unowned let bar: TouchBarController

    /// The background of a key with no color of its own: the same gray as a key.
    static var standardBackground: NSColor {
        CustomButtonTouchBarItem.glass ? CustomButtonTouchBarItem.glassFill : CustomButtonTouchBarItem.standardKeyColor
    }
    static let standardCornerRadius = Theme.stripe.chrome.keyRadius

    init(identifier: NSTouchBarItem.Identifier, items definitions: [BarItemDefinition], options: ClusterOptions,
         definition: BarItemDefinition, bar: TouchBarController) {
        self.bar = bar
        super.init(identifier: identifier)

        let (fill, glass, tint, radius) = ClusterBarItem.sharedBackground(for: definition)

        for child in definitions {
            let childIdentifier = NSTouchBarItem.Identifier(child.type.identifierBase + UUID().uuidString)
            guard let item = bar.createItem(forIdentifier: childIdentifier, definition: child),
                  !(item is SwipeItem), let view = item.view else { continue }
            ClusterBarItem.placeOnSharedBackground(item, definition: child)
            if let itemWidth = options.itemWidth {
                view.widthAnchor.constraint(greaterThanOrEqualToConstant: itemWidth).isActive = true
            }
            children.append((item, child))
        }

        let clusterView = ClusterView(views: children.compactMap { $0.item.view }, fill: fill, glass: glass, glassTint: tint, cornerRadius: radius,
                                      spacing: options.spacing,
                                      padding: options.padding ?? (fill == nil ? 0 : min(radius / 2, 8)))
        clusterView.dividers = options.dividers
        view = clusterView
        updateVisibility()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The background several items share (a cluster's, or a cards slot's): the
    /// key gray unless the item sets a background, turns the border off, or is glass.
    /// Glass has no fill; the shared view draws it, frosted like a key.
    static func sharedBackground(for definition: BarItemDefinition)
        -> (fill: NSColor?, glass: Bool, tint: NSColor?, radius: CGFloat) {
        sharedBackground(parameters: definition.additionalParameters)
    }

    /// The same from a set of parameters, e.g. a deck's with one card's own look over them.
    static func sharedBackground(parameters: [GeneralParameters.CodingKeys: GeneralParameter])
        -> (fill: NSColor?, glass: Bool, tint: NSColor?, radius: CGFloat) {
        var fill: NSColor? = CustomButtonTouchBarItem.standardKeyColor
        var glass = CustomButtonTouchBarItem.glass
        if case let .glass(own)? = parameters[.glass] { glass = own }
        if case let .background(color)? = parameters[.background] {
            fill = color
            glass = false
        } else if case .bordered(false)? = parameters[.bordered] {
            fill = nil
            glass = false
        }
        if glass { fill = nil }
        var tint = CustomButtonTouchBarItem.glassTint
        if case let .glassTint(own)? = parameters[.glassTint] { tint = own }
        var radius = standardCornerRadius
        if case let .style(style)? = parameters[.style], let custom = style.cornerRadius {
            radius = custom
        }
        return (fill, glass, tint, radius)
    }

    /// Items sit on a shared background rather than on keys of their own, unless
    /// they were given a background or border explicitly.
    static func placeOnSharedBackground(_ item: NSTouchBarItem, definition: BarItemDefinition) {
        guard let button = item as? CustomButtonTouchBarItem, button.backgroundColor == nil,
              definition.additionalParameters[.bordered] == nil else { return }
        button.isBordered = false
        // Full white, as on a key: without a key of its own, the system
        // dims icons (and ignores a tint), so the icon is colored itself.
        if button.style.symbol != nil, button.style.iconColor == nil {
            button.style.iconColor = .white
        }
    }

    /// Shows only the items whose "when" condition holds; the cluster hides when
    /// none do, or when it has none yet (Settings shows it as a place to drop items).
    func updateVisibility() {
        for child in children {
            let hidden = !bar.isVisible(child.definition)
            if child.item.view?.isHidden != hidden { child.item.view?.isHidden = hidden }
        }
        bar.updateActiveStates(children.map { $0.item })
        let empty = children.allSatisfy { $0.item.view?.isHidden ?? true }
        if view.isHidden != empty { view.isHidden = empty }
        view.needsDisplay = true
    }

    func tearDown() {
        tearDownItems(children.map { $0.item })
        children = []
    }
}

/// The shared background, the items in a row, and the dividers between them.
final class ClusterView: NSView {
    private let stack: NSStackView

    var dividers = false {
        didSet { needsDisplay = true }
    }

    /// Settable so a card can take the group off its own background.
    var glass: Bool { didSet { needsDisplay = true } }
    private let glassTint: NSColor?
    private let cornerRadius: CGFloat

    init(views: [NSView], fill: NSColor?, glass: Bool = false, glassTint: NSColor? = nil, cornerRadius: CGFloat,
         spacing: CGFloat, padding: CGFloat) {
        stack = NSStackView(views: views)
        self.glass = glass
        self.glassTint = glassTint
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = fill?.cgColor
        layer?.cornerRadius = cornerRadius

        stack.orientation = .horizontal
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: ItemStyle.barHeight),
        ])
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        if dividers || glass { needsDisplay = true }
    }

    override func draw(_: NSRect) {
        if glass {
            GlassPainter.draw(in: self, rect: bounds, radius: cornerRadius, pressed: false, style: CustomButtonTouchBarItem.glassStyle,
                              tint: glassTint)
        }
        guard dividers else { return }
        let visible = stack.arrangedSubviews.filter { !$0.isHidden }
        NSColor.white.withAlphaComponent(0.25).setFill()
        for (left, right) in zip(visible, visible.dropFirst()) {
            let x = (convert(left.frame, from: stack).maxX + convert(right.frame, from: stack).minX) / 2
            NSRect(x: x.rounded() - 0.5, y: 8, width: 1, height: bounds.height - 16).fill()
        }
    }
}
