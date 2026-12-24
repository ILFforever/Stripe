//
//  NetworkPanel.swift
//  Stripe
//
//  Holding the network item opens this across the whole bar, like the Battery Overview:
//
//    ╭──────────────────────────────────────────────────────────────────────────────╮
//    │ ‹ │ [SIGNAL · GOOD] [LAST 10 MIN · DOWN UP] [SPEED · MB/S] [TODAY ] [TOP APPS] │
//    │   │ [▂▄▆█ −45 dBm ] [╱╲__╱╲╱╲___╱╲________] [↓ 4.2 ↑ 0.3 ] [6.8 GB] [◉ 3.8 MB] │
//    ╰──────────────────────────────────────────────────────────────────────────────╯
//
//  Ping and link tiles are there to be turned on. The graph draws speeds or the
//  signal, with a red band wherever the Mac was offline. The graph gives up room
//  first when space is short, then tiles drop out: top apps, link, ping, today, speed.
//  Offline, the speed tile counts how long, and a button in place of the apps
//  restarts Wi-Fi. On a cable the signal tile shows the cable's speed.
//
//  Configured on the network item (NetworkPanelOptions): "panelTiles",
//  "panelGraphShows", "panelGraphMinutes" and "panelCloseSide". Settings previews
//  the same NetworkPanelContent. Data comes from NetworkStats.swift.
//

import Cocoa

struct NetworkPanelOptions: Equatable {
    enum Tile: String, CaseIterable {
        case signal, graph, speed, ping, link, today, apps
    }

    enum Graph: String {
        case speed, signal
    }

    static let defaultTiles: Set<Tile> = [.signal, .graph, .speed, .today, .apps]

    var tiles = NetworkPanelOptions.defaultTiles
    var graphShows = Graph.speed
    var graphMinutes = 10
    /// Nil: the network item's side of the bar.
    var closeSide: Align?

    var graphCaption: String { graphMinutes == 60 ? "LAST HOUR" : "LAST \(graphMinutes) MIN" }
}

/// The page's views and how they're filled in; used on the bar and for the preview in Settings.
final class NetworkPanelContent {
    let options: NetworkPanelOptions
    private(set) var view: NSView!

    private let stats = NetworkStats.shared
    private let use = NetworkStats.shared.use()
    private let traffic = AppTraffic()
    private static let samplingQueue = DispatchQueue(label: "com.ilfforever.stripe.appTraffic", qos: .utility)
    private var isSampling = false
    private var hasBaseline = false
    private var isPinging = false
    private var pings: PingTimes?
    private var lastPing = Date.distantPast

    private var tiles: [NetworkPanelOptions.Tile: PanelTile] = [:]
    private var captions: [NetworkPanelOptions.Tile: NSTextField] = [:]
    private var values: [NetworkPanelOptions.Tile: NSTextField] = [:]
    private let bars = SignalBarsView()
    private let graph = NetworkGraphView()
    private var graphWidth: NSLayoutConstraint?
    private let appsRow = NSStackView()
    private var shownApps: [String]?
    private var usage: [AppTraffic.Usage]?
    private let restart = PanelActionButton(symbol: "arrow.clockwise", title: "Restart Wi-Fi", tint: NSColor(white: 1, alpha: 0.22)) {
        NetworkStats.restartWiFi()
    }
    private let turnOn = PanelActionButton(symbol: "wifi", title: "Turn On Wi-Fi", tint: NSColor(white: 1, alpha: 0.22)) {
        NetworkStats.restartWiFi()
    }
    private let spacer = PanelSpacer()
    private weak var row: NSStackView?

    private static let widths: [NetworkPanelOptions.Tile: CGFloat] = [.signal: 146, .speed: 138, .ping: 124, .link: 138, .today: 90]
    private static let graphPreferred: CGFloat = 297
    private static let graphMinimum: CGFloat = 140
    /// Room for one app.
    private static let appsMinimum: CGFloat = 132
    private static let maxApps = 4

    init(options: NetworkPanelOptions, onClose: @escaping () -> Void) {
        self.options = options
        appsRow.orientation = .horizontal
        appsRow.spacing = 8
        graph.shows = options.graphShows
        graph.span = TimeInterval(options.graphMinutes) * 60
        graph.heightAnchor.constraint(equalToConstant: 15).isActive = true
        graph.setAccessibilityElement(true)
        graph.setAccessibilityRole(.image)
        graph.setAccessibilityLabel(options.graphShows == .signal ? "Wi-Fi signal, \(options.graphCaption.lowercased())"
            : "Download and upload speed, \(options.graphCaption.lowercased())")

        var views: [NSView] = []
        for tile in NetworkPanelOptions.Tile.allCases where options.tiles.contains(tile) {
            let caption = PanelTile.caption(), value = PanelTile.value()
            captions[tile] = caption
            values[tile] = value
            let view: PanelTile
            switch tile {
            case .signal:
                let content = NSStackView(views: [bars, value])
                content.orientation = .horizontal
                content.spacing = 6
                view = PanelTile(caption: caption, content: content, width: NetworkPanelContent.widths[tile])
            case .graph:
                view = PanelTile(caption: caption, content: graph, stretches: true, compressible: true)
                // The tile's stack leads with its content; the graph fills the tile.
                graph.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -2 * PanelTile.padding).isActive = true
                graphWidth = view.widthAnchor.constraint(equalToConstant: NetworkPanelContent.graphPreferred)
                graphWidth?.priority = .init(900)
            case .apps:
                caption.stringValue = "TOP APPS · PER SECOND"
                view = PanelTile(caption: caption, content: appsRow, stretches: true)
            case .speed, .ping, .link, .today:
                view = PanelTile(caption: caption, content: value, width: NetworkPanelContent.widths[tile])
            }
            tiles[tile] = view
            views.append(view)
        }
        for button in [restart, turnOn] {
            button.isHidden = true
            button.setContentHuggingPriority(.init(1), for: .horizontal)
            views.append(button)
        }
        views.append(spacer)

        let stack = PanelRow(views, back: options.closeSide ?? .right, backGap: 4, onClose: onClose)
        row = stack
        let slab = PanelSlab(content: stack)
        slab.onLayout = { [weak self] in self?.fitTiles() }
        view = slab
        if options.tiles.contains(.apps) { sampleApps() } // baseline; figures appear from the next refresh
    }

    // MARK: Fitting

    private var isOffline: Bool { stats.connection == .offline }

    /// Widths for a row this wide: the graph's (nil without one), and the tiles left out.
    static func fit(_ tiles: Set<NetworkPanelOptions.Tile>, button: Bool,
                    in width: CGFloat) -> (graph: CGFloat?, dropped: Set<NetworkPanelOptions.Tile>) {
        // Insets, chevron, its gap, divider.
        let room = width - 8 - 34 - 4 - 1
        var kept = tiles
        if button { kept.remove(.apps) }
        /// What's left for the graph.
        func left() -> CGFloat {
            var used = kept.reduce(CGFloat(0)) { $0 + (widths[$1] ?? 0) + 6 }
            if button || kept.contains(.apps) { used += appsMinimum + (button ? 6 : 0) }
            return room - used
        }
        for tile in [NetworkPanelOptions.Tile.apps, .link, .ping, .today, .speed]
        where kept.contains(tile) && left() < (kept.contains(.graph) ? graphMinimum : 0) {
            kept.remove(tile)
        }
        let graph = kept.contains(.graph)
            ? max(graphMinimum, button || kept.contains(.apps) ? min(left(), graphPreferred) : left()) : nil
        return (graph, tiles.subtracting(kept))
    }

    /// Only changes what needs changing, since each change lays the page out again.
    private func fitTiles() {
        guard let row = row, row.frame.width > 0 else { return }
        let offline = isOffline
        let (width, dropped) = NetworkPanelContent.fit(options.tiles, button: offline, in: row.frame.width)
        func hide(_ view: NSView, _ hidden: Bool) {
            if view.isHidden != hidden { view.isHidden = hidden }
        }
        for (tile, view) in tiles { hide(view, dropped.contains(tile)) }
        hide(restart, !offline || !stats.wifi.isOn)
        hide(turnOn, !offline || stats.wifi.isOn)
        let showsApps = options.tiles.contains(.apps) && !dropped.contains(.apps)
        // The bar only gives a page its full width if something in it stretches: the apps or the
        // button beside a graph of a set width, else the graph itself.
        if let width = width, let constraint = graphWidth {
            if abs(constraint.constant - width) > 0.5 { constraint.constant = width }
            if constraint.isActive != (showsApps || offline) { constraint.isActive = showsApps || offline }
        }
        // Something else takes the spare room: the graph, the apps or the button.
        hide(spacer, width != nil || offline || showsApps)
    }

    // MARK: Filling in

    func refresh() {
        stats.readWiFi { [weak self] in self?.show() }
        show()
        if options.tiles.contains(.apps), !isOffline { sampleApps() }
        if options.tiles.contains(.ping), !isOffline { ping() }
    }

    private func show() {
        showSignal()
        showGraph()
        showSpeed()
        showPing()
        showLink()
        let used = NetworkPanelContent.size(Double(stats.today))
        set(.today, "TODAY", [(used.value, true, nil), (" " + used.unit, false, nil)])
        showApps()
        fitTiles()
    }

    private func set(_ tile: NetworkPanelOptions.Tile, _ caption: String, _ parts: [(String, Bool, NSColor?)]) {
        captions[tile]?.stringValue = caption
        values[tile]?.attributedStringValue = PanelTile.text(parts)
    }

    /// A caption with colored words in it.
    private func setCaption(_ tile: NetworkPanelOptions.Tile, _ parts: [(String, NSColor?)]) {
        let text = NSMutableAttributedString()
        for (string, color) in parts {
            text.append(NSAttributedString(string: string, attributes: [
                .font: PanelTile.captionFont, .foregroundColor: color ?? Theme.current.chrome.captionText]))
        }
        captions[tile]?.attributedStringValue = text
    }

    private func showSignal() {
        let wifi = stats.wifi
        bars.isHidden = stats.connection == .wired
        switch stats.connection {
        case .offline:
            bars.level = nil
            set(.signal, wifi.isOn ? "SIGNAL" : "WI-FI", [(wifi.isOn ? "Offline" : "Turned off", true, Accent.red)])
        case .wired:
            let speed = stats.wiredSpeed.map(Double.init)
            let figure: [(String, Bool, NSColor?)] = speed.map {
                $0 >= 1e9 ? [(String(format: "%g", $0 / 1e9), true, nil), (" Gbps", false, nil)]
                    : [(String(format: "%.0f", $0 / 1e6), true, nil), (" Mbps", false, nil)]
            } ?? [("Connected", true, nil)]
            set(.signal, "", figure)
            setCaption(.signal, [("ETHERNET · ", nil), ("CONNECTED", Accent.green)])
        case .wifi:
            guard let dBm = wifi.dBm else {
                bars.level = nil
                return set(.signal, "SIGNAL", [("—", true, nil)])
            }
            let level = SignalLevel(dBm: dBm)
            bars.level = level
            set(.signal, "", [("−\(abs(dBm))", true, nil), (" dBm", false, nil)])
            setCaption(.signal, [("SIGNAL · ", nil), (level.name, level.color)])
        }
    }

    private func showGraph() {
        guard options.tiles.contains(.graph) else { return }
        graph.speeds = stats.speeds
        graph.signals = stats.signals
        graph.outages = stats.outages
        graph.needsDisplay = true
        var caption: [(String, NSColor?)] = [(options.graphCaption + " · ", nil)]
        caption += options.graphShows == .signal ? [("SIGNAL", Accent.green)] : [("DOWN ", Accent.green), ("UP", Accent.cyan)]
        let start = Date(timeIntervalSinceNow: -graph.span)
        let drops = stats.outages.filter { ($0.end ?? Date()) > start }.count
        if drops > 0 { caption += [(" · ", nil), (drops == 1 ? "1 DROP" : "\(drops) DROPS", Accent.red)] }
        setCaption(.graph, caption)
    }

    private func showSpeed() {
        if isOffline {
            let seconds = Int(Date().timeIntervalSince(stats.offlineSince ?? Date()))
            return set(.speed, "OFFLINE FOR", [(seconds >= 3600 ? "\(seconds / 3600)h \(seconds / 60 % 60)m"
                : String(format: "%d:%02d", seconds / 60, seconds % 60), true, nil)])
        }
        guard let last = stats.speeds.last, Date().timeIntervalSince(last.time) < 5 else {
            return set(.speed, "SPEED", [("—", true, nil)])
        }
        let speed = NetworkPanelContent.speeds(down: last.down, up: last.up)
        set(.speed, "SPEED · \(speed.unit)", [("↓ ", true, Accent.green), (speed.down, true, nil),
                                              ("  ↑ ", true, Accent.cyan), (speed.up, true, nil)])
    }

    private func showPing() {
        guard !isOffline, let pings = pings else {
            return set(.ping, "PING", [("—", true, nil)])
        }
        func text(_ ms: Double) -> String { ms < 1 ? "<1" : String(format: "%.0f", ms) }
        guard let internet = pings.internet else {
            return set(.ping, "PING" + (pings.router.map { " · ROUTER \(text($0)) MS" } ?? ""), [("No reply", true, Accent.orange)])
        }
        set(.ping, "PING" + (pings.router.map { " · ROUTER \(text($0)) MS" } ?? ""),
            [(text(internet), true, internet >= 100 ? Accent.orange : nil), (" ms", false, nil)])
    }

    private func showLink() {
        let wifi = stats.wifi
        guard wifi.dBm != nil, wifi.rate > 0 else {
            return set(.link, stats.connection == .wired ? "WI-FI LINK" : "LINK", [("—", true, nil)])
        }
        let details = [wifi.band, wifi.channel.map { "CH \($0)" }].compactMap { $0 }
        set(.link, (["LINK"] + details).joined(separator: " · "), [(String(format: "%.0f", wifi.rate), true, nil), (" Mbps", false, nil)])
    }

    private func ping() {
        guard !isPinging, Date().timeIntervalSince(lastPing) > 3.5 else { return }
        isPinging = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let pings = PingTimes.measure()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isPinging = false
                self.lastPing = Date()
                self.pings = pings
                self.showPing()
            }
        }
    }

    private func sampleApps() {
        guard !isSampling else { return }
        isSampling = true
        let traffic = self.traffic
        NetworkPanelContent.samplingQueue.async { [weak self] in
            let usage = traffic.sample(limit: NetworkPanelContent.maxApps)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isSampling = false
                // The first sample is only the baseline.
                guard self.hasBaseline else { return self.hasBaseline = true }
                self.usage = usage
                self.showApps()
            }
        }
    }

    private func showApps() {
        guard let tile = tiles[.apps] else { return }
        let entries = usage ?? []
        // As many as fit, busiest first: what the row leaves the tile.
        let limit = (tile.frame.width > 0 ? tile.frame.width : NetworkPanelContent.appsMinimum) - 2 * PanelTile.padding
        let summary = entries.map { "\($0.name) \(NetworkPanelContent.sizeText($0.speed))" } + ["\(Int(limit)) \(usage == nil)"]
        guard summary != shownApps else { return }
        shownApps = summary
        for view in appsRow.arrangedSubviews {
            appsRow.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        guard !entries.isEmpty else {
            let label = PanelTile.value()
            label.attributedStringValue = PanelTile.text([(usage == nil ? "Measuring…" : "No app traffic", false)])
            return appsRow.addArrangedSubview(label)
        }
        var room = limit
        for app in entries {
            let entry = PanelTile.appEntry(icon: app.icon, name: app.name, figure: NetworkPanelContent.sizeText(app.speed))
            let width = entry.fittingSize.width + (appsRow.arrangedSubviews.isEmpty ? 0 : appsRow.spacing)
            guard width <= room || appsRow.arrangedSubviews.isEmpty else { break }
            room -= width
            appsRow.addArrangedSubview(entry)
        }
    }

    // MARK: Figures

    /// Both speeds in the one unit that suits the faster: "4.2" and "0.3" in "MB/S".
    static func speeds(down: Double, up: Double) -> (down: String, up: String, unit: String) {
        let steps: [(String, Double)] = [("KB/S", 1024), ("MB/S", 1_048_576), ("GB/S", 1_073_741_824)]
        let most = max(down, up)
        let step = steps.first { most / $0.1 < 999.5 } ?? steps[2]
        func text(_ value: Double) -> String {
            let scaled = value / step.1
            return String(format: scaled >= 99.95 ? "%.0f" : "%.1f", scaled)
        }
        return (text(down), text(up), step.0)
    }

    /// "3.8" and "MB".
    static func size(_ bytes: Double) -> (value: String, unit: String) {
        let steps: [(String, Double)] = [("KB", 1024), ("MB", 1_048_576), ("GB", 1_073_741_824), ("TB", 1_099_511_627_776)]
        let step = steps.first { bytes / $0.1 < 999.5 } ?? steps[3]
        let scaled = bytes / step.1
        return (String(format: scaled >= 9.95 || step.0 == "KB" ? "%.0f" : "%.1f", scaled), step.0)
    }

    private static func sizeText(_ bytes: Double) -> String {
        let size = NetworkPanelContent.size(max(bytes, 1024))
        return "\(size.value) \(size.unit)"
    }
}

/// Shows the page on the bar in place of the main bar, and keeps it up to date.
final class NetworkPanel: BarPanel {
    static let shared = NetworkPanel()

    private var content: NetworkPanelContent?

    private init() { super.init(name: "networkPanel") }

    func open(options: NetworkPanelOptions = NetworkPanelOptions()) {
        guard !isOpen else { return }
        let content = NetworkPanelContent(options: options) { [weak self] in self?.close() }
        self.content = content
        content.refresh()
        present(content.view, refreshingEvery: 2, tolerance: 0.3)
    }

    override func refresh() { content?.refresh() }
    override func closed() { content = nil }
}

/// Four bars, as many lit as the signal has.
final class SignalBarsView: NSView {
    /// Nil: no signal.
    var level: SignalLevel? {
        didSet { if level != oldValue { needsDisplay = true } }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 17, height: 12) }

    override func draw(_: NSRect) {
        for index in 0 ..< 4 {
            let lit = index < level?.rawValue ?? 0
            (lit ? level?.color ?? .white : Theme.current.chrome.track).setFill()
            NSBezierPath(roundedRect: NSRect(x: CGFloat(index) * 4.5, y: 0, width: 3, height: CGFloat(3 * (index + 1))),
                         xRadius: 1, yRadius: 1).fill()
        }
    }
}

/// Speeds, or the signal, as lines over the last minutes, on red bands where the Mac was offline.
final class NetworkGraphView: NSView {
    var shows = NetworkPanelOptions.Graph.speed
    var span: TimeInterval = 600
    var speeds: [NetworkStats.Speed] = []
    var signals: [NetworkStats.Signal] = []
    var outages: [NetworkStats.Outage] = []

    /// The scale never goes below this, so an idle network's murmur stays near the bottom.
    private static let leastScale: Double = 100 * 1024

    override func draw(_: NSRect) {
        NSColor(white: 1, alpha: 0.12).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()

        let count = max(Int(bounds.width / 2.5), 2)
        let step = span / Double(count - 1)
        // Slots line up with the clock, so the line slides along rather than wobbling.
        let end = (Date().timeIntervalSince1970 / step).rounded(.down) * step
        let start = end - span

        Accent.red.withAlphaComponent(0.28).setFill()
        for outage in outages {
            let from = max((outage.start.timeIntervalSince1970 - start) / span, 0)
            let to = min(((outage.end ?? Date()).timeIntervalSince1970 - start) / span, 1)
            guard to > 0, from < 1 else { continue }
            // At least wide enough to see.
            let width = max(bounds.width * CGFloat(to - from), 2)
            NSRect(x: min(bounds.width * CGFloat(from), bounds.width - width), y: 0, width: width, height: bounds.height).fill()
        }

        if shows == .signal {
            let values = NetworkGraphView.averages(signals.map { ($0.time.timeIntervalSince1970, Double($0.dBm)) },
                                                   from: start, step: step, count: count, holding: 30)
            stroke(values.map { $0.map { ($0 + 90) / 60 } }, Accent.green)
        } else {
            let down = NetworkGraphView.averages(speeds.map { ($0.time.timeIntervalSince1970, $0.down) },
                                                 from: start, step: step, count: count, holding: 5)
            let up = NetworkGraphView.averages(speeds.map { ($0.time.timeIntervalSince1970, $0.up) },
                                               from: start, step: step, count: count, holding: 5)
            let top = max((down + up).compactMap { $0 }.max() ?? 0, NetworkGraphView.leastScale)
            stroke(down.map { $0.map { $0 / top } }, Accent.green)
            stroke(up.map { $0.map { $0 / top } }, Accent.cyan)
        }
    }

    /// The average in each slot ending at `from`, `from + step`…; an empty one repeats the last
    /// sample while that's at most `holding` seconds old, and is nil after that.
    static func averages(_ samples: [(time: Double, value: Double)], from start: Double, step: Double, count: Int,
                         holding: Double) -> [Double?] {
        var result: [Double?] = []
        var index = samples.startIndex
        var latest: (time: Double, value: Double)?
        for slot in 0 ..< count {
            let end = start + Double(slot) * step
            var sum = 0.0, number = 0.0
            while index < samples.endIndex, samples[index].time <= end {
                latest = samples[index]
                if samples[index].time > end - step {
                    sum += samples[index].value
                    number += 1
                }
                index += 1
            }
            if number > 0 {
                result.append(sum / number)
            } else {
                result.append(latest.flatMap { end - $0.time <= holding ? $0.value : nil })
            }
        }
        return result
    }

    /// `values` from 0 to 1, breaking the line where there are none.
    private func stroke(_ values: [Double?], _ color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.lineJoinStyle = .round
        var drawing = false
        for (index, value) in values.enumerated() {
            guard let value = value else { drawing = false; continue }
            let point = NSPoint(x: bounds.width * CGFloat(index) / CGFloat(values.count - 1),
                                y: 1.5 + (bounds.height - 2.5) * CGFloat(min(max(value, 0), 1)))
            drawing ? path.line(to: point) : path.move(to: point)
            drawing = true
        }
        color.setStroke()
        path.stroke()
    }
}
