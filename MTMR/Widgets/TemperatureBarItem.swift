//
//  TemperatureBarItem.swift
//  Stripe
//
//  The CPU's temperature and the fan's speed, a readout to sit beside the
//  CPU. A tap lists every reading across the bar (CPU, SSD, battery, fans).
//
//    { "type": "temperature" }
//    { "type": "temperature", "show": "both", "units": "fahrenheit", "refreshInterval": 5 }
//
//  "design": "today" (default), "thermal", "gauge", "history" or "quiet": the
//  key's and the panel's look (see the Design canvas, "Temperature designs").
//  "show": "temperature" (default), "fan" or "both" (the "today" design). "units": "celsius" or
//  "fahrenheit" (the system's choice by default). The temperature turns
//  orange from 80 °C and red from 95 °C.
//
//  Readings come from private interfaces, read-only and without
//  administrator rights: temperatures from the sensors macOS publishes as
//  HID services (on Apple silicon, the hottest "PMU tdie" sensor is the
//  CPU), and fan speeds from the SMC ("F0Ac"). If either is missing on a
//  Mac, its reading shows "—". Fans that are stopped (Apple silicon's often
//  are) show "Off".
//

import AppKit
import IOKit

final class TemperatureBarItem: CustomButtonTouchBarItem, TearDownable {
    enum Show: String { case temperature, fan, both }

    /// The look of the key and its panel (Design canvas, "Temperature designs").
    enum Design: String, CaseIterable {
        /// A: thermometer, temperature, fan stacked; a tile per sensor.
        case today
        /// B: the thermal state macOS reports ("Normal") on a pill, degrees beside it.
        case thermal
        /// C: an arc gauge that fills and changes color; tiles carry meters.
        case gauge
        /// D: a line of the last ten minutes; the panel has a graph tile, like the CPU page.
        case history
        /// E: just the number, the fan only while it spins; the panel is one plain strip.
        case quiet
    }

    private let show: Show
    private let design: Design
    private let fahrenheit: Bool
    private let closeSide: Align
    private var timer: RepeatingTimer?
    private var readings = SystemSensors.Readings()
    /// The last ten minutes of CPU and SSD readings (°C), for the history design.
    private var history: [(date: Date, cpu: Double?, ssd: Double?)] = []
    private static let historySpan: TimeInterval = 600

    init(identifier: NSTouchBarItem.Identifier, show: Show, design: Design = .today, fahrenheit: Bool,
         refreshInterval: TimeInterval, closeSide: Align) {
        self.show = show
        self.design = design
        self.fahrenheit = fahrenheit
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        hideUntilFirstTitle()
        if theme.stripeWidgets {
            // A readout on the bar like the CPU; the thermal state is a pill key.
            isBordered = design == .thermal
        }
        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.openList() })
        timer = RepeatingTimer(interval: max(refreshInterval, 2)) { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func tearDown() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh(then done: (() -> Void)? = nil) {
        SystemSensors.read { [weak self] readings in
            guard let self = self else { return }
            self.readings = readings
            let now = Date()
            self.history.append((now, readings.cpu, readings.ssd))
            self.history.removeAll { now.timeIntervalSince($0.date) > TemperatureBarItem.historySpan }
            self.display()
            done?()
        }
    }

    // MARK: Colors and words

    /// White, orange from `hot`, red from `critical` (°C).
    private func color(_ celsius: Double?, hot: Double = 80, critical: Double = 95) -> NSColor {
        guard let celsius = celsius else { return .white }
        return celsius >= critical ? theme.readouts.critical : celsius >= hot ? theme.readouts.low : .white
    }

    /// The gauge's color: green while cool, then orange and red.
    private func gaugeColor(_ celsius: Double?) -> NSColor {
        let warm = color(celsius)
        return warm == .white ? TemperatureBarItem.green : warm
    }

    private static let green = NSColor(srgbRed: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255, alpha: 1)
    private static let ssdColor = NSColor(srgbRed: 0x64 / 255, green: 0xD2 / 255, blue: 1, alpha: 1)

    private func inUnits(_ celsius: Double) -> Double { fahrenheit ? celsius * 9 / 5 + 32 : celsius }

    private func degrees(_ celsius: Double) -> String {
        String(format: "%.0f", inUnits(celsius)) + (fahrenheit ? "°F" : "°C")
    }

    /// "52°", without the scale, for the compact designs.
    private func shortDegrees(_ celsius: Double?) -> String {
        celsius.map { String(format: "%.0f°", inUnits($0)) } ?? "—"
    }

    private func fanText(_ rpm: Double?) -> String {
        guard let rpm = rpm else { return "—" }
        return rpm < 1 ? "Off" : String(format: "%.0f rpm", rpm)
    }

    private var thermal: (word: String, detail: String, color: NSColor) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return ("Normal", "No throttling", TemperatureBarItem.green)
        case .fair: return ("Fair", "Warm, no throttling", NSColor(srgbRed: 1, green: 0xD6 / 255, blue: 0x0A / 255, alpha: 1))
        case .serious: return ("Serious", "Throttling", theme.readouts.low)
        case .critical: return ("Critical", "Throttling hard", theme.readouts.critical)
        @unknown default: return ("Unknown", "—", .white)
        }
    }

    // MARK: The key

    private func display() {
        let cpu = readings.cpu
        let temperature = cpu.map(degrees) ?? "—"
        let fan = fanText(readings.fans.first)
        guard theme.stripeWidgets else {
            switch show {
            case .temperature: title = temperature
            case .fan: title = fan
            case .both: title = "\(temperature) \(fan)"
            }
            return
        }
        let ownSymbol = style.symbol != nil
        switch design {
        case .today:
            let warm = color(cpu)
            if !ownSymbol {
                image = NSImage(systemSymbolName: show == .fan ? "fanblades" : "thermometer.medium", accessibilityDescription: nil)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
                        .applying(NSImage.SymbolConfiguration(paletteColors: [warm == .white ? StripeReadout.dim : warm])))
            }
            switch show {
            case .temperature:
                attributedTitle = StripeReadout.figure(temperature, color: warm)
            case .fan:
                attributedTitle = StripeReadout.figure(fan)
            case .both:
                let text = NSMutableAttributedString(attributedString: StripeReadout.figure(temperature, color: warm))
                text.append(StripeReadout.gap(6))
                text.append(StripeReadout.stacked(StripeReadout.small("fan"), StripeReadout.small(fan)))
                attributedTitle = text
            }
        case .thermal:
            // A pill, unless the item sets its own rounding (set here: the preset's style replaces the item's after init).
            if style.cornerRadius == nil {
                var pill = style
                pill.cornerRadius = ItemStyle.barHeight / 2
                style = pill
            }
            let state = thermal
            if !ownSymbol { image = TemperatureBarItem.dot(state.color) }
            let serious = ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical
            backgroundColor = serious ? state.color.withAlphaComponent(0.22) : nil
            let text = NSMutableAttributedString(string: state.word, attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: serious ? state.color : NSColor.white,
            ])
            text.append(NSAttributedString(string: "  " + shortDegrees(cpu), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .regular),
                .foregroundColor: serious ? NSColor(white: 1, alpha: 0.8) : StripeReadout.dim,
            ]))
            attributedTitle = text
        case .gauge:
            if !ownSymbol { image = TemperatureBarItem.gauge(fraction: TemperatureBarItem.fraction(cpu, from: 30, to: 105), color: gaugeColor(cpu)) }
            attributedTitle = StripeReadout.figure(shortDegrees(cpu), color: color(cpu))
        case .history:
            if !ownSymbol { image = TemperatureBarItem.sparkline(history.compactMap(\.cpu), color: gaugeColor(cpu)) }
            attributedTitle = StripeReadout.figure(shortDegrees(cpu), color: color(cpu))
        case .quiet:
            if !ownSymbol { image = nil }
            let text = NSMutableAttributedString(string: shortDegrees(cpu), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 17, weight: .semibold), .foregroundColor: color(cpu),
            ])
            if let rpm = readings.fans.first, rpm >= 1 {
                text.append(StripeReadout.gap(8))
                if let glyph = NSImage(systemSymbolName: "fanblades", accessibilityDescription: "Fan")?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
                        .applying(NSImage.SymbolConfiguration(paletteColors: [StripeReadout.dim]))) {
                    let attachment = NSTextAttachment()
                    attachment.image = glyph
                    attachment.bounds = NSRect(x: 0, y: -1, width: glyph.size.width, height: glyph.size.height)
                    text.append(NSAttributedString(attachment: attachment))
                }
                text.append(NSAttributedString(string: String(format: " %.0f", rpm), attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: StripeReadout.dim,
                ]))
            }
            attributedTitle = text
        }
    }

    private static func fraction(_ value: Double?, from low: Double, to high: Double) -> CGFloat {
        guard let value = value else { return 0 }
        return CGFloat(min(max((value - low) / (high - low), 0), 1))
    }

    /// A small dot in `color`, the thermal state's light.
    private static func dot(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        return image
    }

    /// A half-circle gauge, filled to `fraction` in `color`.
    private static func gauge(fraction: CGFloat, color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 24, height: 14), flipped: false) { _ in
            let center = NSPoint(x: 12, y: 2.5), radius: CGFloat = 9.5
            func arc(to end: CGFloat, _ stroke: NSColor) {
                let path = NSBezierPath()
                path.appendArc(withCenter: center, radius: radius, startAngle: 180, endAngle: 180 - 180 * end, clockwise: true)
                path.lineWidth = 2.5
                path.lineCapStyle = .round
                stroke.setStroke()
                path.stroke()
            }
            arc(to: 1, NSColor(white: 1, alpha: 0.22))
            if fraction > 0 { arc(to: max(fraction, 0.04), color) }
            return true
        }
    }

    /// A short line of recent values, scaled to their own range (at least 6°).
    private static func sparkline(_ values: [Double], color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 28, height: 14), flipped: false) { rect in
            let points = values.suffix(40)
            guard points.count > 1, let low = points.min(), let high = points.max() else {
                color.withAlphaComponent(0.6).setFill()
                NSRect(x: 0, y: rect.midY - 0.75, width: rect.width, height: 1.5).fill()
                return true
            }
            let mid = (low + high) / 2, span = max(high - low, 6)
            let path = NSBezierPath()
            for (index, value) in points.enumerated() {
                let x = rect.width * CGFloat(index) / CGFloat(points.count - 1)
                let y = 1.5 + (rect.height - 3) * CGFloat((value - (mid - span / 2)) / span)
                index == 0 ? path.move(to: NSPoint(x: x, y: y)) : path.line(to: NSPoint(x: x, y: y))
            }
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()
            return true
        }
    }

    // MARK: The panel

    /// "52°C" for a panel tile, orange from `hot` and red from `critical` (°C).
    private func tileValue(_ celsius: Double, hot: Double, critical: Double) -> NSAttributedString {
        ChoiceBar.value(String(format: "%.0f", inUnits(celsius)), unit: fahrenheit ? "°F" : "°C",
                        color: color(celsius, hot: hot, critical: critical))
    }

    private func fanValue(_ rpm: Double) -> NSAttributedString {
        rpm >= 1 ? ChoiceBar.value(String(format: "%.0f", rpm), unit: "rpm") : ChoiceBar.text("Off", dim: true)
    }

    /// The sensors as tiles: name, °C range for a meter (gauge design), hot and critical.
    private var sensors: [(name: String, celsius: Double, range: (Double, Double), hot: Double, critical: Double)] {
        var list: [(String, Double, (Double, Double), Double, Double)] = []
        if let cpu = readings.cpu { list.append(("CPU", cpu, (30, 105), 80, 95)) }
        if let ssd = readings.ssd { list.append(("SSD", ssd, (20, 80), 60, 70)) }
        if let battery = readings.battery { list.append(("Battery", battery, (15, 50), 40, 45)) }
        return list
    }

    private func fanChoices(meters: Bool) -> [ChoiceBar.Choice] {
        readings.fans.enumerated().map { index, rpm in
            let name = readings.fans.count > 1 ? "Fan \(index + 1)" : "Fan"
            return ChoiceBar.Choice(caption: name, value: fanValue(rpm),
                                    accessory: meters ? TemperatureBarItem.meter(CGFloat(min(rpm / 6000, 1)), .white) : nil)
        }
    }

    private static func meter(_ fraction: CGFloat, _ color: NSColor) -> PanelMeter {
        let meter = PanelMeter(fraction: fraction, color: color)
        meter.widthAnchor.constraint(equalToConstant: 44).isActive = true
        return meter
    }

    /// Every reading across the bar, read afresh, in the key's design.
    private func openList() {
        refresh { [weak self] in
            guard let self = self else { return }
            var choices: [ChoiceBar.Choice] = []
            var strip = false
            switch self.design {
            case .today:
                choices = self.sensors.map { ChoiceBar.Choice(caption: $0.name, value: self.tileValue($0.celsius, hot: $0.hot, critical: $0.critical)) }
                choices += self.fanChoices(meters: false)
            case .thermal:
                let state = self.thermal
                choices = [ChoiceBar.Choice(caption: "Thermal", value: ChoiceBar.text(state.detail), mark: state.word, markColor: state.color)]
                choices += self.sensors.map { ChoiceBar.Choice(caption: $0.name, value: self.tileValue($0.celsius, hot: $0.hot, critical: $0.critical)) }
                choices += self.fanChoices(meters: false)
            case .gauge:
                choices = self.sensors.map { sensor in
                    let meter = PanelMeter(fraction: TemperatureBarItem.fraction(sensor.celsius, from: sensor.range.0, to: sensor.range.1),
                                           color: self.gaugeColor(sensor.celsius >= sensor.critical ? 999 : sensor.celsius >= sensor.hot ? 85 : 0))
                    meter.widthAnchor.constraint(equalToConstant: 44).isActive = true
                    return ChoiceBar.Choice(caption: sensor.name, value: self.tileValue(sensor.celsius, hot: sensor.hot, critical: sensor.critical),
                                            accessory: meter)
                }
                choices += self.fanChoices(meters: true)
            case .history:
                let sensors = self.sensors
                if let cpu = sensors.first(where: { $0.name == "CPU" }) {
                    choices.append(ChoiceBar.Choice(caption: "CPU", value: self.tileValue(cpu.celsius, hot: cpu.hot, critical: cpu.critical)))
                }
                choices.append(self.historyChoice())
                choices += sensors.filter { $0.name != "CPU" }.map {
                    ChoiceBar.Choice(caption: $0.name, value: self.tileValue($0.celsius, hot: $0.hot, critical: $0.critical))
                }
                choices += self.fanChoices(meters: false)
            case .quiet:
                strip = true
                choices = self.sensors.map { ChoiceBar.Choice(caption: $0.name, value: ChoiceBar.value(self.shortDegrees($0.celsius),
                                                                                                      color: self.color($0.celsius, hot: $0.hot, critical: $0.critical))) }
                choices += self.readings.fans.enumerated().map { index, rpm in
                    ChoiceBar.Choice(caption: self.readings.fans.count > 1 ? "Fan \(index + 1)" : "Fan", value: self.fanValue(rpm))
                }
            }
            if choices.isEmpty { choices = [ChoiceBar.Choice(caption: "Sensors", value: ChoiceBar.text("None to read", dim: true))] }
            ChoiceBar(choices: choices, closeSide: self.closeSide, strip: strip).open()
        }
    }

    /// "LAST 10 MIN · CPU SSD" over both lines, the CPU's low–high as the value.
    private func historyChoice() -> ChoiceBar.Choice {
        let font = NSFont.systemFont(ofSize: 9, weight: .semibold)
        let gray = theme.chrome.captionText
        let caption = NSMutableAttributedString(string: "LAST 10 MIN ·", attributes: [.font: font, .foregroundColor: gray])
        caption.append(NSAttributedString(string: " CPU", attributes: [.font: font, .foregroundColor: TemperatureBarItem.green]))
        if history.contains(where: { $0.ssd != nil }) {
            caption.append(NSAttributedString(string: " SSD", attributes: [.font: font, .foregroundColor: TemperatureBarItem.ssdColor]))
        }
        let cpu = history.compactMap(\.cpu)
        let value: NSAttributedString
        if let low = cpu.min(), let high = cpu.max() {
            value = ChoiceBar.value(String(format: "%.0f–%.0f", inUnits(low), inUnits(high)), unit: fahrenheit ? "°F" : "°C")
        } else {
            value = ChoiceBar.text("Gathering", dim: true)
        }
        let graph = TemperatureGraphView(series: [(cpu, TemperatureBarItem.green),
                                                  (history.compactMap(\.ssd), TemperatureBarItem.ssdColor)])
        graph.widthAnchor.constraint(equalToConstant: 160).isActive = true
        return ChoiceBar.Choice(caption: "", value: value, captionText: caption, accessory: graph)
    }
}

/// Lines of recent temperatures on one shared scale, for the history design's tile.
final class TemperatureGraphView: NSView {
    private let series: [([Double], NSColor)]

    init(series: [([Double], NSColor)]) {
        self.series = series
        super.init(frame: .zero)
        heightAnchor.constraint(equalToConstant: 14).isActive = true
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_: NSRect) {
        let all = series.flatMap(\.0)
        guard let low = all.min(), let high = all.max() else { return }
        let mid = (low + high) / 2, span = max(high - low, 8)
        for (values, color) in series where values.count > 1 {
            let path = NSBezierPath()
            for (index, value) in values.enumerated() {
                let x = bounds.width * CGFloat(index) / CGFloat(values.count - 1)
                let y = 1 + (bounds.height - 2) * CGFloat((value - (mid - span / 2)) / span)
                index == 0 ? path.move(to: NSPoint(x: x, y: y)) : path.line(to: NSPoint(x: x, y: y))
            }
            path.lineWidth = 1.5
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()
        }
    }
}

/// Temperature sensors and fans, read off the main thread.
enum SystemSensors {
    struct Readings {
        /// Degrees Celsius.
        var cpu: Double?
        var ssd: Double?
        var battery: Double?
        /// Each fan's speed (rpm).
        var fans: [Double] = []
    }

    private static let queue = DispatchQueue(label: "com.ilfforever.stripe.sensors", qos: .utility)

    /// Calls back on the main thread.
    static func read(_ done: @escaping (Readings) -> Void) {
        queue.async {
            var readings = Readings()
            let temperatures = HIDTemperatures.shared?.read() ?? [:]
            func values(_ prefix: String) -> [Double] {
                // Sensors that aren't in use read below zero.
                temperatures.filter { $0.key.hasPrefix(prefix) }.flatMap { $0.value }.filter { $0 > 0 && $0 < 150 }
            }
            readings.cpu = values("PMU tdie").max() ?? values("PMU2 tdie").max()
            readings.ssd = values("NAND").max()
            let battery = values("gas gauge battery")
            readings.battery = battery.isEmpty ? nil : battery.reduce(0, +) / Double(battery.count)
            readings.fans = SMC.shared?.fanSpeeds() ?? []
            DispatchQueue.main.async { done(readings) }
        }
    }

    /// The temperature sensors macOS publishes as HID event services, through
    /// IOKit's private IOHIDEventSystemClient functions, looked up at run time
    /// so a Mac without them gets nil rather than a crash.
    private final class HIDTemperatures {
        static let shared = HIDTemperatures()

        private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
        private typealias SetMatchingFn = @convention(c) (CFTypeRef, CFDictionary) -> Int32
        private typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
        private typealias CopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
        private typealias CopyEventFn = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
        private typealias FloatValueFn = @convention(c) (CFTypeRef, Int32) -> Double

        private let client: CFTypeRef
        private let copyServices: CopyServicesFn
        private let copyProperty: CopyPropertyFn
        private let copyEvent: CopyEventFn
        private let floatValue: FloatValueFn
        private static let temperatureEvent: Int64 = 15 // kIOHIDEventTypeTemperature

        private init?() {
            guard let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
                  let create = dlsym(iokit, "IOHIDEventSystemClientCreate"),
                  let setMatching = dlsym(iokit, "IOHIDEventSystemClientSetMatching"),
                  let copyServices = dlsym(iokit, "IOHIDEventSystemClientCopyServices"),
                  let copyProperty = dlsym(iokit, "IOHIDServiceClientCopyProperty"),
                  let copyEvent = dlsym(iokit, "IOHIDServiceClientCopyEvent"),
                  let floatValue = dlsym(iokit, "IOHIDEventGetFloatValue"),
                  let client = unsafeBitCast(create, to: CreateFn.self)(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
            // Temperature sensors: Apple's vendor usage page, usage 5.
            _ = unsafeBitCast(setMatching, to: SetMatchingFn.self)(client, ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5] as CFDictionary)
            self.client = client
            self.copyServices = unsafeBitCast(copyServices, to: CopyServicesFn.self)
            self.copyProperty = unsafeBitCast(copyProperty, to: CopyPropertyFn.self)
            self.copyEvent = unsafeBitCast(copyEvent, to: CopyEventFn.self)
            self.floatValue = unsafeBitCast(floatValue, to: FloatValueFn.self)
        }

        /// Each sensor's readings (°C), by its name ("PMU tdie1"…).
        func read() -> [String: [Double]] {
            guard let services = copyServices(client)?.takeRetainedValue() as? [CFTypeRef] else { return [:] }
            var result: [String: [Double]] = [:]
            for service in services {
                guard let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
                      let event = copyEvent(service, HIDTemperatures.temperatureEvent, 0, 0)?.takeRetainedValue() else { continue }
                // The event's level field: its type in the upper 16 bits.
                result[name, default: []].append(floatValue(event, Int32(HIDTemperatures.temperatureEvent << 16)))
            }
            return result
        }
    }

    /// The System Management Controller, read through its IOKit user client.
    /// Only reads, and only fan keys. Requests are laid out by hand as the
    /// 80-byte SMCKeyData_t the driver expects, rather than as a Swift struct
    /// whose padding might differ.
    private final class SMC {
        static let shared = SMC()
        private var connection: io_connect_t = 0

        private init?() {
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
            guard service != 0 else { return nil }
            defer { IOObjectRelease(service) }
            guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
        }

        deinit { IOServiceClose(connection) }

        func fanSpeeds() -> [Double] {
            guard let count = read("FNum")?.bytes.first else { return [] }
            return (0 ..< min(Int(count), 4)).compactMap { number(read("F\($0)Ac")) }
        }

        /// A value as a number: Apple silicon's "flt " (a little-endian float), or Intel's "fpe2" (fixed point).
        private func number(_ value: (type: String, bytes: [UInt8])?) -> Double? {
            guard let value = value else { return nil }
            switch value.type {
            case "flt " where value.bytes.count >= 4:
                let bits = UInt32(value.bytes[0]) | UInt32(value.bytes[1]) << 8 | UInt32(value.bytes[2]) << 16 | UInt32(value.bytes[3]) << 24
                return Double(Float(bitPattern: bits))
            case "fpe2" where value.bytes.count >= 2:
                return Double(UInt16(value.bytes[0]) << 8 | UInt16(value.bytes[1])) / 4
            default:
                return nil
            }
        }

        // SMCKeyData_t offsets: key 0, keyInfo.dataSize 28, keyInfo.dataType 32,
        // result 40, data8 (the command) 42, bytes 48…79.
        private static let size = 80
        private static let readKeyInfo: UInt8 = 9, readBytes: UInt8 = 5

        private func read(_ key: String) -> (type: String, bytes: [UInt8])? {
            let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            var request = [UInt8](repeating: 0, count: SMC.size)
            SMC.put(code, into: &request, at: 0)
            request[42] = SMC.readKeyInfo
            guard let info = call(request) else { return nil }
            let dataSize = min(SMC.get(info, at: 28), 32), dataType = SMC.get(info, at: 32)
            request[42] = SMC.readBytes
            SMC.put(dataSize, into: &request, at: 28)
            guard let data = call(request) else { return nil }
            let type = String(bytes: [24, 16, 8, 0].map { UInt8((dataType >> UInt32($0)) & 0xFF) }, encoding: .ascii) ?? ""
            return (type, Array(data[48 ..< 48 + Int(dataSize)]))
        }

        private func call(_ request: [UInt8]) -> [UInt8]? {
            var input = request, output = [UInt8](repeating: 0, count: SMC.size)
            var outputSize = SMC.size
            // Selector 2: the driver's one entry point (kSMCHandleYPCEvent).
            guard IOConnectCallStructMethod(connection, 2, &input, SMC.size, &output, &outputSize) == kIOReturnSuccess,
                  output[40] == 0 else { return nil }
            return output
        }

        private static func put(_ value: UInt32, into bytes: inout [UInt8], at offset: Int) {
            for i in 0 ..< 4 { bytes[offset + i] = UInt8((value >> UInt32(8 * i)) & 0xFF) }
        }

        private static func get(_ bytes: [UInt8], at offset: Int) -> UInt32 {
            (0 ..< 4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << UInt32(8 * $1) }
        }
    }
}
