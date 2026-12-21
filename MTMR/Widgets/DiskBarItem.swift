//
//  DiskBarItem.swift
//  Stripe
//
//  Free disk space, a readout to sit beside the CPU. Turns orange under 10%
//  free and red under 5%. A tap opens Storage settings.
//
//    { "type": "disk" }
//    { "type": "disk", "show": "used", "path": "/Volumes/Backup", "refreshInterval": 60 }
//
//  "show": "free" (default) or "used". "path": any folder on the disk to
//  measure (the startup disk by default). Sizes count as Finder does (1 GB =
//  1,000,000,000 bytes), and free space includes what macOS can purge.
//

import AppKit

final class DiskBarItem: CustomButtonTouchBarItem, TearDownable {
    enum Show: String { case free, used }

    private let path: String
    private let show: Show
    private var timer: Timer?
    private let queue = DispatchQueue(label: "com.ilfforever.stripe.disk", qos: .utility)

    init(identifier: NSTouchBarItem.Identifier, path: String, show: Show, refreshInterval: TimeInterval) {
        self.path = (path as NSString).expandingTildeInPath
        self.show = show
        super.init(identifier: identifier, title: "")
        hideUntilFirstTitle()
        if theme.stripeWidgets { isBordered = false } // a readout on the bar, like the CPU
        actions.append(ItemAction(trigger: .singleTap) {
            if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") { NSWorkspace.shared.open(url) }
        })
        let timer = Timer(timeInterval: max(refreshInterval, 5), repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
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
        queue.async { [weak self] in
            let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                           .volumeAvailableCapacityKey, .volumeTotalCapacityKey])
            let total = Double(values?.volumeTotalCapacity ?? 0)
            let free = Double(values?.volumeAvailableCapacityForImportantUsage
                ?? values?.volumeAvailableCapacity.map(Int64.init) ?? 0)
            DispatchQueue.main.async { self?.display(free: free, total: total) }
        }
    }

    private func display(free: Double, total: Double) {
        guard total > 0 else {
            title = "—"
            return
        }
        let freeShare = free / total
        let bytes = show == .free ? free : total - free
        let readouts = theme.readouts
        let color: NSColor = freeShare < 0.05 ? readouts.critical : freeShare < 0.1 ? readouts.low : .white
        let (figure, unit) = DiskBarItem.size(bytes)
        guard theme.stripeWidgets else {
            title = "\(figure) \(unit) \(show.rawValue)"
            return
        }
        if style.symbol == nil {
            image = NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "Disk")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [color == .white ? StripeReadout.dim : color])))
        }
        let text = NSMutableAttributedString(attributedString: StripeReadout.figure(figure, color: color))
        text.append(StripeReadout.gap(3))
        text.append(StripeReadout.stacked(StripeReadout.small(unit), StripeReadout.small(show.rawValue)))
        attributedTitle = text
    }

    /// "212" and "GB": whole gigabytes, a decimal under 10, and terabytes from 1000 GB.
    static func size(_ bytes: Double) -> (String, String) {
        let gigabytes = bytes / 1_000_000_000
        if gigabytes >= 1000 { return (String(format: "%.1f", gigabytes / 1000), "TB") }
        if gigabytes >= 10 { return (String(format: "%.0f", gigabytes), "GB") }
        return (String(format: "%.1f", gigabytes), "GB")
    }
}
