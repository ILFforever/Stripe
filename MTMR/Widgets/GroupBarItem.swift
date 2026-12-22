//
//  GroupBarItem.swift
//  MTMR
//
//  Created by Daniel Apatin on 11.05.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
//  Stripe: a folder ("type": "group"). A button like any other (so it takes the
//  key look, pressed and on-state colors, and haptics); tapping it shows its
//  items in place of the main bar, until a "close" item or anything else brings
//  the main bar back. Its items are built when it opens and stopped when it
//  closes, so their scripts don't run while it's closed.
//
//    { "type": "group", "title": "Media", "items": [{ "type": "previous" }, { "type": "next" }] }
//

import Cocoa

class GroupBarItem: CustomButtonTouchBarItem, NSTouchBarDelegate, TearDownable {
    /// The folder whose items are on the bar, if any. Its items are stopped when
    /// the main bar comes back (TouchBarController.restoreMainBar), so their
    /// scripts and timers don't keep running while the folder is closed.
    static weak var shown: GroupBarItem?

    private let jsonItems: [BarItemDefinition]

    private var itemDefinitions: [NSTouchBarItem.Identifier: BarItemDefinition] = [:]
    var items: [NSTouchBarItem.Identifier: NSTouchBarItem] = [:]
    private var leftIdentifiers: [NSTouchBarItem.Identifier] = []
    private var centerIdentifiers: [NSTouchBarItem.Identifier] = []
    private var centerItems: [NSTouchBarItem] = []
    private var rightIdentifiers: [NSTouchBarItem.Identifier] = []
    private var scrollArea: NSCustomTouchBarItem?
    private var centerScrollArea = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollArea.".appending(UUID().uuidString))

    init(identifier: NSTouchBarItem.Identifier, items: [BarItemDefinition]) {
        jsonItems = items
        super.init(identifier: identifier, title: "")
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.open() })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        tearDownItems(items.values)
        items = [:]
        centerItems = []
        scrollArea = nil
    }

    /// Shows the folder's items in place of the main bar.
    func open() {
        GroupBarItem.shown = self
        buildItems()
        centerItems = centerIdentifiers.compactMap { items[$0] }
        centerScrollArea = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollArea.".appending(UUID().uuidString))
        scrollArea = ScrollViewItem(identifier: centerScrollArea, items: centerItems)

        // Stripe: the items on a tray, with a back chevron unless the folder has its own close key.
        let hasClose = jsonItems.contains { $0.typeName == "close" }
        TouchBarController.shared.showSubBar(identifiers: leftIdentifiers + [centerScrollArea] + rightIdentifiers, delegate: self,
                                             tray: theme.stripeWidgets, backSide: hasClose ? nil : .right)
    }

    /// The folder's bar as it would show, for Settings to picture without opening
    /// it: its items built as open() does, laid out like the main bar. The caller
    /// tears this item down afterwards, which stops them.
    func makePreviewView() -> NSView {
        buildItems()
        let center = ScrollViewItem(identifier: centerScrollArea, items: centerIdentifiers.compactMap { items[$0] })
        let views = leftIdentifiers.compactMap { items[$0]?.view } + [center.view]
            + rightIdentifiers.compactMap { items[$0]?.view }
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 8
        return stack
    }

    func touchBar(_: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        if identifier == centerScrollArea {
            return scrollArea
        }

        guard let item = self.items[identifier],
            let definition = self.itemDefinitions[identifier],
            definition.align != .center else {
            return nil
        }
        return item
    }

    /// Makes the folder's items afresh, those whose "when" holds, sorted by the side they sit on.
    private func buildItems() {
        tearDown()
        itemDefinitions = [:]
        leftIdentifiers = []
        centerIdentifiers = []
        rightIdentifiers = []
        for item in jsonItems {
            let identifier = NSTouchBarItem.Identifier(item.type.identifierBase + UUID().uuidString)
            itemDefinitions[identifier] = item
            switch item.align {
            case .left: leftIdentifiers.append(identifier)
            case .center: centerIdentifiers.append(identifier)
            case .right: rightIdentifiers.append(identifier)
            }
        }
        let bar = TouchBarController.shared
        for (identifier, definition) in itemDefinitions where bar.isVisible(definition) {
            items[identifier] = bar.createItem(forIdentifier: identifier, definition: definition)
        }
    }
}
