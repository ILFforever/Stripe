//
//  SettingsWindow.swift
//  Stripe
//
//  The editor window's controller.
//

import Combine
import SwiftUI

/// Owns the editor window. Closing it just hides it; the app keeps running. Stripe is
/// an agent app with no Dock icon, so while this window is open it becomes a regular
/// app (a Dock icon to find and come back to it, and a menu bar), and is an agent
/// again once it's closed.
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private var pressMonitor: Any?
    let document = PresetDocument(path: standardConfigPath)
    let session = EditorSession()
    private lazy var snapshots = ItemSnapshotModel(document: document, session: session)
    private var selectionWatch: AnyCancellable?

    /// The item on a deck's front card under the last press on the canvas, with its
    /// view on the bar: what a drag starting there picks up, rather than the whole deck.
    func deckItem(underPressIn deck: EditorItem) -> (item: EditorItem, view: NSView)? {
        let bar = TouchBarController.shared
        guard deck.type == "cards", let press = session.pressPoint, let chip = session.chipFrames[deck.id], chip.contains(press),
              bar.currentPresetPath == document.path, bar.orderedIdentifiers.count == document.items.count,
              let position = document.items.firstIndex(where: { $0 === deck }),
              let cards = bar.items[bar.orderedIdentifiers[position]] as? CardsBarItem,
              let hit = cards.item(atFraction: (press.x - chip.minX) / max(chip.width, 1)),
              let card = deck.children?[safe: hit.card], let item = card.children?[safe: hit.item] else { return nil }
        return (item, hit.view)
    }

    /// Ends the library's drag preview, for drops landing outside the bar canvas (a card in the inspector).
    func endLibraryPreview() { snapshots.endPreview() }

    /// Selecting a card, or an item on one, turns its deck on the bar to that card,
    /// so the canvas (a picture of the bar) shows the card being edited.
    private func showCard(holding id: UUID?) {
        guard let item = document.find(id) else { return }
        let chain = document.ancestors(of: item) + [item]
        guard let cardLevel = chain.firstIndex(where: { $0.type == "card" }), cardLevel == 1 else { return }
        let deck = chain[0], card = chain[1]
        let bar = TouchBarController.shared
        guard bar.currentPresetPath == document.path, bar.orderedIdentifiers.count == document.items.count,
              let position = document.items.firstIndex(where: { $0 === deck }),
              let cards = bar.items[bar.orderedIdentifiers[position]] as? CardsBarItem,
              let index = deck.children?.firstIndex(where: { $0 === card }) else { return }
        cards.show(card: index)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.snapshots.refresh() }
    }

    func show() {
        if window == nil {
            // Show the new items as soon as the bar has redrawn after a save.
            document.onSaved = { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self?.snapshots.refresh() }
            }
            selectionWatch = session.$selection.removeDuplicates().sink { [weak self] id in self?.showCard(holding: id) }
            let view = SettingsView(document: document, session: session, snapshots: snapshots)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "\(Brand.name) Settings"
            // A unified title bar that the SwiftUI header draws into.
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            // No NSToolbar: it would sit over the header and swallow its clicks.
            window.contentView = NSHostingView(rootView: view)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("StripeSettings")
            window.delegate = self
            if !window.setFrameUsingName("StripeSettings") { window.center() }
            self.window = window
            // Select an item on the bar as soon as it's pressed. A SwiftUI gesture
            // would do this too, but it keeps the item from being dragged.
            pressMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self = self, event.window === self.window, let point = self.pointerInContent() else { return event }
                // Only items in the preset as it is now: reloading it (reopening this
                // window, undo) gives every item a new id, and the old ids' frames
                // would otherwise still claim the same spots.
                self.session.chipFrames = self.session.chipFrames.filter { self.document.find($0.key) != nil }
                self.session.zoneFrames = self.session.zoneFrames.filter { self.document.find($0.key) != nil }
                self.session.pressPoint = point
                if let hit = self.session.chipFrames.first(where: { $0.value.contains(point) })?.key {
                    self.session.set(\.selection, hit)
                } else if self.session.barFrame.contains(point) {
                    // The bar's empty space: the bar itself.
                    self.session.set(\.barPanel, .background)
                }
                return event
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self, event.window === self.window else { return event }
                return self.handleKey(event) ? nil : event
            }
        } else {
            document.load() // pick up edits made elsewhere while the window was closed
        }
        snapshots.start()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.performClose(nil)
    }

    private var keyMonitor: Any?

    /// Keys for the selected item, as in other Mac editors: ← and → select the
    /// item beside it, Delete removes it, ⌘D duplicates it and Esc deselects.
    /// Left to text fields while one is being edited, and to the outline's
    /// own arrow keys. Returns whether the key was used.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window = window, !(window.firstResponder is NSTextView) else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let item = document.find(session.selection)
        switch (Int(event.keyCode), modifiers) {
        case (51, []), (117, []): // Delete, Forward Delete
            guard let item = item else { return false }
            session.selection = nil
            withAnimation { document.remove(item) }
            return true
        case (2, [.command]): // ⌘D
            guard let item = item else { return false }
            document.duplicate(item)
            return true
        case (53, []): // Esc
            guard session.selection != nil || session.barPanel != nil else { return false }
            session.selection = nil
            session.barPanel = nil
            return true
        case (123, []), (124, []): // ←, →
            guard let item = item, !(window.firstResponder is NSTableView) else { return false }
            let siblings = document.parent(of: item)?.children
                ?? ["left", "center", "right"].flatMap { document.items(aligned: $0) }
            guard let index = siblings.firstIndex(where: { $0 === item }) else { return false }
            let next = index + (event.keyCode == 123 ? -1 : 1)
            if siblings.indices.contains(next) { session.selection = siblings[next].id }
            return true
        default:
            return false
        }
    }

    /// The pointer in SwiftUI's global coordinates for this window (content view,
    /// top-left origin), the space `EditorSession.chipFrames` is recorded in.
    func pointerInContent() -> CGPoint? {
        guard let window = window, let content = window.contentView else { return nil }
        let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        return CGPoint(x: point.x, y: content.bounds.height - point.y)
    }

    private lazy var undoManager = DocumentUndoManager(document: document)

    /// ⌘Z and ⇧⌘Z (Edit › Undo and Redo) reach the document through the window.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        undoManager.window = window
        return undoManager
    }

    func windowWillClose(_: Notification) {
        document.flushSave()
        snapshots.stop()
        NSApp.setActivationPolicy(.accessory)
    }
}

/// The Settings window's undo manager. While a text field is being edited, ⌘Z
/// undoes its typing as usual; anywhere else, or once the field has nothing left
/// to undo, it undoes the document's last change, like the header's buttons.
final class DocumentUndoManager: UndoManager {
    private weak var document: PresetDocument?
    weak var window: NSWindow?

    init(document: PresetDocument) {
        self.document = document
        super.init()
        // Single-line fields keep their typing in their own undo manager, but a
        // multi-line text view registers it here. Those steps outlive the edit,
        // so they're dropped when it ends, or ⌘Z elsewhere would replay them.
        NotificationCenter.default.addObserver(self, selector: #selector(textEnded),
                                               name: NSText.didEndEditingNotification, object: nil)
    }

    @objc private func textEnded(_: Notification) {
        removeAllActions()
    }

    private var editingText: Bool { window?.firstResponder is NSTextView }

    override var canUndo: Bool { (editingText && super.canUndo) || document?.canUndo == true }
    override var canRedo: Bool { (editingText && super.canRedo) || document?.canRedo == true }

    override func undo() {
        if editingText && super.canUndo { super.undo() } else { document?.undo() }
    }

    override func redo() {
        if editingText && super.canRedo { super.redo() } else { document?.redo() }
    }
}
