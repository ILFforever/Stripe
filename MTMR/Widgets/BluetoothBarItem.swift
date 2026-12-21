//
//  BluetoothBarItem.swift
//  Stripe
//
//  Battery levels of connected Bluetooth devices (AirPods, mice, keyboards,
//  trackpads). The key shows the lowest one; a tap lists each device's level
//  across the bar (AirPods: left, right and case).
//
//    { "type": "bluetooth" }
//    { "type": "bluetooth", "showLowest": false, "refreshInterval": 300 }
//
//  "showLowest" (default true) shows the lowest device's icon and level on the
//  key; off, only a headphones icon. Levels turn orange at 20% and red at 10%.
//  "design" (Design canvas, "Bluetooth battery designs"):
//    "today" (default): the lowest device's icon and level; a tile per battery.
//    "rings": like the Batteries widget on iPhone, the lowest device's icon in a
//      ring filled to its level, the % beside it only when low; a ring tile per
//      battery (AirPods: left, right, case).
//    "row": every device as a small icon over a colored dot; a tile per device
//      (AirPods: "80 · 85 · case 40%").
//    "bars": each battery as a short vertical level bar, the lowest's % when
//      low; tiles lead with a bar.
//    "charging": like today, but a charging battery takes the key with a green
//      bolt, and its tile reads "· CHARGING" (where macOS reports charging).
//  They come from System Information (system_profiler), and for Apple's mice,
//  keyboards and trackpads also from IOKit, every "refreshInterval" seconds
//  (300 by default) and on each tap.
//

import AppKit
import IOKit

final class BluetoothBarItem: CustomButtonTouchBarItem, TearDownable {
    /// The look of the key and its panel (Design canvas, "Bluetooth battery designs").
    enum Design: String, CaseIterable {
        /// A: the lowest device's icon and level; a tile per battery.
        case today
        /// C: a ring around the device icon per battery, like the Batteries widget on iPhone.
        case rings
        /// E: every device as a small icon over a colored dot.
        case row
        /// F: each battery as a short vertical level bar.
        case bars
        /// G: like today, with a green bolt on a charging battery.
        case charging
    }

    private let showLowest: Bool
    private let design: Design
    private let closeSide: Align
    private var timer: RepeatingTimer?
    private var devices: [BluetoothBatteries.Device] = []

    init(identifier: NSTouchBarItem.Identifier, showLowest: Bool, design: Design = .today, refreshInterval: TimeInterval,
         closeSide: Align) {
        self.showLowest = showLowest
        self.design = design
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        // A readout on the bar, like the canvas's ring key.
        if design == .rings, theme.stripeWidgets { isBordered = false }
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.openList() })
        timer = RepeatingTimer(interval: max(refreshInterval, 30)) { [weak self] in self?.reload() }
        show()
        reload()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        timer?.invalidate()
        timer = nil
    }

    override var style: ItemStyle {
        didSet { show() }
    }

    private func reload(then done: (() -> Void)? = nil) {
        BluetoothBatteries.read { [weak self] devices in
            self?.devices = devices
            self?.show()
            done?()
        }
    }

    private func show() {
        let lowest = devices.min { $0.lowest < $1.lowest }
        guard showLowest, let device = lowest else {
            if style.symbol == nil { image = stripeSymbol("headphones") }
            attributedTitle = NSAttributedString()
            return
        }
        let ownSymbol = style.symbol != nil
        switch design {
        case .today: break
        case .row:
            if !ownSymbol { image = BluetoothBarItem.deviceRow(devices.map { ($0.symbol, ringColor($0.lowest)) }) }
            attributedTitle = NSAttributedString()
            return
        case .bars:
            let levels = devices.flatMap { $0.levels.map(\.percent) }
            if !ownSymbol { image = BluetoothBarItem.levelBars(levels.map { ($0, barColor($0)) }) }
            attributedTitle = device.lowest <= 20
                ? StripeReadout.figure("\(device.lowest)%", color: color(device.lowest)) : NSAttributedString()
            return
        case .charging:
            // A charging battery takes the key, unless another is critical.
            let chargingOne = devices.lazy
                .compactMap { d in d.levels.first(where: { d.charging.contains($0.part) }).map { (d, $0) } }.first
            if device.lowest > 10, case let (owner, part)? = chargingOne {
                if !ownSymbol { image = stripeSymbol(owner.symbol(for: part.part)) }
                let text = NSMutableAttributedString(attributedString: StripeReadout.figure("\(part.percent)%", color: BluetoothBarItem.green))
                text.append(BluetoothBarItem.bolt(size: 12))
                attributedTitle = text
                return
            }
        case .rings:
            if !ownSymbol {
                image = BluetoothBarItem.ring(symbol: device.symbol, level: device.lowest, color: ringColor(device.lowest),
                                              diameter: 22, symbolSize: 10)
            }
            attributedTitle = device.lowest <= 20
                ? StripeReadout.figure("\(device.lowest)%", color: color(device.lowest)) : NSAttributedString()
            return
        }
        if style.symbol == nil { image = stripeSymbol(device.symbol) }
        attributedTitle = StripeReadout.figure("\(device.lowest)%", color: color(device.lowest))
    }

    static let green = NSColor(srgbRed: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255, alpha: 1)

    /// The ring's fill (and the row's dot): green normally, orange at 20% and red at 10%.
    private func ringColor(_ level: Int) -> NSColor {
        level <= 20 ? color(level) : BluetoothBarItem.green
    }

    /// A level bar's fill: white normally, orange at 20% and red at 10%.
    private func barColor(_ level: Int) -> NSColor { color(level) }

    /// A green bolt, as text after a figure.
    static func bolt(size: CGFloat) -> NSAttributedString {
        guard let glyph = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "Charging")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [green]))) else { return NSAttributedString() }
        let attachment = NSTextAttachment()
        attachment.image = glyph
        attachment.bounds = NSRect(x: 0, y: -1, width: glyph.size.width, height: glyph.size.height)
        let text = NSMutableAttributedString(string: " ")
        text.append(NSAttributedString(attachment: attachment))
        return text
    }

    /// Each device's icon over a small dot in its level's color, side by side.
    static func deviceRow(_ items: [(symbol: String, color: NSColor)]) -> NSImage {
        let glyphs = items.map { item in
            (NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))), item.color)
        }
        let cell: CGFloat = 18, gap: CGFloat = 8, height: CGFloat = 22, dot: CGFloat = 3.5
        let width = max(cell, CGFloat(glyphs.count) * cell + CGFloat(max(glyphs.count - 1, 0)) * gap)
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            for (index, (glyph, color)) in glyphs.enumerated() {
                let x = CGFloat(index) * (cell + gap)
                if let glyph = glyph {
                    let scale = min(1, 15 / max(glyph.size.width, glyph.size.height))
                    let size = NSSize(width: glyph.size.width * scale, height: glyph.size.height * scale)
                    glyph.draw(in: NSRect(x: x + (cell - size.width) / 2, y: dot + 3 + (15 - size.height) / 2,
                                          width: size.width, height: size.height))
                }
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + (cell - dot) / 2, y: 0.5, width: dot, height: dot)).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    /// One short vertical bar per level, filled from the bottom.
    static func levelBars(_ levels: [(percent: Int, color: NSColor)], barHeight: CGFloat = 14) -> NSImage {
        let bar: CGFloat = 4, gap: CGFloat = 3.5
        let width = max(bar, CGFloat(levels.count) * bar + CGFloat(max(levels.count - 1, 0)) * gap)
        let image = NSImage(size: NSSize(width: width, height: barHeight), flipped: false) { _ in
            for (index, level) in levels.enumerated() {
                let rect = NSRect(x: CGFloat(index) * (bar + gap), y: 0, width: bar, height: barHeight)
                let track = NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5)
                NSColor(white: 1, alpha: 0.18).setFill()
                track.fill()
                NSGraphicsContext.saveGraphicsState()
                track.addClip()
                level.color.setFill()
                NSRect(x: rect.minX, y: 0, width: bar, height: barHeight * CGFloat(min(max(level.percent, 0), 100)) / 100).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    /// `symbol` in white inside a ring filled to `level` percent in `color`.
    static func ring(symbol: String, level: Int, color: NSColor, diameter: CGFloat, symbolSize: CGFloat) -> NSImage {
        let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white])))
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            let width: CGFloat = diameter * 0.11
            let inset = rect.insetBy(dx: width / 2 + 0.5, dy: width / 2 + 0.5)
            let track = NSBezierPath(ovalIn: inset)
            track.lineWidth = width
            NSColor(white: 1, alpha: 0.18).setStroke()
            track.stroke()
            let fraction = CGFloat(min(max(level, 0), 100)) / 100
            if fraction > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: rect.midX, y: rect.midY), radius: inset.width / 2, startAngle: 90,
                              endAngle: 90 - 360 * max(fraction, 0.02), clockwise: true)
                arc.lineWidth = width
                arc.lineCapStyle = .round
                color.setStroke()
                arc.stroke()
            }
            if let glyph = glyph {
                // Fit the glyph inside the ring, keeping its shape.
                let room = inset.width - width - 3
                let scale = min(1, room / max(glyph.size.width, glyph.size.height))
                let size = NSSize(width: glyph.size.width * scale, height: glyph.size.height * scale)
                glyph.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                      width: size.width, height: size.height))
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private func color(_ level: Int) -> NSColor {
        level <= 10 ? theme.readouts.critical : level <= 20 ? theme.readouts.low : .white
    }

    /// A row tile's value: "18%", or AirPods' "80 · 85 · case 40%".
    private func rowValue(_ device: BluetoothBatteries.Device) -> NSAttributedString {
        let text = NSMutableAttributedString()
        let gray: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.current.chrome.secondaryText]
        for (index, level) in device.levels.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: level.part == "Case" ? " · case " : " · ", attributes: gray)) }
            text.append(ChoiceBar.value("\(level.percent)", color: color(level.percent)))
        }
        text.append(NSAttributedString(string: "%", attributes: gray))
        return text
    }

    /// Each device's levels across the bar, read afresh.
    private func openList() {
        reload { [weak self] in
            guard let self = self else { return }
            var choices: [ChoiceBar.Choice] = []
            for device in self.devices {
                if self.design == .row {
                    choices.append(ChoiceBar.Choice(caption: device.name, value: self.rowValue(device)))
                    continue
                }
                for level in device.levels {
                    if self.design == .bars {
                        var choice = ChoiceBar.Choice(caption: device.caption(for: level.part),
                                                      value: ChoiceBar.value("\(level.percent)", unit: "%", color: self.color(level.percent)))
                        let bar = NSImageView(image: BluetoothBarItem.levelBars([(level.percent, self.barColor(level.percent))], barHeight: 18))
                        bar.widthAnchor.constraint(equalToConstant: 4).isActive = true
                        bar.heightAnchor.constraint(equalToConstant: 18).isActive = true
                        choice.leading = bar
                        choices.append(choice)
                        continue
                    }
                    if self.design == .charging, device.charging.contains(level.part) {
                        let caption = level.part == "Main" ? device.name : level.part
                        choices.append(ChoiceBar.Choice(caption: caption,
                                                        value: ChoiceBar.value("\(level.percent)", unit: "%", color: BluetoothBarItem.green),
                                                        mark: "Charging", markColor: BluetoothBarItem.green))
                        continue
                    }
                    if self.design == .rings {
                        var choice = ChoiceBar.Choice(caption: device.caption(for: level.part),
                                                      value: ChoiceBar.value("\(level.percent)", unit: "%", color: self.color(level.percent)))
                        let ring = NSImageView(image: BluetoothBarItem.ring(symbol: device.symbol(for: level.part), level: level.percent,
                                                                            color: self.ringColor(level.percent),
                                                                            diameter: 24, symbolSize: 11))
                        ring.widthAnchor.constraint(equalToConstant: 24).isActive = true
                        ring.heightAnchor.constraint(equalToConstant: 24).isActive = true
                        choice.leading = ring
                        choices.append(choice)
                        continue
                    }
                    let caption = level.part == "Main" ? device.name : "\(device.name) · \(level.part)"
                    choices.append(ChoiceBar.Choice(caption: caption,
                                                    value: ChoiceBar.value("\(level.percent)", unit: "%", color: self.color(level.percent))))
                }
            }
            if choices.isEmpty {
                choices = [ChoiceBar.Choice(caption: "Bluetooth", value: ChoiceBar.text("No devices with a battery", dim: true))]
            }
            ChoiceBar(choices: choices, closeSide: self.closeSide).open()
        }
    }
}

/// Reads the battery levels of connected Bluetooth devices.
enum BluetoothBatteries {
    struct Device {
        let name: String
        /// "Main" for a single battery; AirPods have "Left", "Right" and "Case".
        let levels: [(part: String, percent: Int)]
        let kind: String
        /// The parts ("Main", "Case") macOS reports as charging.
        var charging: Set<String> = []

        var lowest: Int { levels.filter { $0.part != "Case" }.map(\.percent).min() ?? levels.map(\.percent).min() ?? 100 }

        /// "80%", or "L 90%  R 85%  Case 40%".
        var levelsText: String {
            levels.map { $0.part == "Main" ? "\($0.percent)%" : "\(short($0.part)) \($0.percent)%" }.joined(separator: "  ")
        }

        /// A rings tile's caption: the part ("Left", "Case") or the kind of device ("Mouse").
        func caption(for part: String) -> String {
            if part != "Main" { return part }
            let lower = name.lowercased(), kind = self.kind.lowercased()
            for word in ["mouse", "keyboard", "trackpad"] where kind.contains(word) || lower.contains(word) { return word.capitalized }
            if kind.contains("gamepad") { return "Controller" }
            if lower.contains("airpods max") { return "AirPods Max" }
            return name
        }

        /// The icon for one battery: an AirPod or the case for AirPods' parts, else the device's.
        func symbol(for part: String) -> String {
            let candidates: [String]
            switch part {
            case "Left": candidates = name.lowercased().contains("pro") ? ["airpodpro.left", "airpod.left"] : ["airpod.left", "airpodpro.left"]
            case "Right": candidates = name.lowercased().contains("pro") ? ["airpodpro.right", "airpod.right"] : ["airpod.right", "airpodpro.right"]
            case "Case": candidates = name.lowercased().contains("pro")
                ? ["airpodspro.chargingcase.wireless", "airpods.chargingcase", "case"] : ["airpods.chargingcase", "airpodspro.chargingcase.wireless", "case"]
            default: return symbol
            }
            return candidates.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? symbol
        }

        private func short(_ part: String) -> String { part == "Left" ? "L" : part == "Right" ? "R" : part }

        var symbol: String {
            let lower = name.lowercased(), kind = self.kind.lowercased()
            let candidates: [String]
            if lower.contains("airpods max") { candidates = ["airpodsmax", "headphones"] }
            else if lower.contains("airpods pro") { candidates = ["airpodspro", "airpods", "headphones"] }
            else if lower.contains("airpods") { candidates = ["airpods", "headphones"] }
            else if kind.contains("mouse") || lower.contains("mouse") { candidates = ["magicmouse", "computermouse"] }
            else if kind.contains("keyboard") || lower.contains("keyboard") { candidates = ["keyboard"] }
            else if kind.contains("trackpad") || lower.contains("trackpad") { candidates = ["rectangle.and.hand.point.up.left", "hand.point.up.left"] }
            else if kind.contains("gamepad") { candidates = ["gamecontroller"] }
            else { candidates = ["headphones"] }
            return candidates.first { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil } ?? "headphones"
        }
    }

    private static let queue = DispatchQueue(label: "com.ilfforever.stripe.bluetooth", qos: .utility)

    /// Calls back on the main thread with every connected device that reports a battery.
    static func read(_ done: @escaping ([Device]) -> Void) {
        // Debug only: sample devices, for a Mac with nothing connected.
        if DebugHooks.isEnabled, ProcessInfo.processInfo.environment["STRIPE_SAMPLE_BLUETOOTH"] == "1" {
            DispatchQueue.main.async {
                done([Device(name: "AirPods Pro", levels: [("Left", 80), ("Right", 85), ("Case", 40)], kind: "Headphones",
                             charging: ["Case"]),
                      Device(name: "Magic Mouse", levels: [("Main", 18)], kind: "Mouse")])
            }
            return
        }
        queue.async {
            var devices = fromSystemProfiler()
            for device in fromIOKit() {
                if let index = devices.firstIndex(where: { $0.name == device.name }) {
                    devices[index].charging.formUnion(device.charging)
                } else {
                    devices.append(device)
                }
            }
            DispatchQueue.main.async { done(devices) }
        }
    }

    /// System Information's Bluetooth report: connected devices with "device_batteryLevel…" keys.
    private static func fromSystemProfiler() -> [Device] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPBluetoothDataType", "-json", "-detailLevel", "basic"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var devices: [Device] = []
        collect(json, connected: true, into: &devices)
        return devices
    }

    /// Walks the report; devices are `{ name: { properties } }` dictionaries, in
    /// lists under keys that say whether they're connected.
    private static func collect(_ node: Any, connected: Bool, into devices: inout [Device]) {
        if let list = node as? [Any] {
            list.forEach { collect($0, connected: connected, into: &devices) }
            return
        }
        guard let dictionary = node as? [String: Any] else { return }
        for (key, value) in dictionary {
            let lower = key.lowercased()
            let stillConnected = connected && !lower.contains("not_connected") && !lower.contains("disconnected")
            if stillConnected, let properties = value as? [String: Any], let device = device(named: key, properties) {
                devices.append(device)
            } else {
                collect(value, connected: stillConnected, into: &devices)
            }
        }
    }

    private static func device(named name: String, _ properties: [String: Any]) -> Device? {
        // macOS 12 lists every device together, marking connected ones.
        if let state = properties["device_isconnected"] as? String, state != "attrib_Yes" { return nil }
        let parts = [("Main", "device_batteryLevelMain"), ("Main", "device_batteryLevel"), ("Left", "device_batteryLevelLeft"),
                     ("Right", "device_batteryLevelRight"), ("Case", "device_batteryLevelCase")]
        var levels: [(String, Int)] = []
        for (part, key) in parts {
            guard let text = properties[key] as? String,
                  let percent = Int(text.trimmingCharacters(in: CharacterSet(charactersIn: "% "))),
                  !levels.contains(where: { $0.0 == part }) else { continue }
            levels.append((part, percent))
        }
        guard !levels.isEmpty else { return nil }
        // Charging, where the report has it: keys like "device_batteryChargingCase" set to "attrib_Yes"/"Yes"/1.
        var charging: Set<String> = []
        for (key, value) in properties where key.lowercased().contains("charging") {
            let yes = (value as? String).map { ["attrib_yes", "yes", "true", "1"].contains($0.lowercased()) } ?? ((value as? Int) == 1)
            guard yes else { continue }
            let lower = key.lowercased()
            charging.insert(lower.hasSuffix("case") ? "Case" : lower.hasSuffix("left") ? "Left" : lower.hasSuffix("right") ? "Right" : "Main")
        }
        return Device(name: name.trimmingCharacters(in: .whitespaces), levels: levels,
                      kind: properties["device_minorType"] as? String ?? "", charging: charging)
    }

    /// Apple's mice, keyboards and trackpads report a "BatteryPercent" in the I/O Registry.
    private static func fromIOKit() -> [Device] {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"),
                                           &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var devices: [Device] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let name = property("Product") as? String, let percent = property("BatteryPercent") as? Int else { continue }
            // BatteryStatusFlags: bit 1 is set while the device charges (Magic Mouse, Keyboard, Trackpad).
            let flags = property("BatteryStatusFlags") as? Int ?? 0
            devices.append(Device(name: name, levels: [("Main", percent)], kind: name, charging: flags & 0x2 != 0 ? ["Main"] : []))
        }
        return devices
    }
}
