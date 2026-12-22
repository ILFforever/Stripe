//
//  TouchBar.swift
//  MTMR
//
//  Created by Anton Palgunov on 18/03/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Cocoa

struct ExactItem {
    let identifier: NSTouchBarItem.Identifier
    let presetItem: BarItemDefinition
}

private let userAppSupport = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first!
/// With STRIPE_DEBUG=1, STRIPE_SUPPORT_DIR keeps a test run's preset and history in a
/// folder of its own, apart from the user's.
let appSupportDirectory: String = {
    let environment = ProcessInfo.processInfo.environment
    if environment["STRIPE_DEBUG"] == "1", let directory = environment["STRIPE_SUPPORT_DIR"], !directory.isEmpty {
        return directory
    }
    return userAppSupport.appending("/\(Brand.name)")
}()
let standardConfigPath = appSupportDirectory.appending("/items.json")
private let legacyConfigPath = userAppSupport.appending("/\(Brand.legacyName)/items.json")

extension NSTouchBarItem.Identifier {
    static let controlStripItem = NSTouchBarItem.Identifier("com.toxblh.mtmr.controlStrip")
}

class TouchBarController: NSObject, NSTouchBarDelegate {
    static let shared = TouchBarController()

    var touchBar: NSTouchBar!

    /// The preset chosen by the user (items.json, or one opened from the menu).
    fileprivate var lastPresetPath = ""
    /// The preset on screen: `lastPresetPath`, or a per-app preset from apps/<bundle-id>.json.
    private(set) var currentPresetPath = ""
    var jsonItems: [BarItemDefinition] = []
    var itemDefinitions: [NSTouchBarItem.Identifier: BarItemDefinition] = [:]
    var items: [NSTouchBarItem.Identifier: NSTouchBarItem] = [:]
    private lazy var itemFactory = BarItemFactory(bar: self)
    var leftIdentifiers: [NSTouchBarItem.Identifier] = []
    var centerIdentifiers: [NSTouchBarItem.Identifier] = []
    var rightIdentifiers: [NSTouchBarItem.Identifier] = []
    /// Every item's identifier in preset order, so the editor can match its items to the bar's.
    private(set) var orderedIdentifiers: [NSTouchBarItem.Identifier] = []
    /// Each item's JSON (keys sorted), to spot items that didn't change on a reload.
    private var itemKeys: [NSTouchBarItem.Identifier: String] = [:]
    var basicViewIdentifier = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollView.".appending(UUID().uuidString))
    var basicView: BasicView?
    var swipeItems: [SwipeItem] = []

    var blacklistAppIdentifiers: [String] = []
    var frontmostApplicationIdentifier: String? {
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    private override init() {
        super.init()
        SupportedTypesHolder.sharedInstance.register(
            typename: "exitTouchbar",
            item: .staticButton(title: "exit"),
            actions: [
                Action(trigger: .singleTap, value: .custom(closure: { [weak self] in self?.dismissTouchBar() }))
            ],
            legacyAction: .none,
            legacyLongAction: .none
        )

        SupportedTypesHolder.sharedInstance.register(typename: "close") { _ in
            (
                item: .staticButton(title: ""),
                actions: [
                    Action(trigger: .singleTap, value: .custom(closure: { [weak self] in
                        guard let `self` = self else { return }
                        // Closing a folder: back to the main bar, which stops the folder's items.
                        // Anywhere else, "close" reloads the preset, as it always has.
                        if GroupBarItem.shown != nil {
                            self.restoreMainBar()
                        } else {
                            self.reloadPreset(path: self.lastPresetPath)
                        }
                    }))
                ],
                legacyAction: .none,
                legacyLongAction: .none,
                parameters: [.width: .width(30), .image: .image(source: (NSImage(named: NSImage.stopProgressFreestandingTemplateName))!)])
        }

        blacklistAppIdentifiers = AppSettings.blacklistedAppIds

        ConditionMonitor.shared.onChange = { [weak self] in
            // Don't rebuild the main bar underneath an open group or popover.
            guard let self = self, self.touchBar?.delegate === self else { return }
            self.updateActiveApp()
        }
        ConditionMonitor.shared.start()

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeApplicationChanged), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeApplicationChanged), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeApplicationChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        reloadStandardConfig()
    }

    /// Loads a preset into the bar that's already showing. Items whose JSON didn't
    /// change keep running as they are; only new or changed ones are built (see
    /// createItems), so an edit doesn't blank the bar or restart every widget.
    func createAndUpdatePreset(newJsonItems: [BarItemDefinition], keys: [String]? = nil) {
        DebugHooks.trace("createAndUpdatePreset")
        if touchBar == nil {
            touchBar = NSTouchBar()
        }
        // An open group or popover may belong to an item that's about to change.
        if subBarOwner != nil {
            for case let popover as PopoverBarItem in items.values {
                popover.collapse()
            }
            if subBarOwner != nil { restoreMainBar() }
        }

        var reusable: [String: [NSTouchBarItem.Identifier]] = [:]
        for identifier in orderedIdentifiers {
            if let key = itemKeys[identifier] { reusable[key, default: []].append(identifier) }
        }

        jsonItems = newJsonItems
        itemDefinitions = [:]
        leftIdentifiers = []
        centerIdentifiers = []
        rightIdentifiers = []
        orderedIdentifiers = []
        itemKeys = [:]
        visibleIdentifiers = nil
        ConditionMonitor.shared.reset()

        loadItemDefinitions(jsonItems: jsonItems, keys: keys?.count == jsonItems.count ? keys : nil, reusing: reusable)

        updateActiveApp()
    }

    /// Each item of a preset file as JSON with sorted keys, for comparing reloads.
    static func itemKeys(of data: Data?) -> [String]? {
        guard let json = data?.presetDocument()?.items,
              let array = (try? JSONSerialization.jsonObject(with: json)) as? [Any] else { return nil }
        return array.map { item in
            (try? JSONSerialization.data(withJSONObject: item, options: [.sortedKeys, .fragmentsAllowed]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? UUID().uuidString
        }
    }
    
    /// The items currently built and shown; nil forces a rebuild.
    private var visibleIdentifiers: Set<NSTouchBarItem.Identifier>?

    func prepareTouchBar() {
        // Rebuild only when the set of visible items changes (e.g. an app switch
        // that toggles a "when" condition), and stop the items being replaced.
        let visible = Set(itemDefinitions.filter { isVisible($0.value) }.keys)
        // Items inside a cluster show and hide in place, without a rebuild.
        for case let cluster as ClusterBarItem in items.values {
            cluster.updateVisibility()
        }
        for case let cards as CardsBarItem in items.values {
            cards.updateVisibility()
        }
        updateActiveStates(items.values)
        if visible == visibleIdentifiers {
            return
        }
        visibleIdentifiers = visible
        let created = createItems(visible)
        updateActiveStates(created)

        let centerItems = centerIdentifiers.compactMap({ (identifier) -> NSTouchBarItem? in
            items[identifier]
        })

        let centerScrollArea = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollArea.".appending(UUID().uuidString))
        let scrollArea = ScrollViewItem(identifier: centerScrollArea, items: centerItems)
        
        let leftItems = leftIdentifiers.compactMap({ (identifier) -> NSTouchBarItem? in
            items[identifier]
        })
        let rightItems = rightIdentifiers.compactMap({ (identifier) -> NSTouchBarItem? in
            items[identifier]
        })

        let barItems = leftItems + [scrollArea] + rightItems
        if let basicView = basicView {
            // Swap the views inside the bar that's showing; re-presenting a new bar
            // would blank it for a moment.
            basicView.setItems(barItems, swipeItems: swipeItems)
        } else {
            basicViewIdentifier = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollView.".appending(UUID().uuidString))
            basicView = BasicView(identifier: basicViewIdentifier, items: barItems, swipeItems: swipeItems)
            applyBarSettings()
            basicView?.legacyGesturesEnabled = AppSettings.multitouchGestures
            touchBar.delegate = self
            touchBar.defaultItemIdentifiers = [basicViewIdentifier]
        }
        fadeIn(created)
    }

    /// New items appear with a short fade rather than popping in. Items still
    /// waiting for their first title fade in themselves when it arrives.
    private func fadeIn(_ newItems: [NSTouchBarItem]) {
        for item in newItems {
            if (item as? CustomButtonTouchBarItem)?.isAwaitingFirstTitle == true { continue }
            guard let view = item.view else { continue }
            view.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                view.animator().alphaValue = 1
            }
        }
    }

    @objc func activeApplicationChanged(_: Notification) {
        updateActiveApp()
    }

    /// apps/<bundle-id>.json in the config folder, if the frontmost app has one.
    private var perAppPresetPath: String? {
        guard let bundleId = frontmostApplicationIdentifier else { return nil }
        let path = appSupportDirectory.appending("/apps/\(bundleId).json")
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    func updateActiveApp() {
        DebugHooks.trace("updateActiveApp")
        let desiredPreset = perAppPresetPath ?? lastPresetPath
        if !desiredPreset.isEmpty, desiredPreset != currentPresetPath {
            loadPreset(path: desiredPreset) // calls back into updateActiveApp
            return
        }
        if ScreenshotWatcher.shared.isOpen {
            dismissTouchBar() // let macOS's own screenshot controls show
        } else if frontmostApplicationIdentifier != nil && blacklistAppIdentifiers.firstIndex(of: frontmostApplicationIdentifier!) != nil {
            dismissTouchBar()
        } else {
            prepareTouchBar()
            if touchBarContainsAnyItems() {
                presentTouchBar()
            } else {
                dismissTouchBar()
            }
        }
    }
    
    func touchBarContainsAnyItems() -> Bool {
        return items.count != 0 || swipeItems.count != 0
    }

    func reloadStandardConfig() {
        let presetPath = standardConfigPath
        let fm = FileManager.default
        if !fm.fileExists(atPath: presetPath) {
            try? fm.createDirectory(atPath: appSupportDirectory, withIntermediateDirectories: true, attributes: nil)
            // Import an existing MTMR config before falling back to the bundled default.
            if fm.fileExists(atPath: legacyConfigPath) {
                try? fm.copyItem(atPath: legacyConfigPath, toPath: presetPath)
            } else if let defaultPreset = Bundle.main.path(forResource: "defaultPreset", ofType: "json") {
                try? fm.copyItem(atPath: defaultPreset, toPath: presetPath)
            }
        }

        reloadPreset(path: presetPath)
    }

    func reloadPreset(path: String) {
        lastPresetPath = path
        loadPreset(path: perAppPresetPath ?? path)
    }

    /// Set when the editor saves, so the file watcher doesn't reload a second time.
    private(set) var ignoreFileWatcherUntil = Date.distantPast

    /// Reloads the bar after the editor saved a preset (items.json or a per-app one).
    func reloadAfterEdit() {
        ignoreFileWatcherUntil = Date().addingTimeInterval(1)
        currentPresetPath = "" // force a reload even if the same preset is showing
        reloadPreset(path: lastPresetPath)
    }

    private func loadPreset(path: String) {
        currentPresetPath = path
        let data = path.fileData
        ScreenshotWatcher.shared.wantedByPreset = false // set again by any Screenshot key that wants it
        let items = data?.barItemDefinitions() ?? [BarItemDefinition(type: .staticButton(title: "bad preset"), actions: [], action: .none, legacyLongAction: .none, additionalParameters: [:])]
        ScreenshotWatcher.shared.enabled = ScreenshotWatcher.shared.wantedByPreset
        let settings = data?.presetDocument()?.bar ?? BarSettings()
        // Glass is part of how each key is built, so switching it rebuilds them all.
        let rebuild = settings.glassKeys != CustomButtonTouchBarItem.glass || settings.glassStyle != CustomButtonTouchBarItem.glassStyle
        CustomButtonTouchBarItem.glass = settings.glassKeys
        CustomButtonTouchBarItem.glassStyle = settings.glassStyle
        let tintChanged = settings.glassTint != CustomButtonTouchBarItem.glassTint
        CustomButtonTouchBarItem.glassTint = settings.glassTint
        barSettings = settings
        createAndUpdatePreset(newJsonItems: items, keys: rebuild || tintChanged ? nil : TouchBarController.itemKeys(of: data))
        applyBarSettings()
    }

    /// The bar settings of the preset on the bar (its background, glass keys).
    private(set) var barSettings = BarSettings()

    func applyBarSettings() {
        guard let view = basicView?.background else { return }
        view.pausesVideoOnBattery = barSettings.pauseVideoOnBattery
        view.background = barSettings.background
    }

    /// `reusing` maps an item's JSON to identifiers of identical items already on
    /// the bar; a match takes over that identifier, and with it the live item.
    func loadItemDefinitions(jsonItems: [BarItemDefinition], keys: [String]? = nil,
                             reusing reusable: [String: [NSTouchBarItem.Identifier]] = [:]) {
        var reusable = reusable
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "HH-mm-ss"
        let time = dateFormatter.string(from: Date())
        for (index, item) in jsonItems.enumerated() {
            let key = keys?[index]
            let identifier: NSTouchBarItem.Identifier
            if let key = key, let reused = reusable[key]?.first {
                reusable[key]?.removeFirst()
                identifier = reused
            } else {
                identifier = NSTouchBarItem.Identifier(item.type.identifierBase.appending(time + "--" + UUID().uuidString))
            }
            if let key = key { itemKeys[identifier] = key }
            itemDefinitions[identifier] = item
            orderedIdentifiers.append(identifier)
            if item.align == .left {
                leftIdentifiers.append(identifier)
            }
            if item.align == .right {
                rightIdentifiers.append(identifier)
            }
            if item.align == .center {
                centerIdentifiers.append(identifier)
            }
        }
    }

    /// Builds the visible items, keeping any already built for the same identifier,
    /// and stops the ones no longer shown. Returns the newly built items.
    @discardableResult
    func createItems(_ visible: Set<NSTouchBarItem.Identifier>) -> [NSTouchBarItem] {
        tearDownItems(swipeItems)
        swipeItems = []
        var next: [NSTouchBarItem.Identifier: NSTouchBarItem] = [:]
        var created: [NSTouchBarItem] = []

        for (identifier, definition) in itemDefinitions where visible.contains(identifier) {
            if let existing = items[identifier] {
                next[identifier] = existing
                continue
            }
            guard let item = createItem(forIdentifier: identifier, definition: definition) else { continue }
            if let swipe = item as? SwipeItem {
                swipeItems.append(swipe)
            } else {
                next[identifier] = item
                created.append(item)
            }
        }

        tearDownItems(items.filter { next[$0.key] == nil }.map { $0.value })
        items = next
        return created
    }

    /// Turns items with an "activeWhen" rule on or off.
    func updateActiveStates<S: Sequence>(_ items: S) where S.Element == NSTouchBarItem {
        for case let button as CustomButtonTouchBarItem in items {
            if let rule = button.style.activeWhen {
                button.isActive = rule.isSatisfied(frontmost: NSWorkspace.shared.frontmostApplication)
            }
        }
    }

    /// Whether an item's "when" condition (if any) currently holds. Folders and
    /// popovers with nothing in them are left off, like empty groups.
    func isVisible(_ definition: BarItemDefinition) -> Bool {
        switch definition.type {
        case let .group(items), let .popover(items, _, _, _):
            if items.isEmpty { return false }
        case let .cards(cards, _):
            if cards.allSatisfy({ $0.items.isEmpty }) { return false }
        default: break
        }
        guard case let .when(condition)? = definition.additionalParameters[.when] else { return true }
        return condition.isSatisfied(frontmost: NSWorkspace.shared.frontmostApplication)
    }

    @objc func setupControlStripPresence() {
        DFRSystemModalShowsCloseBoxWhenFrontMost(false)
        let item = NSCustomTouchBarItem(identifier: .controlStripItem)
        item.view = NSButton(image: #imageLiteral(resourceName: "StatusImage"), target: self, action: #selector(presentTouchBar))
        NSTouchBarItem.addSystemTrayItem(item)
        updateControlStripPresence()
    }

    func updateControlStripPresence() {
        let showMtmrButtonOnControlStrip = touchBarContainsAnyItems()
        DFRElementSetControlStripPresenceForIdentifier(.controlStripItem, showMtmrButtonOnControlStrip)
    }

    /// Shows `identifiers` (vended by `delegate`) in place of the main bar. Only one
    /// system-modal bar can be shown, so sub-bars take over the main one.
    /// What's showing in place of the main bar (a folder, popover or page), if anything.
    private(set) weak var subBarOwner: NSTouchBarDelegate?
    private let subBarIdentifier = NSTouchBarItem.Identifier("com.ilfforever.stripe.subBar")
    private var subBarItem: NSCustomTouchBarItem?

    /// Shows a folder, popover or page in place of the main bar: its items in a
    /// row, over the bar's background, like the main bar. With `tray` (Stripe's
    /// folders), the row sits on a tray, like a panel, with a back chevron at
    /// the `backSide` end if one is given.
    func showSubBar(identifiers: [NSTouchBarItem.Identifier], delegate: NSTouchBarDelegate, tray: Bool = false,
                    backSide: Align? = nil) {
        DebugHooks.trace("showSubBar \(type(of: delegate))")
        subBarOwner = delegate
        let views = identifiers.compactMap { delegate.touchBar?(touchBar, makeItemForIdentifier: $0)?.view }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.spacing = 8
        var content: NSView = row
        if tray {
            // The row takes the spare room, so its middle (which scrolls) gets it.
            row.setHuggingPriority(.init(1), for: .horizontal)
            var views: [NSView] = [row]
            if let side = backSide {
                let back = PanelBackButton(pointing: side) { [weak self] in self?.restoreMainBar() }
                views = side == .left ? [back, PanelDivider()] + views : views + [PanelDivider(), back]
            }
            let stack = NSStackView(views: views)
            stack.orientation = .horizontal
            stack.distribution = .fill
            stack.spacing = 6
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
            stack.setHuggingPriority(.init(1), for: .horizontal)
            content = PanelSlab(content: stack)
        }
        let background = BarBackgroundView(content: content)
        background.pausesVideoOnBattery = barSettings.pauseVideoOnBattery
        background.background = barSettings.background
        // The sub-bar plays its own copy of a video background; stop the main bar's meanwhile.
        basicView?.background?.isCovered = true
        let item = NSCustomTouchBarItem(identifier: subBarIdentifier)
        item.view = background
        subBarItem = item
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = []
        touchBar.defaultItemIdentifiers = [subBarIdentifier]
        presentTouchBar()
    }

    /// Returns from a sub-bar to the main bar.
    func restoreMainBar() {
        DebugHooks.trace("restoreMainBar")
        if let folder = GroupBarItem.shown {
            GroupBarItem.shown = nil
            folder.tearDown()
        }
        subBarOwner = nil
        subBarItem = nil
        basicView?.background?.isCovered = false
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = []
        touchBar.defaultItemIdentifiers = [basicViewIdentifier]
        presentTouchBar()
    }

    @objc func presentTouchBar() {
        if AppSettings.showControlStripState {
            presentSystemModal(touchBar, systemTrayItemIdentifier: .controlStripItem)
        } else {
            presentSystemModal(touchBar, placement: 1, systemTrayItemIdentifier: .controlStripItem)
        }
        updateControlStripPresence()
    }

    @objc private func dismissTouchBar() {
        DebugHooks.trace("dismissTouchBar")
        if touchBarContainsAnyItems() {
            minimizeSystemModal(touchBar)
        }
        updateControlStripPresence()
    }

    @objc func resetControlStrip() {
        dismissTouchBar()
        updateActiveApp()
    }

    func touchBar(_: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        if identifier == basicViewIdentifier {
            return basicView
        }
        if identifier == subBarIdentifier {
            return subBarItem
        }

        return nil
    }

    /// Builds one item (BarItemFactory); folders, popovers and Settings' previews use it too.
    func createItem(forIdentifier identifier: NSTouchBarItem.Identifier, definition: BarItemDefinition) -> NSTouchBarItem? {
        return itemFactory.createItem(forIdentifier: identifier, definition: definition)
    }
}

protocol CanSetWidth {
    func setWidth(value: CGFloat)
}

extension NSCustomTouchBarItem: CanSetWidth {
    func setWidth(value: CGFloat) {
        view.widthAnchor.constraint(equalToConstant: value).isActive = true
    }
}

extension NSPopoverTouchBarItem: CanSetWidth {
    func setWidth(value: CGFloat) {
        view?.widthAnchor.constraint(equalToConstant: value).isActive = true
    }
}

extension BarItemDefinition {
    var align: Align {
        if case let .align(result)? = additionalParameters[.align] {
            return result
        }
        return .center
    }
}
