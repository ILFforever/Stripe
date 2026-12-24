//
//  EditorModel.swift
//  Stripe
//
//  The editor's document: a preset file as a tree of editable items. Every
//  change is saved (debounced) and the bar reloads, so edits show up live.
//

import AppKit
import Combine
import SwiftUI

/// One item in a preset. `fields` is the item's raw JSON object minus "items";
/// a group's or popover's children live in `children`.
final class EditorItem: ObservableObject, Identifiable {
    let id = UUID()
    @Published var fields: [String: JSONValue]
    @Published var children: [EditorItem]?
    weak var document: PresetDocument?

    init(fields: [String: JSONValue], document: PresetDocument?) {
        var fields = fields
        let childValues = EditorItem.takeChildren(from: &fields)
        self.fields = fields
        self.document = document
        children = childValues?.map { EditorItem(fields: $0, document: document) }
    }

    /// Takes a container's children out of its JSON: its "items", or for a cards
    /// slot each of its "cards" as a "card" whose children are that card's items.
    private static func takeChildren(from fields: inout [String: JSONValue]) -> [[String: JSONValue]]? {
        if fields["type"]?.string == "cards" {
            fields.removeValue(forKey: "items")
            let cards = fields.removeValue(forKey: "cards")?.array ?? []
            // A card is a list of items, or an object with its items and settings of its own.
            return cards.map { card in
                var fields = card.object ?? [:]
                fields["items"] = .array(card.array ?? fields["items"]?.array ?? [])
                fields["type"] = .string("card")
                return fields
            }
        }
        return fields.removeValue(forKey: "items")?.array?.compactMap { $0.object }
    }

    var type: String { fields["type"]?.string ?? "unknown" }
    var info: ItemTypeInfo { ItemCatalog.info(for: type) }
    var isContainer: Bool { children != nil }
    /// A group, folder or popover with nothing in it: hidden on the real bar, and
    /// a place to drop items in the editor.
    var isEmptyContainer: Bool {
        ["cluster", "group", "popover", "cards"].contains(type) && (children?.isEmpty ?? true)
    }

    /// Drawn Stripe's way (see StripeKeys) rather than MTMR's.
    var usesStripeLook: Bool { fields["theme"]?.string != "mtmr" }

    /// Drawn without a key unless it's given one, in the look it has (see StripeKeys).
    var borderlessByDefault: Bool {
        if usesStripeLook {
            if StripeKeys.keyedToggles.contains(type) { return false }
            if type == "cpu" || StripeKeys.bareReadouts.contains(type) { return true }
            // Now Playing: Two lines, Progress and the Mini player sit on a key; the others don't.
            if type == "music" { return !["lines", "progress", "player"].contains(fields["design"]?.string ?? "lines") }
        }
        return info.borderlessByDefault
    }

    /// The corner rounding it has with nothing set: Stripe's text buttons are pills.
    var defaultCornerRadius: Double {
        usesStripeLook && StripeKeys.pillTypes.contains(type) ? Double(StripeKeys.pillRadius) : 6
    }

    /// The rounding it's drawn with.
    var cornerRadius: Double {
        if fields["style"]?.string == "pill" { return Double(ItemStyle.barHeight / 2) }
        return fields["cornerRadius"]?.number ?? defaultCornerRadius
    }

    var align: String {
        get { fields["align"]?.string ?? (type == "escape" ? "left" : "center") }
        set { self[string: "align"] = (newValue == "center" && type != "escape") ? nil : newValue }
    }

    /// What the sidebar shows: the title if there is one; for scripts, what they
    /// run (e.g. "status.sh ram"); otherwise the type's name.
    var displayName: String {
        // A card in a deck is named by where it sits: Card 1 is the front card.
        if type == "card" {
            if let title = fields["title"]?.string, !title.trimmingCharacters(in: .whitespaces).isEmpty { return title }
            let position = document?.parent(of: self)?.children?.firstIndex { $0 === self }
            return position.map { "Card \($0 + 1)" } ?? "Card"
        }
        // A deck by its cards (each one's name, or else its first item), so decks can be told apart.
        if type == "cards", fields["title"]?.string?.isEmpty ?? true {
            let fronts = (children ?? []).compactMap { card -> String? in
                if let title = card.fields["title"]?.string, !title.isEmpty { return title }
                return card.children?.first?.displayName
            }
            guard !fronts.isEmpty else { return info.name }
            let summary = "Cards: " + fronts.joined(separator: ", ")
            return summary.count > 40 ? String(summary.prefix(39)) + "…" : summary
        }
        if let title = fields["title"]?.string, !title.trimmingCharacters(in: .whitespaces).isEmpty {
            return title
        }
        if let script = fields[path: "source.inline"]?.string ?? fields[path: "source.filePath"]?.string {
            let firstLine = script.split(separator: "\n").first.map(String.init) ?? script
            let words = firstLine.split(separator: " ").map { ($0 as NSString).lastPathComponent }
            let summary = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !summary.isEmpty { return summary.count > 32 ? String(summary.prefix(31)) + "…" : summary }
        }
        return info.name
    }

    var displaySymbol: String { fields["symbol"]?.string ?? info.symbol }

    /// A short label for the bar canvas: the title, a script's last word
    /// ("status.sh ram" → "ram"), or the type's name.
    var shortName: String {
        if let title = fields["title"]?.string, !title.trimmingCharacters(in: .whitespaces).isEmpty {
            return title
        }
        if fields[path: "source.inline"] != nil || fields[path: "source.filePath"] != nil,
           let last = displayName.split(separator: " ").last {
            return String(last)
        }
        return info.name
    }

    var json: JSONValue {
        var result = fields
        if let children = children {
            if type == "cards" {
                result["cards"] = .array(children.map { $0.cardJSON })
            } else {
                result["items"] = .array(children.map { $0.json })
            }
        }
        return .object(result)
    }

    /// A card as its deck saves it: just its items, or with its own settings an
    /// object holding them (and its items).
    var cardJSON: JSONValue {
        let items = JSONValue.array((children ?? []).map { $0.json })
        var own = fields
        own.removeValue(forKey: "type")
        guard !own.isEmpty else { return items }
        own["items"] = items
        return .object(own)
    }

    // Typed accessors for bindings. Setting nil/"" removes the key, so the
    // saved JSON only contains what the user actually set.

    subscript(string path: String) -> String? {
        get { fields[path: path]?.string }
        set {
            fields[path: path] = (newValue?.isEmpty ?? true) ? nil : .string(newValue!)
            changed()
        }
    }

    subscript(number path: String) -> Double? {
        get { fields[path: path]?.number }
        set {
            fields[path: path] = newValue.map { .number($0) }
            changed()
        }
    }

    subscript(bool path: String) -> Bool? {
        get { fields[path: path]?.bool }
        set {
            fields[path: path] = newValue.map { .bool($0) }
            changed()
        }
    }

    func setRaw(_ path: String, _ value: JSONValue?) {
        fields[path: path] = value
        changed()
    }

    func replaceAll(with json: [String: JSONValue]) {
        var json = json
        let childValues = EditorItem.takeChildren(from: &json)
        fields = json
        if childValues != nil || children != nil {
            children = childValues?.map { EditorItem(fields: $0, document: document) } ?? []
        }
        changed()
    }

    /// Fills an empty group or deck with a starter, in one step (one undo).
    func fill(with starter: ItemCatalog.Starter) {
        guard let document = document else { return }
        func items(_ types: [String]) -> [EditorItem] {
            types.map { ItemCatalog.newItem($0, align: "center", document: document) }
        }
        if type == "cards" {
            children = starter.cards.map { types in
                let card = EditorItem(fields: ["type": .string("card"), "items": .array([])], document: document)
                card.children = items(types)
                return card
            }
        } else {
            children = items(starter.cards.first ?? [])
            // Like the library's ready-made groups: the keys split by dividers.
            if fields["dividers"] == nil { fields["dividers"] = .bool(true) }
        }
        changed()
    }

    /// Runs on each change, before saving: a linked style's stand-in writes
    /// itself back to the document's styles (PresetDocument.styleEditor).
    var onChange: (() -> Void)?

    func changed() {
        objectWillChange.send()
        onChange?()
        document?.scheduleSave()
    }
}

final class PresetDocument: ObservableObject {
    @Published private(set) var path: String
    @Published var items: [EditorItem] = []
    /// The bar's own settings (background, glass keys): the preset's "bar".
    @Published private(set) var bar: [String: JSONValue] = [:]
    /// Named styles items use by reference ("useStyle"): the preset's "styles" (LinkedStyles).
    @Published private(set) var styles: [String: [String: JSONValue]] = [:]
    /// Stand-ins the Style tab edits a style through, by style and item type.
    private var styleEditors: [String: EditorItem] = [:]
    @Published var loadError: String?
    @Published var lastSaved: Date?

    /// Called after each save, once the bar has reloaded.
    var onSaved: (() -> Void)?

    private var saveWork: DispatchWorkItem?
    private var backedUpPaths = Set<String>()

    // Undo history: the preset's text after each save.
    private var savedText: String?
    private var undoStack: [String] = []
    private var redoStack: [String] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    init(path: String) {
        self.path = path
        load()
    }

    var displayName: String {
        if path == standardConfigPath { return "All apps" }
        let bundleId = (path as NSString).lastPathComponent.replacingOccurrences(of: ".json", with: "")
        return PresetDocument.appName(for: bundleId) ?? bundleId
    }

    static func appName(for bundleId: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    func open(path: String) {
        flushSave()
        self.path = path
        undoStack = []
        redoStack = []
        load()
    }

    func load() {
        loadError = nil
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            items = []
            bar = [:]
            return
        }
        do {
            read(try JSONValue.parse(text))
            savedText = serialized
        } catch {
            items = []
            loadError = "Couldn't read \((path as NSString).lastPathComponent): \(error.localizedDescription)"
        }
    }

    // MARK: Structure edits

    func items(aligned align: String) -> [EditorItem] {
        return items.filter { $0.align == align }
    }

    func add(_ item: EditorItem, to parent: EditorItem?) {
        if let parent = parent {
            parent.children = (parent.children ?? []) + [item]
            parent.changed()
        } else {
            items.append(item)
            scheduleSave()
        }
    }

    func remove(_ item: EditorItem) {
        if let index = items.firstIndex(where: { $0 === item }) {
            items.remove(at: index)
        } else {
            for container in allContainers() {
                if let index = container.children?.firstIndex(where: { $0 === item }) {
                    container.children?.remove(at: index)
                    container.objectWillChange.send()
                }
            }
        }
        scheduleSave()
    }

    func duplicate(_ item: EditorItem) {
        guard let json = item.json.object else { return }
        let copy = EditorItem(fields: json, document: self)
        if let index = items.firstIndex(where: { $0 === item }) {
            items.insert(copy, at: index + 1)
        } else if let container = allContainers().first(where: { $0.children?.contains { $0 === item } ?? false }),
                  let index = container.children?.firstIndex(where: { $0 === item }) {
            container.children?.insert(copy, at: index + 1)
            container.objectWillChange.send()
        }
        scheduleSave()
    }

    /// Reorders within one alignment section; offsets are relative to that section.
    func move(inSection align: String, from source: IndexSet, to destination: Int) {
        var section = items(aligned: align)
        section.move(fromOffsets: source, toOffset: destination)
        var iterator = section.makeIterator()
        items = items.map { $0.align == align ? iterator.next()! : $0 }
        scheduleSave()
    }

    /// Puts a top-level item at `index` within a position's section, moving it
    /// there if it's already on the bar. Used by drag and drop on the bar canvas.
    func place(_ item: EditorItem, align: String, at index: Int) {
        // Built on a copy and assigned once, so observers see one change, not three.
        var list = items
        list.removeAll { $0 === item }
        if item.align != align { item.align = align }
        let section = list.filter { $0.align == align }
        if index < section.count, let target = list.firstIndex(where: { $0 === section[index] }) {
            list.insert(item, at: target)
        } else if let last = section.last, let target = list.firstIndex(where: { $0 === last }) {
            list.insert(item, at: target + 1)
        } else {
            list.append(item)
        }
        items = list
        scheduleSave()
    }

    func move(in container: EditorItem, from source: IndexSet, to destination: Int) {
        container.children?.move(fromOffsets: source, toOffset: destination)
        container.changed()
    }

    func find(_ id: UUID?) -> EditorItem? {
        guard let id = id else { return nil }
        func search(_ list: [EditorItem]) -> EditorItem? {
            for item in list {
                if item.id == id { return item }
                if let found = search(item.children ?? []) { return found }
            }
            return nil
        }
        return search(items)
    }

    /// Where an item dropped on a container goes: the container itself, or for a
    /// deck its front card (the one the bar shows), made if the deck has none.
    func dropTarget(for container: EditorItem) -> EditorItem {
        guard container.type == "cards" else { return container }
        if let front = container.children?.first { return front }
        let card = EditorItem(fields: ["type": .string("card"), "items": .array([])], document: self)
        add(card, to: container)
        return card
    }

    /// The folder, group or popover an item is inside, if any.
    func parent(of item: EditorItem) -> EditorItem? {
        return allContainers().first { $0.children?.contains { $0 === item } ?? false }
    }

    /// The containers an item is inside, outermost first.
    func ancestors(of item: EditorItem) -> [EditorItem] {
        var chain: [EditorItem] = []
        var current = item
        while let parent = parent(of: current) {
            chain.insert(parent, at: 0)
            current = parent
        }
        return chain
    }

    private func allContainers() -> [EditorItem] {
        func collect(_ list: [EditorItem]) -> [EditorItem] {
            return list.filter { $0.isContainer } + list.flatMap { collect($0.children ?? []) }
        }
        return collect(items)
    }

    // MARK: Saving

    func scheduleSave(after delay: TimeInterval = 0.5) {
        objectWillChange.send()
        if holdsSaves {
            needsSave = true
            return
        }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Edits the bar hasn't loaded yet.
    var hasPendingSave: Bool { needsSave || (saveWork.map { !$0.isCancelled } ?? false) }

    /// While true (during a drag on the bar), edits wait until the drop instead of
    /// saving, so the real bar doesn't reload under the pointer on every hover.
    var holdsSaves = false {
        didSet {
            if !holdsSaves, needsSave {
                needsSave = false
                // Soon after the drop, once the editor has drawn the result.
                scheduleSave(after: 0.1)
            }
        }
    }
    private var needsSave = false

    func flushSave() {
        if let work = saveWork, !work.isCancelled {
            work.cancel()
            save()
        }
    }

    /// Always a Stripe document; a plain list (MTMR's format) is read, and
    /// becomes a document the next time it's saved.
    private var serialized: String {
        var root: [String: JSONValue] = ["stripe": .number(1), "items": .array(items.map { $0.json })]
        if !bar.isEmpty { root["bar"] = .object(bar) }
        if !styles.isEmpty { root["styles"] = .object(styles.mapValues { .object($0) }) }
        return JSONValue.object(root).pretty() + "\n"
    }

    private func read(_ root: JSONValue) {
        let list = root.array ?? root.object?["items"]?.array ?? []
        bar = root.object?["bar"]?.object ?? [:]
        styles = (root.object?["styles"]?.object ?? [:]).compactMapValues { $0.object }
        styleEditors = [:]
        items = list.compactMap { $0.object }.map { EditorItem(fields: $0, document: self) }
    }

    /// Sets one of the bar's settings, e.g. "background.gradient" or "glassKeys".
    func setBar(_ path: String, _ value: JSONValue?) {
        var updated = bar
        updated[path: path] = value
        guard updated != bar else { return }
        bar = updated
        scheduleSave()
    }

    // MARK: Linked styles

    var styleNames: [String] { styles.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    /// Every item (at any depth) that uses the style.
    func items(usingStyle name: String) -> [EditorItem] {
        func collect(_ list: [EditorItem]) -> [EditorItem] {
            list.filter { $0.fields[LinkedStyles.key]?.string == name } + list.flatMap { collect($0.children ?? []) }
        }
        return collect(items)
    }

    /// An item standing in for the style, for the Style tab to edit: set up as
    /// an item of `type`, so it offers what that type can have; each change
    /// writes the style back and saves.
    func styleEditor(_ name: String, type: String) -> EditorItem {
        let id = name + "\u{0}" + type
        if let editor = styleEditors[id] { return editor }
        var fields = styles[name] ?? [:]
        fields["type"] = .string(type)
        let editor = EditorItem(fields: fields, document: self)
        editor.onChange = { [weak self, weak editor] in
            guard let self = self, let editor = editor else { return }
            var style = editor.fields
            style.removeValue(forKey: "type")
            self.styles[name] = style
            // Other stand-ins for this style (other types) pick up the change.
            for (key, other) in self.styleEditors where key.hasPrefix(name + "\u{0}") && other !== editor {
                other.fields = style.merging(["type": other.fields["type"] ?? .string(type)]) { $1 }
            }
        }
        styleEditors[id] = editor
        return editor
    }

    /// Makes a style from the item's look: its look keys move into the style,
    /// and the item uses it. Returns false if the name is taken or empty.
    @discardableResult
    func makeStyle(_ name: String, from item: EditorItem) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, styles[name] == nil else { return false }
        var style: [String: JSONValue] = [:]
        for key in LinkedStyles.lookKeys {
            if let value = item.fields[key] {
                style[key] = value
                item.fields.removeValue(forKey: key)
            }
        }
        styles[name] = style
        item.fields[LinkedStyles.key] = .string(name)
        item.changed()
        return true
    }

    func renameStyle(_ name: String, to newName: String) -> Bool {
        let newName = newName.trimmingCharacters(in: .whitespaces)
        guard !newName.isEmpty, newName != name, styles[newName] == nil, let style = styles[name] else { return false }
        styles[newName] = style
        styles.removeValue(forKey: name)
        styleEditors = styleEditors.filter { !$0.key.hasPrefix(name + "\u{0}") }
        for item in items(usingStyle: name) {
            item.fields[LinkedStyles.key] = .string(newName)
            item.objectWillChange.send()
        }
        scheduleSave()
        return true
    }

    /// Removes the style; items that used it keep only their own settings.
    func deleteStyle(_ name: String) {
        for item in items(usingStyle: name) {
            item.fields.removeValue(forKey: LinkedStyles.key)
            item.objectWillChange.send()
        }
        styles.removeValue(forKey: name)
        styleEditors = styleEditors.filter { !$0.key.hasPrefix(name + "\u{0}") }
        scheduleSave()
    }

    /// Replaces the bar's background with another kind (or none).
    func setBarBackground(_ background: [String: JSONValue]?) {
        var updated = bar
        updated["background"] = background.map { .object($0) }
        guard updated != bar else { return }
        bar = updated
        scheduleSave()
    }

    func undo() {
        flushSave()
        guard let previous = undoStack.popLast(), let current = savedText else { return }
        redoStack.append(current)
        restore(previous)
    }

    func redo() {
        flushSave()
        guard let next = redoStack.popLast(), let current = savedText else { return }
        undoStack.append(current)
        restore(next)
    }

    private func restore(_ text: String) {
        guard let root = try? JSONValue.parse(text) else { return }
        read(root)
        write(text)
    }

    private func save() {
        saveWork = nil
        let text = serialized
        guard text != savedText else { return }
        if let previous = savedText {
            undoStack.append(previous)
            redoStack = []
        }
        write(text)
    }

    private func write(_ text: String) {
        backUpOnce()
        savedText = text
        do {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            // Not atomic on purpose: an atomic write replaces the file, which would
            // detach the file watcher that reloads the bar on external edits.
            try Data(text.utf8).write(to: URL(fileURLWithPath: path))
            lastSaved = Date()
            TouchBarController.shared.reloadAfterEdit()
            onSaved?()
        } catch {
            loadError = "Couldn't save: \(error.localizedDescription)"
        }
    }

    /// Saving rewrites the file without comments, so keep the original once.
    private func backUpOnce() {
        guard !backedUpPaths.contains(path), FileManager.default.fileExists(atPath: path) else { return }
        backedUpPaths.insert(path)
        let backup = path + ".bak"
        try? FileManager.default.removeItem(atPath: backup)
        try? FileManager.default.copyItem(atPath: path, toPath: backup)
    }
}

// MARK: - Item catalog

enum FieldKind {
    case text(placeholder: String)
    case multiline
    case number(placeholder: String)
    case toggle(default: Bool)
    case choice([String])
    /// A few named choices side by side; `fallback` is the one in effect when unset.
    case segments([(value: String, label: String)], fallback: String)
    /// An app (its bundle id): known ones that are installed, or any other chosen from Applications.
    case app(suggested: [(id: String, name: String)], fallback: String)
}

struct FieldSpec: Identifiable {
    let path: String
    let label: String
    var kind: FieldKind
    /// A line under the label saying what it does, in plain words.
    var help: String? = nil
    /// The inspector box it goes in (the item's name when unset).
    var section: String? = nil
    var id: String { path }
}

struct ItemTypeInfo {
    let type: String
    let name: String
    let symbol: String
    let category: String
    let defaults: [String: JSONValue]
    let fields: [FieldSpec]
    /// A ready-made item the library adds whole (e.g. brightness down and up in
    /// a group); its "type" is the item's real type.
    var template: [String: JSONValue]? = nil
    /// The icon the item draws on the bar until it's given one, and a note when
    /// it changes by itself. The Icon row shows it in place of "None".
    func builtInIcon(design: String?) -> (symbol: String, note: String?)? {
        if let symbol = StripeKeys.symbols[type] { return (symbol, nil) }
        switch type {
        case "previous": return ("backward.fill", nil)
        case "next": return ("forward.fill", nil)
        case "play": return ("playpause.fill", nil)
        case "mute": return ("speaker.wave.2.fill", "Built in, follows the volume")
        case "music": return ("music.note", "Built in, album art while playing")
        case "screenshot": return ("camera.viewfinder", nil)
        case "cpu": return ("cpu", nil)
        case "gpu": return ("cube", nil)
        case "performance": return (design ?? "chip") == "chip" ? ("cpu", nil) : nil
        case "weather": return ("cloud.sun", "Built in, follows the weather")
        case "pomodoro": return ("timer", nil)
        case "timer": return ("timer", "Built in, a ring and time left while running")
        case "audioOutput": return ("hifispeaker", "Built in, follows the output device")
        case "disk": return ("internaldrive", nil)
        case "clipboard": return ("doc.on.clipboard", nil)
        case "bluetooth": return ("headphones", "Built in, the device lowest on battery")
        case "temperature": return ("thermometer.medium", nil)
        case "windowSnap": return ("rectangle.lefthalf.inset.filled", "Built in, follows where it moves the window")
        case "shortcut": return design == "color" ? (ShortcutBarItem.defaultSymbol, nil) : nil
        case "claude": return (ItemGlyph.claude, "Built in, Claude's mascot, animated")
        case "dnd": return ("moon", "Built in, filled while on")
        case "caffeinate": return ("cup.and.saucer", "Built in, filled while on")
        case "nightShift": return ("sun.haze", "Built in, filled while on")
        case "darkMode": return ("circle.lefthalf.filled", nil)
        case "inputsource": return ("globe", nil)
        case "group": return ("folder.fill", nil)
        default: return nil
        }
    }
    var isContainer: Bool { ["group", "popover", "cluster", "cards", "card"].contains(template?["type"]?.string ?? type) }
    /// Drawn without a key unless the preset asks for one ("bordered": true).
    var borderlessByDefault: Bool {
        ["timeButton", "music", "dnd", "nightShift", "darkMode", "appleScriptTitledButton"].contains(type)
    }

    // What the inspector offers for this type, so it only shows controls that do something.

    /// Swipe gestures aren't drawn on the bar.
    var isVisibleOnBar: Bool { type != "swipe" }
    /// Buttons (and popovers, which are buttons) take the full set of styling options.
    /// Buttons (popovers and folders are buttons too). Dock and Up Next are scrolling strips.
    var supportsButtonStyling: Bool { !["cluster", "cards", "card", "volume", "brightness", "keyboardBrightness", "swipe", "dock", "upnext"].contains(type) }
    /// Clusters take a background and shape for the key their items share.
    var supportsBackground: Bool { supportsButtonStyling || ["cluster", "cards", "card"].contains(type) }
    /// The battery draws its own picture, whatever icon it's given.
    var supportsIcon: Bool { supportsButtonStyling && type != "battery" }
    var supportsActions: Bool { !isContainer && !["volume", "brightness", "keyboardBrightness", "swipe", "dock", "upnext"].contains(type) }
    /// The built-in designs the Style tab offers for this type, and the preset
    /// key that picks one. MTMR's classic look is one of them where it differs.
    var designs: (key: String, fallback: String, options: [(id: String, name: String, help: String)])? {
        if type == "performance" {
            return ("design", PerformanceBarItem.Design.chip.rawValue, [
                ("chip", "Chip", "Chip icon, figures in graph colors"),
                ("minimal", "Minimal", "Small labels, bold figures"),
                ("graph", "Graph", "A meter beside each figure"),
            ])
        }
        if type == "music" {
            return ("design", MusicBarItem.Design.lines.rawValue, [
                ("lines", "Two lines", "Artwork, title, artist and progress"),
                ("progress", "Progress", "Progress bar under the title"),
                ("equalizer", "Equalizer", "Animated bars while playing"),
                ("player", "Mini player", "Previous, play/pause and next on one key"),
                ("ring", "Ring", "Round artwork in a progress ring"),
            ])
        }
        if type == "pomodoro" {
            return ("design", PomodoroBarItem.Design.icon.rawValue, [
                ("icon", "Icon", "Timer icon, with a ring and time left while running"),
                ("ready", "Ready time", "Empty ring and focus length"),
                ("stacked", "Stacked", "Focus and break lengths on two lines, end time while running"),
                ("pill", "Start pill", "Red Focus button that fills while running"),
            ])
        }
        guard let classic = mtmrLook else { return nil }
        return ("theme", "stripe", [("stripe", "Stripe", "Stripe's look"), ("mtmr", "MTMR classic", classic)])
    }

    /// Which performance page holding it opens, if any.
    var performancePage: PerformancePanelOptions.Kind? {
        switch type {
        case "cpu": return .cpu
        case "gpu": return .gpu
        case "performance": return .unified
        default: return nil
        }
    }

    /// What the MTMR look changes for this type, if it has one ("theme": "mtmr").
    var mtmrLook: String? {
        switch type {
        case "battery": return "Text, like ⚡️64%, with time remaining"
        case "play": return "A static play/pause icon"
        case "mute": return "A static mute icon"
        case "volume", "brightness", "keyboardBrightness": return "Plain slider, no panel or end icons"
        case "escape": return "Regular-weight “esc”"
        case "delete": return "“del” as text"
        case "brightnessDown", "brightnessUp", "illuminationDown", "illuminationUp":
            return "MTMR's icon, on its own key"
        case "disk": return "Text on a key, like “212 GB free”"
        case "temperature": return "Text on a key, like “62°C”"
        case "staticButton", "shortcut": return "A standard key with regular-weight text"
        case "appleScriptTitledButton": return "Standard key, regular text, ⏳ until first value"
        case "shellScriptTitledButton", "cpu", "currency", "weather", "yandexWeather",
             "inputsource", "music", "network":
            return "⏳ until first value, no fade-in"
        default: return nil
        }
    }

    /// Brightness and volume keys, which keep stepping while held.
    var repeatsWhileHeld: Bool { ["brightnessUp", "brightnessDown", "volumeUp", "volumeDown"].contains(type) }
    /// Volume, brightness and keyboard light sliders, which tick as they're dragged.
    var isSlider: Bool { ["volume", "brightness", "keyboardBrightness"].contains(type) }
    /// What "active" means for items that know their own on/off state.
    var builtInActiveState: String? {
        switch type {
        case "dnd": return "Do Not Disturb is on"
        case "caffeinate": return "the Mac is kept awake"
        case "shortcut": return "the shortcut is running"
        case "timer": return "the timer or stopwatch is running"
        case "nightShift": return "Night Shift is on"
        case "darkMode": return "Dark Mode is on"
        case "mute": return "the sound is muted"
        case "play": return "something is playing"
        case "pomodoro": return "a timer is running"
        default: return nil
        }
    }
    /// Media keys and similar read best as icons alone (on the bar canvas too).
    var isIconOnly: Bool { category == "Media" || category == "Keys" || type == "close" }
}

enum ItemCatalog {
    /// What the Screenshot key's tap or hold does.
    static let screenshotModes: [(value: String, label: String)] =
        [("toolbar", "Toolbar"), ("area", "Area"), ("window", "Window"), ("screen", "Screen")]

    static let categories = ["Buttons", "Keys", "Media", "Status", "System", "Sliders", "Containers", "Other"]

    static let all: [ItemTypeInfo] = [
        // Buttons
        ItemTypeInfo(type: "staticButton", name: "Button", symbol: "rectangle.fill", category: "Buttons",
                     defaults: ["title": .string("Button")],
                     fields: [FieldSpec(path: "title", label: "Title", kind: .text(placeholder: "Button"))]),
        ItemTypeInfo(type: "shellScriptTitledButton", name: "Shell Script", symbol: "terminal", category: "Buttons",
                     defaults: ["source": .object(["inline": .string("date +%H:%M:%S")]), "refreshInterval": .number(5)],
                     fields: [FieldSpec(path: "source.inline", label: "Script (output becomes the title)", kind: .multiline),
                              FieldSpec(path: "source.filePath", label: "…or script file", kind: .text(placeholder: "~/bin/status.sh")),
                              FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "1800"))]),
        ItemTypeInfo(type: "shortcut", name: "Shortcut", symbol: "square.stack.3d.up.fill", category: "Buttons",
                     defaults: ["name": .string("")],
                     fields: [FieldSpec(path: "name", label: "Shortcut", kind: .text(placeholder: "Name in the Shortcuts app"),
                                        help: "The key shows this name unless it has a title"),
                              FieldSpec(path: "design", label: "Design", kind: .choice(["today", "color"]),
                                        help: "Today: a pill, lit while it runs · Color: a key in its color with its icon, a spinner while it runs"),
                              FieldSpec(path: "color", label: "Color", kind: .text(placeholder: "#5E5CE6"),
                                        help: "For the Color design: a hex color or a name like purple")]),
        ItemTypeInfo(type: "appleScriptTitledButton", name: "AppleScript", symbol: "applescript", category: "Buttons",
                     defaults: ["source": .object(["inline": .string("return \"Hello\"")]), "refreshInterval": .number(30)],
                     fields: [FieldSpec(path: "source.inline", label: "AppleScript (result becomes the title)", kind: .multiline),
                              FieldSpec(path: "source.filePath", label: "…or script file", kind: .text(placeholder: "~/scripts/title.scpt")),
                              FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "1800"))]),

        // Keys
        simple("escape", "Escape", "escape", "Keys"),
        simple("delete", "Delete", "delete.left", "Keys"),
        // Each ready-made pair, then its keys on their own, down before up.
        pair("brightness", "Brightness", "sun.max", down: "brightnessDown", up: "brightnessUp"),
        simple("brightnessDown", "Brightness Down", "sun.min", "Keys"),
        simple("brightnessUp", "Brightness Up", "sun.max", "Keys"),
        pair("keyboardLight", "Keyboard Light", "light.max", down: "illuminationDown", up: "illuminationUp"),
        simple("illuminationDown", "Keyboard Light Down", "light.min", "Keys"),
        simple("illuminationUp", "Keyboard Light Up", "light.max", "Keys"),
        // All four window keys in a group, then one key that's set to any of them.
        ItemTypeInfo(type: templatePrefix + "windowSnapping", name: "Window Snapping", symbol: "rectangle.split.2x1",
                     category: "Keys", defaults: [:], fields: [],
                     template: ["type": .string("cluster"), "dividers": .bool(true), "itemWidth": .number(44), "cornerRadius": .number(8),
                                "items": .array(WindowSnap.Target.basic.map {
                                    .object(["type": .string("windowSnap"), "to": .string($0.rawValue)])
                                })]),
        // One key that opens a panel of every layout.
        ItemTypeInfo(type: templatePrefix + "windowLayouts", name: "Window Layouts", symbol: "rectangle.split.2x1",
                     category: "Keys", defaults: [:], fields: [],
                     template: ["type": .string("windowSnap"), "to": .string("choose")]),
        ItemTypeInfo(type: "windowSnap", name: "Window Snap", symbol: "rectangle.lefthalf.inset.filled", category: "Keys",
                     defaults: ["to": .string("left")],
                     fields: [FieldSpec(path: "to", label: "Moves the front window to",
                                        kind: .choice(WindowSnap.Target.layouts.map(\.rawValue) + ["choose"]),
                                        help: "Halves, thirds, quarters, full, center or the next display; choose opens a panel of them all. Needs the Accessibility permission")]),

        // Media
        // The ready-made groups first, then each key on its own.
        group("media", "Media Controls", "playpause.fill", ["previous", "play", "next"], category: "Media"),
        pair("volume", "Volume", "speaker.wave.2.fill", down: "volumeDown", up: "volumeUp", category: "Media"),
        simple("previous", "Previous", "backward.fill", "Media"),
        ItemTypeInfo(type: "play", name: "Play / Pause", symbol: "playpause.fill", category: "Media", defaults: [:],
                     fields: [FieldSpec(path: "litWhilePlaying", label: "Lit while playing", kind: .choice(["pause", "play"])),
                              FieldSpec(path: "player", label: "Player", kind: .app(suggested: MusicPlayer.known, fallback: MusicPlayer.appleMusic),
                                        help: "What play starts when nothing is loaded")]),
        simple("next", "Next", "forward.fill", "Media"),
        simple("volumeDown", "Volume Down", "speaker.wave.1", "Media"),
        simple("volumeUp", "Volume Up", "speaker.wave.3", "Media"),
        simple("mute", "Mute", "speaker.slash", "Media"),
        ItemTypeInfo(type: "audioOutput", name: "Sound Output", symbol: "hifispeaker", category: "Media", defaults: [:],
                     fields: [FieldSpec(path: "design", label: "Design",
                                        kind: .choice(["today", "icon", "volume"]),
                                        help: "Today: icon and name · Icon: just the icon, the output in use lit · Volume: icon and level, the panel ends in a volume slider"),
                              FieldSpec(path: "tap", label: "Tap",
                                        kind: .segments([("list", "List outputs"), ("next", "Next output")], fallback: "list"),
                                        help: "Hold does the other"),
                              FieldSpec(path: "showName", label: "Show the device's name", kind: .toggle(default: true),
                                        help: "For the Today design")]),
        ItemTypeInfo(type: "music", name: "Now Playing", symbol: "music.note", category: "Media", defaults: [:],
                     fields: [FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "5")),
                              FieldSpec(path: "disableMarquee", label: "Disable scrolling text", kind: .toggle(default: false)),
                              FieldSpec(path: "player", label: "Player", kind: .app(suggested: MusicPlayer.known, fallback: MusicPlayer.appleMusic),
                                        help: "What play starts when nothing is loaded")]),

        // Status
        ItemTypeInfo(type: "timeButton", name: "Clock", symbol: "clock", category: "Status", defaults: ["formatTemplate": .string("HH:mm")],
                     fields: [FieldSpec(path: "formatTemplate", label: "Format", kind: .text(placeholder: "HH:mm")),
                              FieldSpec(path: "timeZone", label: "Time zone", kind: .text(placeholder: "e.g. UTC or Europe/London")),
                              FieldSpec(path: "locale", label: "Locale", kind: .text(placeholder: "e.g. en_GB"))]),
        ItemTypeInfo(type: "cpu", name: "CPU", symbol: "cpu", category: "Status", defaults: ["refreshInterval": .number(3)],
                     fields: [FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "5"))]),
        ItemTypeInfo(type: "gpu", name: "GPU", symbol: "cube", category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "2"))]),
        ItemTypeInfo(type: "performance", name: "CPU + GPU", symbol: "cpu", category: "Status", defaults: [:], fields: []),
        ItemTypeInfo(type: "disk", name: "Disk Space", symbol: "internaldrive", category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "design", label: "Design", kind: .choice(["bar", "ring"]),
                                        help: "Bar: the free space over a capacity bar · Ring: a ring that fills as the disk fills"),
                              FieldSpec(path: "show", label: "Show",
                                        kind: .segments([("free", "Free"), ("used", "Used")], fallback: "free")),
                              FieldSpec(path: "path", label: "Disk", kind: .text(placeholder: "/"),
                                        help: "Any folder on it; the startup disk when empty"),
                              FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "60"))]),
        ItemTypeInfo(type: "temperature", name: "Temperature / Fan", symbol: "thermometer.medium", category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "design", label: "Design",
                                        kind: .choice(["today", "thermal", "gauge", "history", "quiet"]),
                                        help: "Today: thermometer and fan · Thermal: macOS's state on a pill · Gauge: an arc · History: the last 10 min · Quiet: just the number"),
                              FieldSpec(path: "show", label: "Show",
                                        kind: .segments([("temperature", "Temperature"), ("fan", "Fan"), ("both", "Both")],
                                                        fallback: "temperature"),
                                        help: "For the Today design; a tap lists every reading"),
                              FieldSpec(path: "units", label: "Units",
                                        kind: .segments([("celsius", "°C"), ("fahrenheit", "°F")],
                                                        fallback: Locale.current.usesMetricSystem ? "celsius" : "fahrenheit")),
                              FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "5"))]),
        ItemTypeInfo(type: "network", name: "Network Speed", symbol: "arrow.up.arrow.down", category: "Status", defaults: ["flip": .bool(true)],
                     fields: [FieldSpec(path: "flip", label: "Upload on top", kind: .toggle(default: false)),
                              FieldSpec(path: "units", label: "Units", kind: .choice(["dynamic", "B/s", "KB/s", "MB/s", "GB/s"]))]),
        ItemTypeInfo(type: "battery", name: "Battery", symbol: "battery.75", category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "showIcon", label: "Show battery icon", kind: .toggle(default: true)),
                              FieldSpec(path: "showPercentage", label: "Show percentage", kind: .toggle(default: true)),
                              FieldSpec(path: "percentInside", label: "Percentage inside the icon", kind: .toggle(default: false)),
                              FieldSpec(path: "showTime", label: "Show time remaining", kind: .toggle(default: false)),
                              FieldSpec(path: "animate", label: "Animate while charging", kind: .toggle(default: true)),
                              FieldSpec(path: "tapToCycle", label: "Tap to show time remaining", kind: .toggle(default: true)),
                              FieldSpec(path: "lowThreshold", label: "Low battery warning at (%)", kind: .number(placeholder: "20"))]),
        ItemTypeInfo(type: "bluetooth", name: "Bluetooth Batteries", symbol: "headphones", category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "design", label: "Design", kind: .choice(["today", "rings", "row", "bars", "charging"]),
                                        help: "Today: icon and level · Rings: the icon in a ring filled to its level · Row: every device, a dot each · Bars: a level bar per battery · Charging: today, with a bolt while charging"),
                              FieldSpec(path: "showLowest", label: "Show the lowest level on the key", kind: .toggle(default: true),
                                        help: "A tap lists every device's level"),
                              FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "300"))]),
        ItemTypeInfo(type: "weather", name: "Weather", symbol: "cloud.sun", category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "api_key", label: "OpenWeatherMap API key", kind: .text(placeholder: "required")),
                              FieldSpec(path: "units", label: "Units", kind: .choice(["metric", "imperial"])),
                              FieldSpec(path: "icon_type", label: "Icons", kind: .choice(["text", "images"])),
                              FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "1800"))]),
        ItemTypeInfo(type: "currency", name: "Currency", symbol: "dollarsign.circle", category: "Status", defaults: ["from": .string("BTC"), "to": .string("USD")],
                     fields: [FieldSpec(path: "from", label: "From", kind: .text(placeholder: "BTC")),
                              FieldSpec(path: "to", label: "To", kind: .text(placeholder: "USD")),
                              FieldSpec(path: "full", label: "Show full price", kind: .toggle(default: false)),
                              FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "600"))]),
        ItemTypeInfo(type: "upnext", name: "Up Next (Calendar)", symbol: "calendar", category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "from", label: "From (hours from now)", kind: .number(placeholder: "0")),
                              FieldSpec(path: "to", label: "To (hours from now)", kind: .number(placeholder: "12")),
                              FieldSpec(path: "maxToShow", label: "Max events", kind: .number(placeholder: "3")),
                              FieldSpec(path: "autoResize", label: "Auto-resize", kind: .toggle(default: false))]),
        ItemTypeInfo(type: "pomodoro", name: "Pomodoro", symbol: "timer", category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "workTime", label: "Work (s)", kind: .number(placeholder: "1500")),
                              FieldSpec(path: "restTime", label: "Rest (s)", kind: .number(placeholder: "600"))]),
        ItemTypeInfo(type: "timer", name: "Timer", symbol: "timer", category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "design", label: "Design",
                                        kind: .segments([("today", "Ring"), ("quiet", "Quiet")], fallback: "today"),
                                        help: "Ring: an icon, and a ring with the time while running · Quiet: just the time"),
                              FieldSpec(path: "presets", label: "Lengths", kind: .text(placeholder: "5, 10, 15, 25, 45"),
                                        help: "Minutes, separated by commas"),
                              FieldSpec(path: "stopwatch", label: "Offer a stopwatch", kind: .toggle(default: true))]),
        ItemTypeInfo(type: "claude", name: "Claude Code", symbol: ItemGlyph.claude, category: "Status", defaults: [:],
                     fields: [FieldSpec(path: "design", label: "Design",
                                        kind: .segments([("wide", "Wide"), ("compact", "Compact")], fallback: "wide"),
                                        help: "Wide shows what Claude is doing; compact only the mascot and time"),
                              FieldSpec(path: "usageFrom", label: "Plan usage from",
                                        kind: .segments([("cli", "Claude Code"), ("desktop", "Claude app")], fallback: "cli"),
                                        help: "They can be logged in to different accounts"),
                              FieldSpec(path: "openWhenNeeded", label: "Open when Claude needs you", kind: .toggle(default: true),
                                        help: "Shows Yes and No while Claude asks for permission"),
                              FieldSpec(path: "runCommands", label: "Run slash commands right away", kind: .toggle(default: false),
                                        help: "Off: the command is typed and you press Return")]),

        // System
        simple("dnd", "Do Not Disturb", "moon.fill", "System"),
        ItemTypeInfo(type: "caffeinate", name: "Caffeinate", symbol: "cup.and.saucer.fill", category: "System", defaults: [:],
                     fields: [FieldSpec(path: "design", label: "Design",
                                        kind: .segments([("today", "Cup"), ("timeLeft", "Time left"), ("choose", "Choose")], fallback: "today"),
                                        help: "Cup: fills while on · Time left: shows and drains the time left · Choose: a tap picks how long, a hold stays on"),
                              FieldSpec(path: "display", label: "Keep the screen on", kind: .toggle(default: true),
                                        help: "Off: only the Mac stays awake"),
                              FieldSpec(path: "minutes", label: "Turn off after", kind: .number(placeholder: "Never"),
                                        help: "Minutes; not used by Choose")]),
        simple("nightShift", "Night Shift", "sun.haze", "System"),
        simple("darkMode", "Dark Mode", "circle.lefthalf.filled", "System"),
        simple("inputsource", "Input Source", "globe", "System"),
        ItemTypeInfo(type: "clipboard", name: "Clipboard History", symbol: "doc.on.clipboard", category: "System", defaults: [:],
                     fields: [FieldSpec(path: "count", label: "Show the last", kind: .number(placeholder: "8"),
                                        help: "Copies, up to 20"),
                              FieldSpec(path: "paste", label: "Paste when tapped", kind: .toggle(default: true),
                                        help: "Off: only copies it"),
                              FieldSpec(path: "hand", label: "Opens from",
                                        kind: .segments([("auto", "Key's side"), ("left", "Left"), ("right", "Right")], fallback: "auto"),
                                        help: "End of the bar the copies and ✕ sit at")]),
        ItemTypeInfo(type: "screenshot", name: "Screenshot", symbol: "camera.viewfinder", category: "System", defaults: [:],
                     fields: [FieldSpec(path: "tap", label: "Tap", kind: .segments(ItemCatalog.screenshotModes, fallback: "toolbar"),
                                        help: "Toolbar opens macOS's Screenshot controls",
                                        section: "Capture"),
                              FieldSpec(path: "hold", label: "Hold", kind: .segments(ItemCatalog.screenshotModes, fallback: "area"),
                                        section: "Capture"),
                              FieldSpec(path: "saveTo", label: "Save to",
                                        kind: .segments([("clipboard", "Clipboard"), ("file", "File"), ("preview", "Preview")], fallback: "clipboard"),
                                        help: "For area, window and screen; the toolbar has its own Options", section: "Capture"),
                              FieldSpec(path: "delay", label: "Delay",
                                        kind: .segments([("0", "None"), ("5", "5 s"), ("10", "10 s")], fallback: "0"),
                                        help: "Before an area, window or screen capture", section: "Capture"),
                              FieldSpec(path: "sound", label: "Shutter sound", kind: .toggle(default: true), section: "Capture"),
                              FieldSpec(path: "nativeBar", label: "Hide the bar while taking a screenshot",
                                        kind: .toggle(default: true),
                                        help: "So macOS's own screenshot controls show on the Touch Bar", section: "Touch Bar")]),
        simple("sleep", "Sleep", "powersleep", "System"),
        simple("displaySleep", "Display Sleep", "display", "System"),
        ItemTypeInfo(type: "dock", name: "Dock", symbol: "dock.rectangle", category: "System", defaults: [:],
                     fields: [FieldSpec(path: "autoResize", label: "Auto-resize", kind: .toggle(default: false)),
                              FieldSpec(path: "filter", label: "Only apps matching (regex)", kind: .text(placeholder: "Safari|Mail"))]),

        // Sliders
        simple("volume", "Volume Slider", "slider.horizontal.3", "Sliders", defaults: ["width": .number(240)]),
        ItemTypeInfo(type: "brightness", name: "Brightness Slider", symbol: "sun.max.fill", category: "Sliders", defaults: ["width": .number(240)],
                     fields: [FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "0.5"))]),
        ItemTypeInfo(type: "keyboardBrightness", name: "Keyboard Light Slider", symbol: "light.max", category: "Sliders", defaults: ["width": .number(240)],
                     fields: [FieldSpec(path: "refreshInterval", label: "Refresh every (s)", kind: .number(placeholder: "0.5"))]),

        // Containers
        // A neutral icon until it's given one: with a volume slider first inside,
        // the icon follows the volume anyway ("liveIcon").
        ItemTypeInfo(type: "popover", name: "Popover", symbol: "rectangle.expand.vertical", category: "Containers",
                     defaults: ["symbol": .string("ellipsis.circle"), "pressAndHold": .bool(true)],
                     fields: [FieldSpec(path: "pressAndHold", label: "Press and hold to slide", kind: .toggle(default: false)),
                              FieldSpec(path: "liveIcon", label: "Icon shows the volume level", kind: .toggle(default: true)),
                              FieldSpec(path: "autoClose", label: "Auto-close after (s)", kind: .number(placeholder: "never"))]),
        ItemTypeInfo(type: "cluster", name: "Group", symbol: "rectangle.split.3x1", category: "Containers",
                     defaults: ["itemWidth": .number(40)],
                     fields: ItemCatalog.rowLayout(spacingPlaceholder: "0", paddingPlaceholder: "Automatic", section: "Layout")),
        ItemTypeInfo(type: "group", name: "Folder", symbol: "folder", category: "Containers",
                     defaults: ["symbol": .string("folder.fill")], fields: []),
        // Starts empty, like the other containers: drop items on it to fill its first card.
        ItemTypeInfo(type: "cards", name: "Cards", symbol: "rectangle.stack", category: "Containers",
                     defaults: ["cornerRadius": .number(8), "cards": .array([])],
                     fields: [FieldSpec(path: "direction", label: "Cards behind",
                                        kind: .segments([("across", "Right"), ("up", "Below"), ("down", "Above")], fallback: "across"),
                                        section: "Changing cards"),
                              FieldSpec(path: "loop", label: "Wrap around", kind: .toggle(default: false), section: "Changing cards"),
                              FieldSpec(path: "remember", label: "Reopen on the last card", kind: .toggle(default: true),
                                        help: "Across app switches and restarts", section: "Changing cards"),
                              FieldSpec(path: "rotate", label: "Turn to next card", kind: .number(placeholder: "Never"),
                                        help: "After inactive for (seconds)", section: "Changing cards")]
                         + [ItemCatalog.rowAlignment(section: "Each card's row")]
                         + ItemCatalog.rowLayout(spacingPlaceholder: "8", paddingPlaceholder: "8", section: "Each card's row")),
        simple("close", "Close Folder", "chevron.left", "Containers"),

        // Other
        ItemTypeInfo(type: "swipe", name: "Swipe Gesture", symbol: "hand.draw", category: "Other",
                     defaults: ["fingers": .number(2), "direction": .string("right")],
                     fields: [FieldSpec(path: "fingers", label: "Fingers (2–4)", kind: .number(placeholder: "2")),
                              FieldSpec(path: "direction", label: "Direction", kind: .choice(["left", "right"])),
                              FieldSpec(path: "minOffset", label: "Min distance", kind: .number(placeholder: "0")),
                              FieldSpec(path: "sourceBash.inline", label: "Shell command", kind: .multiline),
                              FieldSpec(path: "sourceApple.inline", label: "AppleScript", kind: .multiline)]),
        simple("exitTouchbar", "Exit Stripe Bar", "xmark.circle", "Other"),
    ]

    /// How a group, or a deck's cards, lay out their row of items.
    private static func rowLayout(spacingPlaceholder: String, paddingPlaceholder: String, section: String) -> [FieldSpec] {
        [FieldSpec(path: "dividers", label: "Lines between items", kind: .toggle(default: false), section: section),
         FieldSpec(path: "itemWidth", label: "Minimum item width", kind: .number(placeholder: "Automatic"),
                   help: "Points", section: section),
         FieldSpec(path: "spacing", label: "Gap between items", kind: .number(placeholder: spacingPlaceholder), help: "Points",
                   section: section),
         FieldSpec(path: "padding", label: "Space at the ends", kind: .number(placeholder: paddingPlaceholder), help: "Points",
                   section: section)]
    }

    /// Where a card's row sits on it.
    private static func rowAlignment(section: String) -> FieldSpec {
        FieldSpec(path: "alignment", label: "Alignment",
                  kind: .segments([("left", "Left"), ("center", "Middle"), ("right", "Right")], fallback: "center"), section: section)
    }

    private static func simple(_ type: String, _ name: String, _ symbol: String, _ category: String,
                               defaults: [String: JSONValue] = [:]) -> ItemTypeInfo {
        return ItemTypeInfo(type: type, name: name, symbol: symbol, category: category, defaults: defaults, fields: [])
    }

    /// Library types that stand for a template rather than an item type.
    static let templatePrefix = "template:"

    /// A down and an up key side by side in one group, split by a divider.
    private static func pair(_ id: String, _ name: String, _ symbol: String, down: String, up: String,
                             category: String = "Keys") -> ItemTypeInfo {
        group(id, name, symbol, [down, up], category: category)
    }

    /// Keys side by side in one group, split by dividers: a ready-made group.
    private static func group(_ id: String, _ name: String, _ symbol: String, _ types: [String], category: String) -> ItemTypeInfo {
        ItemTypeInfo(type: templatePrefix + id, name: name, symbol: symbol, category: category, defaults: [:], fields: [],
                     template: ["type": .string("cluster"), "dividers": .bool(true), "itemWidth": .number(44), "cornerRadius": .number(8),
                                "items": .array(types.map { .object(["type": .string($0)]) })])
    }

    /// A ready-made filling for an empty group or deck. Offered in its inspector
    /// while it's empty; a new one never starts with it.
    struct Starter {
        let name: String
        /// Item types: for a group a single list, for a deck one list per card.
        let cards: [[String]]
    }

    /// Everyday setups built only from built-in items, so they work as soon as they're added.
    static func starters(for type: String) -> [Starter] {
        switch type {
        case "cluster":
            return [Starter(name: "Media", cards: [["previous", "play", "next"]]),
                    Starter(name: "Brightness", cards: [["brightnessDown", "brightnessUp"]]),
                    Starter(name: "Volume", cards: [["volumeDown", "mute", "volumeUp"]])]
        case "cards":
            return [Starter(name: "Media, then toggles", cards: [["previous", "play", "next"], ["dnd", "darkMode", "nightShift"]]),
                    Starter(name: "System", cards: [["cpu", "gpu"], ["network"], ["battery"]]),
                    Starter(name: "Display", cards: [["brightnessDown", "brightnessUp"], ["illuminationDown", "illuminationUp"],
                                                     ["nightShift", "darkMode"]])]
        default:
            return []
        }
    }

    /// One card in a deck. Not in the library: cards are added from their deck.
    static let card = ItemTypeInfo(type: "card", name: "Card", symbol: "rectangle", category: "Containers", defaults: [:],
                                   fields: [FieldSpec(path: "title", label: "Name", kind: .text(placeholder: "Card"),
                                                      help: "Shown only in Settings")]
                                       // Unset, each falls back to the deck's (the inspector shows its value).
                                       + [rowAlignment(section: "Layout")]
                                       + rowLayout(spacingPlaceholder: "8", paddingPlaceholder: "8", section: "Layout"))

    static func info(for type: String) -> ItemTypeInfo {
        if type == "card" { return card }
        return all.first { $0.type == type }
            ?? ItemTypeInfo(type: type, name: type, symbol: "questionmark.square", category: "Other", defaults: [:], fields: [])
    }

    static func newItem(_ type: String, align: String, document: PresetDocument) -> EditorItem {
        // An item saved to My Items: a copy of it, placed where it's added.
        if let saved = SavedItems.shared.entry(for: type) {
            var fields = saved.item
            fields["align"] = align != "center" ? .string(align) : nil
            return EditorItem(fields: fields, document: document)
        }
        let info = self.info(for: type)
        var fields = info.template ?? info.defaults
        fields["type"] = fields["type"] ?? .string(type)
        if align != "center" { fields["align"] = .string(align) }
        if info.isContainer, fields["items"] == nil, type != "cards" {
            fields["items"] = .array([])
        }
        return EditorItem(fields: fields, document: document)
    }

    /// Whether a library type (including a saved item) is a folder, group or popover.
    static func isContainer(_ type: String) -> Bool {
        if let saved = SavedItems.shared.entry(for: type) { return saved.info.isContainer }
        return info(for: type).isContainer
    }

    /// SF Symbols offered in the icon picker; any other symbol name can be typed in.
    static let suggestedSymbols = [
        "cpu", "memorychip", "internaldrive", "network", "wifi", "antenna.radiowaves.left.and.right",
        "bolt.fill", "battery.100", "thermometer", "fanblades", "gauge", "chart.bar.fill",
        "clock", "clock.arrow.circlepath", "timer", "calendar", "alarm", "hourglass",
        "play.fill", "pause.fill", "playpause.fill", "backward.fill", "forward.fill", "music.note",
        "speaker.wave.2.fill", "speaker.slash.fill", "mic.fill", "sun.max.fill", "moon.fill", "moon.zzz.fill",
        "gearshape.fill", "slider.horizontal.3", "power", "lock.fill", "arrow.clockwise", "arrow.triangle.2.circlepath",
        "terminal", "chevron.left.forwardslash.chevron.right", "hammer.fill", "wrench.and.screwdriver.fill", "shippingbox.fill", "server.rack",
        "cup.and.saucer.fill", "bell.fill", "envelope.fill", "message.fill", "star.fill", "heart.fill",
        "checkmark.circle.fill", "xmark.circle.fill", "exclamationmark.triangle.fill", "info.circle.fill", "questionmark.circle", "plus.circle.fill",
        "house.fill", "folder.fill", "doc.fill", "trash.fill", "camera.fill", "globe",
    ]
}
