//
//  AddItemPicker.swift
//  Stripe
//
//  "Add Item" in a group, folder or popover: a popover with a search field and
//  every item in one scrolling list (My Items first, then by category), in
//  place of a menu of category submenus. Type to filter, ↑/↓ to move, Return
//  to add; or click one.
//

import SwiftUI

struct AddItemButton: View {
    /// Adds the chosen library type (an item type, or a My Items entry).
    let add: (String) -> Void
    private let showing = State(initialValue: false)

    var body: some View {
        Button(action: { showing.wrappedValue = true }) {
            Label("Add Item", systemImage: "plus")
        }
        .popover(isPresented: showing.projectedValue, arrowEdge: .bottom) {
            AddItemPicker { type in
                showing.wrappedValue = false
                add(type)
            }
        }
    }
}

struct AddItemPicker: View {
    let pick: (String) -> Void
    private let query: State<String>

    init(initialQuery: String = "", pick: @escaping (String) -> Void) {
        self.pick = pick
        query = State(initialValue: initialQuery)
    }
    private let highlighted = State<String?>(initialValue: nil)
    @ObservedObject private var saved = SavedItems.shared

    private struct Section: Identifiable {
        let title: String
        let items: [ItemTypeInfo]
        var id: String { title }
    }

    var body: some View {
        let sections = self.sections
        let flat = sections.flatMap { $0.items.map(\.type) }
        let current = highlighted.wrappedValue.flatMap { flat.contains($0) ? $0 : nil } ?? flat.first
        VStack(spacing: 0) {
            SearchField(placeholder: "Search items", text: query.projectedValue, focusOnAppear: true,
                        onMove: { step in move(step, in: flat, from: current) },
                        onSubmit: { if let type = current { pick(type) } })
                .padding(10)
            Divider()
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1, pinnedViews: [.sectionHeaders]) {
                        if sections.isEmpty {
                            Text("No items match \u{201C}\(query.wrappedValue)\u{201D}")
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                        }
                        ForEach(sections) { section in
                            SwiftUI.Section(header: header(section.title)) {
                                ForEach(section.items, id: \.type) { info in
                                    row(info, isHighlighted: info.type == current)
                                        .id(info.type)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
                }
                .onChange(of: highlighted.wrappedValue) { type in
                    if let type = type { scroller.scrollTo(type) }
                }
            }
        }
        .frame(width: 300, height: 420)
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(NSColor.windowBackgroundColor).opacity(0.95))
    }

    private func row(_ info: ItemTypeInfo, isHighlighted: Bool) -> some View {
        HStack(spacing: 9) {
            ItemGlyph(info.symbol, height: 12)
                .font(.system(size: 13))
                .foregroundColor(isHighlighted ? .white : .primary)
                .frame(width: 26, height: 22)
                .background(RoundedRectangle(cornerRadius: 5)
                    .fill(isHighlighted ? Color.white.opacity(0.2) : Color.primary.opacity(0.07)))
            Text(info.name)
                .foregroundColor(isHighlighted ? .white : .primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if !query.wrappedValue.isEmpty {
                Text(info.category)
                    .font(.system(size: 11))
                    .foregroundColor(isHighlighted ? .white.opacity(0.75) : .secondary)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 6).fill(isHighlighted ? Color.accentColor : Color.clear))
        .contentShape(Rectangle())
        .onHover { inside in if inside { highlighted.wrappedValue = info.type } }
        .onTapGesture { pick(info.type) }
        .help(info.name)
    }

    private func move(_ step: Int, in flat: [String], from current: String?) {
        guard !flat.isEmpty else { return }
        let index = current.flatMap { flat.firstIndex(of: $0) } ?? -step
        highlighted.wrappedValue = flat[min(max(index + step, 0), flat.count - 1)]
    }

    // MARK: Matching

    /// My Items, then each category; while searching, the best matches first.
    private var sections: [Section] {
        let mine = saved.entries.filter { !$0.info.isContainer }.map { entry in
            ItemTypeInfo(type: entry.libraryType, name: entry.name, symbol: entry.symbol, category: SavedItems.category,
                         defaults: [:], fields: [])
        }
        let all = mine + ItemCatalog.all.filter { !$0.isContainer }
        let words = query.wrappedValue.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else {
            return ([SavedItems.category] + ItemCatalog.categories).compactMap { category in
                let items = all.filter { $0.category == category }
                return items.isEmpty ? nil : Section(title: category, items: items)
            }
        }
        let ranked = all.compactMap { info -> (ItemTypeInfo, Int)? in
            score(info, words).map { (info, $0) }
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
        .map { $0.0 }
        return ranked.isEmpty ? [] : [Section(title: "Results", items: ranked)]
    }

    /// Every word must appear in the name, type or category; names that start
    /// with the search (or have a word that does) rank first.
    private func score(_ info: ItemTypeInfo, _ words: [String]) -> Int? {
        let name = info.name.lowercased()
        let haystack = [name, info.type.lowercased(), info.category.lowercased()].joined(separator: " ")
        guard words.allSatisfy({ haystack.contains($0) }) else { return nil }
        let query = words.joined(separator: " ")
        if name == query { return 4 }
        if name.hasPrefix(query) { return 3 }
        if name.split(separator: " ").contains(where: { $0.hasPrefix(words[0]) }) { return 2 }
        return words.allSatisfy { name.contains($0) } ? 1 : 0
    }
}
