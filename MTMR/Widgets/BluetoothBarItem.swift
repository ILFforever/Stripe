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
//  They come from System Information (system_profiler), and for Apple's mice,
//  keyboards and trackpads also from IOKit, every "refreshInterval" seconds
//  (300 by default) and on each tap.
//

import AppKit
import IOKit

final class BluetoothBarItem: CustomButtonTouchBarItem, TearDownable {
    private let showLowest: Bool
    private let closeSide: Align
    private var timer: RepeatingTimer?
    private var devices: [BluetoothBatteries.Device] = []

    init(identifier: NSTouchBarItem.Identifier, showLowest: Bool, refreshInterval: TimeInterval, closeSide: Align) {
        self.showLowest = showLowest
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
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
        if style.symbol == nil { image = stripeSymbol(device.symbol) }
        attributedTitle = StripeReadout.figure("\(device.lowest)%", color: color(device.lowest))
    }

    private func color(_ level: Int) -> NSColor {
        level <= 10 ? theme.readouts.critical : level <= 20 ? theme.readouts.low : .white
    }

    /// Each device's levels across the bar, read afresh.
    private func openList() {
        reload { [weak self] in
            guard let self = self else { return }
            var choices: [ChoiceBar.Choice] = []
            for device in self.devices {
                for level in device.levels {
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

        var lowest: Int { levels.filter { $0.part != "Case" }.map(\.percent).min() ?? levels.map(\.percent).min() ?? 100 }

        /// "80%", or "L 90%  R 85%  Case 40%".
        var levelsText: String {
            levels.map { $0.part == "Main" ? "\($0.percent)%" : "\(short($0.part)) \($0.percent)%" }.joined(separator: "  ")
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
        queue.async {
            var devices = fromSystemProfiler()
            for device in fromIOKit() where !devices.contains(where: { $0.name == device.name }) {
                devices.append(device)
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
        return Device(name: name.trimmingCharacters(in: .whitespaces), levels: levels,
                      kind: properties["device_minorType"] as? String ?? "")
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
            devices.append(Device(name: name, levels: [("Main", percent)], kind: name))
        }
        return devices
    }
}
