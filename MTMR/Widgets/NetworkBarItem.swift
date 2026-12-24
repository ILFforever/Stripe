//
//  NetworkBarItem.swift
//  MTMR
//
//  Created by Anton Palgunov on 23/02/2019.
//  Copyright © 2019 Anton Palgunov. All rights reserved.
//
//  How fast the Mac is receiving and sending, on the interface its traffic goes
//  out on (PrimaryInterface).
//
//    { "type": "network", "flip": false, "units": "dynamic", "holdOpens": "details",
//      "panelTiles": ["signal", "graph", "speed", "today", "apps"],
//      "panelGraphShows": "speed", "panelGraphMinutes": 10, "panelCloseSide": "left" }
//
//  "flip": up over down. "units": "B/s", "KB/s", "MB/s", "GB/s", or whichever fits.
//  Holding opens the network page across the bar (NetworkPanel.swift), Network
//  settings ("holdOpens": "settings"), or nothing ("nothing").
//

import AppKit

struct NetworkOptions {
    enum HoldAction: String {
        case details, settings, nothing
    }

    var flip = false
    var units = "dynamic"
    var holdAction = HoldAction.details
    var panel = NetworkPanelOptions()
}

class NetworkBarItem: CustomButtonTouchBarItem, TearDownable {
    override class var spokenName: String? { "Network" }
    override var spokenReading: String? {
        super.spokenReading?.replacingOccurrences(of: "↓", with: "down ").replacingOccurrences(of: "↑", with: "up ")
    }

    private var bandwidthProcess: Process?
    private var dataObserver: NSObjectProtocol?
    private var activityObserver: NSObjectProtocol?
    private let interface = PrimaryInterface()

    func tearDown() {
        activityObserver.map(NotificationCenter.default.removeObserver)
        activityObserver = nil
        interface.stop()
        stats = nil
        stopMonitoringProcess()
    }

    static let identifier = "com.toxblh.mtmr.network"
    
    private let flip: Bool
    private let units: String
    /// What holding opens, for the debug hook to open the same thing.
    let panelOptions: NetworkPanelOptions
    /// Keeps the page's history recording while this item is on the bar.
    private var stats: NetworkStats.Use?

    init(identifier: NSTouchBarItem.Identifier, options: NetworkOptions) {
        flip = options.flip
        units = options.units
        panelOptions = options.panel
        super.init(identifier: identifier, title: "")
        hideUntilFirstTitle()
        // Wide enough for any reading, so the key keeps its size as speeds change.
        minimumTitleWidth = ceil(NSAttributedString(string: "↑000.0 KB/s", attributes: [.font: NetworkBarItem.titleFont]).size().width
            + NetworkBarItem.arrowGap)
        switch options.holdAction {
        case .details:
            let panel = options.panel
            actions.append(ItemAction(trigger: .longTap) { NetworkPanel.shared.open(options: panel) })
            stats = NetworkStats.shared.use() // so the page's graph has something to show
        case .settings:
            actions.append(ItemAction(trigger: .longTap) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") { NSWorkspace.shared.open(url) }
            })
        case .nothing:
            break
        }
        restartMonitoringProcess()
        interface.onChange = { [weak self] in self?.restartMonitoringProcess() }
        activityObserver = NotificationCenter.default.addObserver(forName: BarActivity.didChange, object: nil, queue: .main) {
            [weak self] _ in self?.restartMonitoringProcess()
        }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// netstat reports the active interface's traffic every second. It's started afresh
    /// when that interface changes and on waking (its first report covers its own first
    /// second, so neither shows a false spike), and stopped while the displays sleep.
    /// It rather than the kernel's counters: those are rounded to 1 KB for other apps.
    private func restartMonitoringProcess() {
        stopMonitoringProcess()
        guard BarActivity.shared.isAwake else { return }
        guard let name = interface.name else { return show((down: 0, up: 0)) } // offline

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        process.arguments = ["-w1", "-I", name]
        let pipe = Pipe()
        process.standardOutput = pipe
        let output = pipe.fileHandleForReading
        dataObserver = NotificationCenter.default.addObserver(forName: .NSFileHandleDataAvailable, object: output, queue: nil) {
            [weak self] _ in
            let data = output.availableData
            guard let self = self, !data.isEmpty else { return } // netstat ended
            if let speeds = NetworkBarItem.speeds(in: String(decoding: data, as: UTF8.self)) {
                self.show(speeds)
                if self.stats != nil { NetworkStats.shared.record(down: Double(speeds.down), up: Double(speeds.up)) }
            }
            output.waitForDataInBackgroundAndNotify(forModes: [.common])
        }
        do {
            try process.run()
        } catch {
            print("network item: \(error)")
            return stopMonitoringProcess()
        }
        output.waitForDataInBackgroundAndNotify(forModes: [.common])
        bandwidthProcess = process
    }

    private func stopMonitoringProcess() {
        dataObserver.map(NotificationCenter.default.removeObserver)
        dataObserver = nil
        bandwidthProcess?.terminate()
        bandwidthProcess = nil
    }

    /// The last report in netstat's output, whose columns are "packets errs bytes
    /// packets errs bytes colls": in, then out. Nil for its headers.
    static func speeds(in output: String) -> (down: UInt64, up: UInt64)? {
        for line in output.split(separator: "\n").reversed() {
            let fields = line.split(separator: " ")
            if fields.count >= 6, let down = UInt64(fields[2]), let up = UInt64(fields[5]) { return (down, up) }
        }
        return nil
    }

    private func show(_ speeds: (down: UInt64, up: UInt64)) {
        setTitle(up: NetworkBarItem.readable(speeds.up, units: units), down: NetworkBarItem.readable(speeds.down, units: units))
    }

    /// "1.2 KB/s", in the unit given or, for "dynamic", the largest that fits.
    static func readable(_ speed: UInt64, units: String) -> String {
        let steps: [(unit: String, bytes: Double, decimals: Int)] = [
            ("B/s", 1, 0), ("KB/s", 1024, 1), ("MB/s", 1_048_576, 1), ("GB/s", 1_073_741_824, 2),
        ]
        let step = steps.first { $0.unit == units } ?? steps.last { Double(speed) >= $0.bytes } ?? steps[0]
        return String(format: "%.\(step.decimals)f ", Double(speed) / step.bytes) + step.unit
    }

    /// Stripe: cyan up, green down, and the units dimmed beside the figures.
    private var arrowColors: (up: NSColor, down: NSColor) {
        theme.stripeWidgets ? (Accent.cyan,
                               Accent.green)
            : (.systemBlue, .systemRed)
    }

    /// "1.2 KB/s" as the figure, with the unit dimmed in Stripe's design.
    private func speed(_ text: String, font: NSFont) -> NSAttributedString {
        guard theme.stripeWidgets, let space = text.lastIndex(of: " ") else {
            return NSAttributedString(string: text, attributes: [.font: font])
        }
        let result = NSMutableAttributedString(string: String(text[..<space]), attributes: [.font: font])
        result.append(NSAttributedString(string: String(text[space...]), attributes: [.font: font, .foregroundColor: StripeReadout.dim]))
        return result
    }

    /// "↑1.2 KB/s", the arrow in `color`.
    private func line(_ arrow: String, _ text: String, color: NSColor) -> NSAttributedString {
        let font = NetworkBarItem.titleFont
        let line = NSMutableAttributedString(string: arrow, attributes: [.foregroundColor: color, .font: font, .kern: NetworkBarItem.arrowGap])
        line.append(speed(text, font: font))
        return line
    }

    private static let titleFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    /// Space between an arrow and its speed.
    private static let arrowGap: CGFloat = 2

    private func setTitle(up: String, down: String) {
        let newTitle = NSMutableAttributedString()
        for (index, isUp) in [flip, !flip].enumerated() {
            newTitle.append(line((index == 0 ? "" : "\n") + (isUp ? "↑" : "↓"), isUp ? up : down,
                                 color: isUp ? arrowColors.up : arrowColors.down))
        }
        // Two 12pt lines leave 3pt above and below in the 30pt key; the button
        // cell centers the block (see CustomButtonCell.drawTitle).
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 12
        paragraph.maximumLineHeight = 12
        paragraph.alignment = .left
        newTitle.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: newTitle.length))
        attributedTitle = newTitle
    }
}
