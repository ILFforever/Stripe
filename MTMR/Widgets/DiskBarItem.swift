//
//  DiskBarItem.swift
//  Stripe
//
//  Free disk space, a readout to sit beside the CPU. Turns orange under 10%
//  free and red under 5%. A tap opens a panel with every mounted volume.
//
//    { "type": "disk" }
//    { "type": "disk", "design": "ring", "show": "used", "path": "/Volumes/Backup", "refreshInterval": 60 }
//
//  "design": "bar" (default) or "ring": the key's look (see the Design canvas,
//  "Disk space designs"). Bar: the figure over a thin bar of how full the disk
//  is. Ring: a ring that fills as the disk fills, the figure beside it.
//  "show": "free" (default) or "used". "path": any folder on the disk to
//  measure (the startup disk by default). Sizes count as Finder does (1 GB =
//  1,000,000,000 bytes), and free space includes what macOS can purge.
//
//  The panel has a tile per volume (name, "148 GB free of 494", a meter), an
//  Eject tile for each removable or ejectable one, and Storage settings.
//

import AppKit

final class DiskBarItem: CustomButtonTouchBarItem, TearDownable {
    enum Show: String { case free, used }

    /// The look of the key (Design canvas, "Disk space designs").
    enum Design: String, CaseIterable {
        /// B: the figure over a thin capacity bar.
        case bar
        /// C: a ring that fills as the disk fills, the figure beside it.
        case ring
    }

    /// One mounted volume's sizes.
    struct Volume {
        var url: URL
        var name: String
        var free: Double
        var total: Double
        var ejectable: Bool
    }

    private let path: String
    private let show: Show
    private let design: Design
    private let closeSide: Align
    private var timer: RepeatingTimer?
    /// What the key last drew, so a reading that hasn't changed doesn't redraw it.
    private var drawn = ""
    private static let queue = DispatchQueue(label: "com.ilfforever.stripe.disk", qos: .utility)

    init(identifier: NSTouchBarItem.Identifier, path: String, show: Show, design: Design = .bar,
         refreshInterval: TimeInterval, closeSide: Align = .right) {
        self.path = (path as NSString).expandingTildeInPath
        self.show = show
        self.design = design
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        hideUntilFirstTitle()
        if theme.stripeWidgets { isBordered = false } // a readout on the bar, like the CPU
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.openPanel() })
        timer = RepeatingTimer(interval: max(refreshInterval, 5)) { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        timer?.invalidate()
        timer = nil
    }

    /// Reads the volume off the main thread (a slow or sleeping disk can take a moment).
    private func refresh() {
        let url = URL(fileURLWithPath: path)
        DiskBarItem.queue.async { [weak self] in
            let sizes = DiskBarItem.sizes(of: url)
            DispatchQueue.main.async { self?.display(free: sizes.free, total: sizes.total) }
        }
    }

    private static func sizes(of url: URL) -> (free: Double, total: Double) {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                       .volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        let total = Double(values?.volumeTotalCapacity ?? 0)
        // Important usage counts purgeable space; it reads 0 on some external disks.
        let important = values?.volumeAvailableCapacityForImportantUsage ?? 0
        let free = Double(important > 0 ? important : Int64(values?.volumeAvailableCapacity ?? 0))
        return (free, total)
    }

    /// White, orange under 10% free, red under 5%.
    private func color(freeShare: Double) -> NSColor {
        let readouts = theme.readouts
        return freeShare < 0.05 ? readouts.critical : freeShare < 0.1 ? readouts.low : .white
    }

    private func display(free: Double, total: Double) {
        guard total > 0 else {
            drawn = ""
            title = "—"
            return
        }
        let freeShare = free / total
        let bytes = show == .free ? free : total - free
        let color = self.color(freeShare: freeShare)
        let (figure, unit) = DiskBarItem.size(bytes)
        guard theme.stripeWidgets else {
            title = "\(figure) \(unit) \(show.rawValue)"
            return
        }
        let used = CGFloat(min(max(1 - freeShare, 0), 1))
        // Redraw only when what shows changes (the fill to the nearest percent).
        let key = "\(figure) \(unit) \(Int(used * 100)) \(color)"
        guard key != drawn else { return }
        drawn = key
        switch design {
        case .bar:
            attributedTitle = DiskBarItem.barKey(figure: figure, unit: "\(unit) \(show.rawValue)", used: used, color: color)
        case .ring:
            let text = NSMutableAttributedString(attributedString: DiskBarItem.ring(used: used, color: color))
            text.append(StripeReadout.gap(6))
            text.append(StripeReadout.figure(figure, color: color))
            text.append(NSAttributedString(string: " " + unit, attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: StripeReadout.dim,
            ]))
            attributedTitle = text
        }
    }

    /// "148 GB free" (the unit smaller and gray) over a thin bar filled to `used`.
    private static func barKey(figure: String, unit: String, used: CGFloat, color: NSColor) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: StripeReadout.figure(figure, color: color))
        text.append(NSAttributedString(string: " " + unit, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: StripeReadout.dim,
        ]))
        let textSize = text.size()
        // The line's descender space (no figure or "GB free" letter uses it) doubles as the gap.
        let barHeight: CGFloat = 3, gap: CGFloat = -1
        let size = NSSize(width: ceil(max(textSize.width, 48)), height: ceil(textSize.height) + gap + barHeight)
        let image = NSImage(size: size, flipped: true) { _ in
            text.draw(at: .zero)
            let track = NSRect(x: 0, y: size.height - barHeight, width: size.width, height: barHeight)
            NSColor(white: 1, alpha: 0.22).setFill()
            NSBezierPath(roundedRect: track, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
            if used > 0 {
                var fill = track
                fill.size.width = max(barHeight, track.width * used)
                color.setFill()
                NSBezierPath(roundedRect: fill, xRadius: barHeight / 2, yRadius: barHeight / 2).fill()
            }
            return true
        }
        return StripeReadout.attachment(image, size: size)
    }

    /// A small ring filled clockwise from the top to `used`, on a dim track.
    private static func ring(used: CGFloat, color: NSColor) -> NSAttributedString {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            let center = NSPoint(x: 8, y: 8), radius: CGFloat = 6.5
            let track = NSBezierPath(ovalIn: NSRect(x: 8 - radius, y: 8 - radius, width: radius * 2, height: radius * 2))
            track.lineWidth = 2.2
            NSColor(white: 1, alpha: 0.22).setStroke()
            track.stroke()
            guard used > 0 else { return true }
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * max(used, 0.03), clockwise: true)
            arc.lineWidth = 2.2
            arc.lineCapStyle = .round
            color.setStroke()
            arc.stroke()
            return true
        }
        return StripeReadout.attachment(image, size: size)
    }

    /// "212" and "GB": whole gigabytes, a decimal under 10, and terabytes from 1000 GB.
    static func size(_ bytes: Double) -> (String, String) {
        let gigabytes = bytes / 1_000_000_000
        if gigabytes >= 1000 { return (String(format: "%.1f", gigabytes / 1000), "TB") }
        if gigabytes >= 10 { return (String(format: "%.0f", gigabytes), "GB") }
        return (String(format: "%.1f", gigabytes), "GB")
    }

    // MARK: The panel

    /// The mounted volumes people see in Finder, the startup disk first.
    static func volumes() -> [Volume] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsBrowsableKey, .volumeIsEjectableKey,
                                      .volumeIsRemovableKey, .volumeIsRootFileSystemKey, .volumeTotalCapacityKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var list: [(volume: Volume, root: Bool)] = []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.volumeIsBrowsable != false else { continue }
            let sizes = sizes(of: url)
            guard sizes.total > 0 else { continue }
            let root = values.volumeIsRootFileSystem == true || url.path == "/"
            let ejectable = !root && (values.volumeIsEjectable == true || values.volumeIsRemovable == true)
            list.append((Volume(url: url, name: values.volumeLocalizedName ?? url.lastPathComponent,
                                free: sizes.free, total: sizes.total, ejectable: ejectable), root))
        }
        return list.sorted { $0.root != $1.root ? $0.root : $0.volume.name.localizedStandardCompare($1.volume.name) == .orderedAscending }
            .map(\.volume)
    }

    /// "148 GB free of 494" ("800 GB free of 2.0 TB" when the units differ), colored by how full it is.
    private func tileValue(_ volume: Volume) -> NSAttributedString {
        let (figure, unit) = DiskBarItem.size(volume.free)
        let (totalFigure, totalUnit) = DiskBarItem.size(volume.total)
        let totalText = totalUnit == unit ? totalFigure : "\(totalFigure) \(totalUnit)"
        return ChoiceBar.value(figure, unit: "\(unit) free of \(totalText)", color: color(freeShare: volume.free / volume.total))
    }

    /// Every volume, read afresh, then the panel.
    private func openPanel() {
        DiskBarItem.queue.async { [weak self] in
            let volumes = DiskBarItem.volumes()
            DispatchQueue.main.async { self?.showPanel(volumes) }
        }
    }

    private func showPanel(_ volumes: [Volume]) {
        var choices: [ChoiceBar.Choice] = volumes.map { volume in
            let freeShare = volume.free / volume.total
            let meter = PanelMeter(fraction: CGFloat(min(max(1 - freeShare, 0), 1)), color: color(freeShare: freeShare))
            meter.widthAnchor.constraint(equalToConstant: 44).isActive = true
            return ChoiceBar.Choice(caption: volume.name, value: tileValue(volume), accessory: meter)
        }
        for volume in volumes where volume.ejectable {
            let name = volume.name.count > 16 ? String(volume.name.prefix(15)) + "…" : volume.name
            choices.append(ChoiceBar.Choice(caption: "", value: ChoiceBar.control("eject.fill", "Eject \(name)")) {
                DiskBarItem.eject(volume.url)
            })
        }
        choices.append(ChoiceBar.Choice(caption: "", value: ChoiceBar.control("gearshape", "Storage")) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") { NSWorkspace.shared.open(url) }
        })
        ChoiceBar(choices: choices, closeSide: closeSide).open()
    }

    /// Unmounts and ejects off the main thread (it waits for the disk); beeps if something holds it open.
    private static func eject(_ url: URL) {
        queue.async {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            } catch {
                DispatchQueue.main.async { NSSound.beep() }
            }
        }
    }
}
