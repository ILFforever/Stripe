//
//  LinkedStyleSection.swift
//  Stripe
//
//  The Style tab's Linked Style box: which named style the item uses
//  ("useStyle"), making one from the item's look, and editing, renaming or
//  deleting it. Editing a style changes every item that uses it; an item's
//  own settings still win (see LinkedStyles).
//

import AppKit
import SwiftUI

struct LinkedStyleSection: View {
    @ObservedObject var item: EditorItem
    @ObservedObject var document: PresetDocument
    /// Whether the style's own settings show below, to edit.
    private let editing = State(initialValue: false)

    private var linked: String? { item[string: LinkedStyles.key] }

    var body: some View {
        let name = linked.flatMap { document.styles[$0] != nil ? $0 : nil }
        InspectorGroup(title: "Linked Style", symbol: "link") {
            FieldRow(label: "Style", help: help(name)) {
                Menu {
                    Button(action: { item[string: LinkedStyles.key] = nil }) {
                        if linked == nil { Image(systemName: "checkmark") }
                        Text("None")
                    }
                    ForEach(document.styleNames, id: \.self) { style in
                        Button(action: { item[string: LinkedStyles.key] = style }) {
                            if style == linked { Image(systemName: "checkmark") }
                            Text(style)
                        }
                    }
                    Divider()
                    Button("New Style from This Item…", action: newStyle)
                    if let name = name {
                        Button("Rename \u{201C}\(name)\u{201D}…") { rename(name) }
                        Button("Delete \u{201C}\(name)\u{201D}") { document.deleteStyle(name) }
                    }
                } label: {
                    Text(name ?? linked.map { "\($0) (missing)" } ?? "None")
                }
                .fixedSize()
            }
            if name != nil {
                ToggleRow(label: "Edit the style", help: "Changes every item using it",
                          defaultValue: false,
                          value: Binding(get: { editing.wrappedValue }, set: { editing.wrappedValue = $0 ?? false }))
            }
        }
        if let name = name, editing.wrappedValue {
            let editor = document.styleEditor(name, type: item.type)
            Text("Style \u{201C}\(name)\u{201D}")
                .font(.system(size: 13, weight: .semibold))
                .padding(.top, 4)
            StyleEditor(item: editor, whileOn: false).id(editor.id)
            if item.info.supportsButtonStyling {
                StyleEditor(item: editor, whileOn: true).id("on-\(editor.id)")
            }
        }
    }

    private func help(_ name: String?) -> String {
        guard let name = name else {
            return linked == nil ? "A named look shared by several items" : "This style isn't in the preset"
        }
        let count = document.items(usingStyle: name).count
        return "Used by \(count) item\(count == 1 ? "" : "s"); this item's own settings win"
    }

    private func newStyle() {
        guard let name = LinkedStyleSection.askName(title: "New Style", message: "Moves this item's look into a style other items can use.",
                                                    initial: "") else { return }
        if document.makeStyle(name, from: item) {
            editing.wrappedValue = true
        } else {
            NSSound.beep()
        }
    }

    private func rename(_ name: String) {
        guard let newName = LinkedStyleSection.askName(title: "Rename Style", message: "Items using it follow the new name.",
                                                       initial: name) else { return }
        if !document.renameStyle(name, to: newName), newName != name { NSSound.beep() }
    }

    /// A name typed into an alert, or nil if cancelled.
    static func askName(title: String, message: String, initial: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = initial
        field.placeholderString = "Name"
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}
