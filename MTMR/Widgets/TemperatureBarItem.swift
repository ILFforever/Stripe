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
//  "show": "temperature" (default), "fan" or "both". "units": "celsius" or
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

    private let show: Show
    private let fahrenheit: Bool
    private let closeSide: Align
    private var timer: RepeatingTimer?
    private var readings = SystemSensors.Readings()

    init(identifier: NSTouchBarItem.Identifier, show: Show, fahrenheit: Bool, refreshInterval: TimeInterval, closeSide: Align) {
        self.show = show
        self.fahrenheit = fahrenheit
        self.closeSide = closeSide
        super.init(identifier: identifier, title: "")
        hideUntilFirstTitle()
        if theme.stripeWidgets { isBordered = false } // a readout on the bar, like the CPU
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
            self?.readings = readings
            self?.display()
            done?()
        }
    }

    private func display() {
        let cpu = readings.cpu
        let color: NSColor = (cpu ?? 0) >= 95 ? theme.readouts.critical : (cpu ?? 0) >= 80 ? theme.readouts.low : .white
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
        let symbolName = show == .fan ? "fanblades" : "thermometer.medium"
        if style.symbol == nil {
            image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [color == .white ? StripeReadout.dim : color])))
        }
        switch show {
        case .temperature:
            attributedTitle = StripeReadout.figure(temperature, color: color)
        case .fan:
            attributedTitle = StripeReadout.figure(fan)
        case .both:
            let text = NSMutableAttributedString(attributedString: StripeReadout.figure(temperature, color: color))
            text.append(StripeReadout.gap(6))
            text.append(StripeReadout.stacked(StripeReadout.small("fan"), StripeReadout.small(fan)))
            attributedTitle = text
        }
    }

    private func degrees(_ celsius: Double) -> String {
        fahrenheit ? String(format: "%.0f°F", celsius * 9 / 5 + 32) : String(format: "%.0f°C", celsius)
    }

    /// "52 °C" for a panel tile, orange from `hot` and red from `critical` (°C).
    private func tileValue(_ celsius: Double, hot: Double, critical: Double) -> NSAttributedString {
        let color: NSColor = celsius >= critical ? theme.readouts.critical : celsius >= hot ? theme.readouts.low : .white
        let figure = fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return ChoiceBar.value(String(format: "%.0f", figure), unit: fahrenheit ? "°F" : "°C", color: color)
    }

    private func fanText(_ rpm: Double?) -> String {
        guard let rpm = rpm else { return "—" }
        return rpm < 1 ? "Off" : String(format: "%.0f rpm", rpm)
    }

    /// Every reading across the bar, read afresh.
    private func openList() {
        refresh { [weak self] in
            guard let self = self else { return }
            let r = self.readings
            var choices: [ChoiceBar.Choice] = []
            if let cpu = r.cpu { choices.append(ChoiceBar.Choice(caption: "CPU", value: self.tileValue(cpu, hot: 80, critical: 95))) }
            if let ssd = r.ssd { choices.append(ChoiceBar.Choice(caption: "SSD", value: self.tileValue(ssd, hot: 60, critical: 70))) }
            if let battery = r.battery {
                choices.append(ChoiceBar.Choice(caption: "Battery", value: self.tileValue(battery, hot: 40, critical: 45)))
            }
            for (index, rpm) in r.fans.enumerated() {
                let name = r.fans.count > 1 ? "Fan \(index + 1)" : "Fan"
                let value: NSAttributedString
                value = rpm >= 1 ? ChoiceBar.value(String(format: "%.0f", rpm), unit: "rpm") : ChoiceBar.text("Off", dim: true)
                choices.append(ChoiceBar.Choice(caption: name, value: value))
            }
            if choices.isEmpty { choices = [ChoiceBar.Choice(caption: "Sensors", value: ChoiceBar.text("None to read", dim: true))] }
            ChoiceBar(choices: choices, closeSide: self.closeSide).open()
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
