//
//  NetworkPanelSection.swift
//  Stripe
//
//  The network item's "Network Overview" section: a live picture of the page that
//  holding it opens, and its options (what holding does, which end the back
//  button is at, which tiles show, and what the graph draws).
//

import SwiftUI

struct NetworkPanelSection: View {
    @ObservedObject var item: EditorItem
    @ObservedObject var preview: NetworkPanelPreviewModel

    private var holdAction: String { item[string: "holdOpens"] ?? "details" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            previewImage
                .padding(.top, 10)
                .padding(.bottom, 8)

            FieldRow(label: "Press and hold") {
                segments("holdOpens", default: "details",
                         [("details", "Opens overview"), ("settings", "Opens Network settings"), ("nothing", "Nothing")])
            }

            Group {
                FieldRow(label: "Back button") {
                    segments("panelCloseSide", default: "", [("", "Network's side"), ("left", "Left"), ("right", "Right")])
                }
                FieldRow(label: "Tiles", help: "Ping asks your router and 1.1.1.1") {
                    HStack(spacing: 12) {
                        ForEach(NetworkPanelSection.tiles, id: \.0) { tile, name in
                            Toggle(name, isOn: tileBinding(tile)).toggleStyle(.checkbox)
                        }
                    }
                }
                FieldRow(label: "Graph shows") {
                    segments("panelGraphShows", default: "speed", [("speed", "Speed"), ("signal", "Wi-Fi signal")])
                }
                FieldRow(label: "Graph covers") {
                    Picker("", selection: Binding(get: { Int(item[number: "panelGraphMinutes"] ?? 10) },
                                                  set: { item[number: "panelGraphMinutes"] = $0 == 10 ? nil : Double($0) })) {
                        Text("2 min").tag(2)
                        Text("10 min").tag(10)
                        Text("30 min").tag(30)
                        Text("1 hour").tag(60)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            .disabled(holdAction != "details")
            .opacity(holdAction == "details" ? 1 : 0.45)
        }
        .onAppear { preview.show(item) }
        .onDisappear { preview.stop(item) }
        // Closing Settings keeps its window, and the views never "disappear".
        .background(WindowVisibility { visible in visible ? preview.show(item) : preview.stop(item) })
        .onReceive(item.objectWillChange) { _ in
            // After the change lands.
            DispatchQueue.main.async { if preview.isRunning { preview.show(item) } }
        }
    }

    private var previewImage: some View {
        GeometryReader { geometry in
            Group {
                if let image = preview.image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: geometry.size.width)
                } else {
                    Color.clear
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black))
            .opacity(holdAction == "details" ? 1 : 0.45)
        }
        // The bar is about 1004 × 30 points, plus a little room around it.
        .aspectRatio(1004 / 36, contentMode: .fit)
    }

    private static let tiles: [(NetworkPanelOptions.Tile, String)] = [
        (.signal, "Signal"), (.graph, "Graph"), (.speed, "Speed"), (.ping, "Ping"), (.link, "Link"), (.today, "Today"), (.apps, "Top apps"),
    ]

    /// A choice stored as nothing while it's the default.
    private func segments(_ path: String, default fallback: String, _ choices: [(String, String)]) -> some View {
        Picker("", selection: Binding(get: { item[string: path] ?? fallback },
                                      set: { item[string: path] = $0 == fallback ? nil : $0 })) {
            ForEach(choices, id: \.0) { value, name in Text(name).tag(value) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    /// The default tiles are stored as nothing; any other choice as the full list.
    private func tileBinding(_ tile: NetworkPanelOptions.Tile) -> Binding<Bool> {
        let current = item.fields["panelTiles"]?.array?.compactMap { $0.string }
            .compactMap(NetworkPanelOptions.Tile.init(rawValue:)) ?? Array(NetworkPanelOptions.defaultTiles)
        return Binding(get: { current.contains(tile) }, set: { on in
            let next = NetworkPanelOptions.Tile.allCases.filter { $0 == tile ? on : current.contains($0) }
            item.setRaw("panelTiles", Set(next) == NetworkPanelOptions.defaultTiles ? nil : .array(next.map { .string($0.rawValue) }))
        })
    }
}

/// Draws the network page away from the bar, with the options being edited,
/// refreshing every two seconds while the section is on screen.
final class NetworkPanelPreviewModel: ObservableObject {
    static let shared = NetworkPanelPreviewModel()

    @Published private(set) var image: NSImage?

    private var content: NetworkPanelContent?
    private var options: NetworkPanelOptions?
    private let host = NSView()
    private var timer: RepeatingTimer?
    /// The item last shown, so a section going away can't stop its successor's picture.
    private weak var item: EditorItem?

    var isRunning: Bool { timer != nil }

    func show(_ item: EditorItem) {
        guard let options = NetworkPanelPreviewModel.options(of: item) else { return }
        self.item = item
        if options != self.options {
            self.options = options
            rebuild(options)
        }
        render()
        if timer == nil {
            timer = RepeatingTimer(interval: 2) { [weak self] in self?.render() }
        }
    }

    /// Stops refreshing for `item`, dropping the page; show() builds it again.
    func stop(_ item: EditorItem) {
        guard self.item == nil || self.item === item else { return }
        timer?.invalidate()
        timer = nil
        host.subviews.forEach { $0.removeFromSuperview() }
        content = nil
        options = nil
    }

    /// The panel options the bar would use for this item, read by the real parser.
    private static func options(of item: EditorItem) -> NetworkPanelOptions? {
        guard let data = JSONValue.array([item.json]).pretty().data(using: .utf8),
              let definition = data.barItemDefinitions()?.first,
              case var .network(options) = definition.type else { return nil }
        if options.panel.closeSide == nil { options.panel.closeSide = definition.align == .left ? .left : .right }
        return options.panel
    }

    private func rebuild(_ options: NetworkPanelOptions) {
        host.subviews.forEach { $0.removeFromSuperview() }
        let barWidth = TouchBarController.shared.basicView?.view.frame.width ?? 0
        host.frame = NSRect(x: 0, y: 0, width: barWidth > 0 ? barWidth : 1004, height: ItemStyle.barHeight)
        host.appearance = NSAppearance(named: .darkAqua)
        let content = NetworkPanelContent(options: options) {}
        content.view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(content.view)
        NSLayoutConstraint.activate([
            content.view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            content.view.topAnchor.constraint(equalTo: host.topAnchor),
        ])
        self.content = content
    }

    private func render() {
        guard let content = content else { return }
        host.layoutSubtreeIfNeeded()
        content.refresh()
        host.layoutSubtreeIfNeeded()
        image = ItemSnapshotModel.snapshot(of: host)
    }
}
