//
//  NetworkStats.swift
//  Stripe
//
//  What the network page (NetworkPanel.swift) shows:
//
//  - Speeds, handed over by the network item as it reads them, for the last hour.
//  - Wi-Fi's signal and link (CoreWLAN), every ten seconds while an item is on
//    the bar, and with each refresh of an open page. The network's name isn't
//    read: macOS only gives it to apps allowed to see the Mac's location.
//  - When the Mac was offline.
//  - Data used today: the kernel's per-interface byte counts, kept in
//    network-usage.json so that a restart of Stripe doesn't lose the day.
//  - AppTraffic: which apps use the most, from `nettop`. Only while a page is open.
//  - PingTimes: how long the router and the internet take to answer, only while
//    a page with the ping tile is open.
//

import AppKit
import CoreWLAN
import SystemConfiguration

final class NetworkStats {
    static let shared = NetworkStats()

    struct Speed {
        let time: Date
        /// Bytes a second.
        let down: Double
        let up: Double
    }

    struct Signal {
        let time: Date
        let dBm: Int
    }

    struct WiFi {
        var name: String?
        var isOn = false
        /// Nil while not on a network.
        var dBm: Int?
        /// Megabits a second.
        var rate = 0.0
        var channel: Int?
        var band: String?
    }

    enum Connection: Equatable {
        case offline, wifi, wired
    }

    struct Outage {
        let start: Date
        /// Nil while it lasts.
        var end: Date?
    }

    /// Oldest first, an hour's worth.
    private(set) var speeds: [Speed] = []
    private(set) var signals: [Signal] = []
    private(set) var outages: [Outage] = []
    private var latestWiFi = WiFi()
    private var usage = NetworkUsage.load()

    static let keep: TimeInterval = 3600
    private static let interval: TimeInterval = 10

    private var interface: PrimaryInterface?
    private var timer: RepeatingTimer?
    private var activityObserver: NSObjectProtocol?
    private var users = 0
    private var ticks = 0
    /// CoreWLAN asks another process, so it's kept off the main thread.
    private static let wifiQueue = DispatchQueue(label: "com.ilfforever.stripe.wifi")
    private static var isRestarting = false

    /// Debug: "offline", "weak" or "wired" makes the page look so.
    var pretend = ""

    private init() {}

    /// Keeps the history coming while it's held, by an item or a page.
    final class Use {
        fileprivate init() {}
        deinit {
            DispatchQueue.main.async { NetworkStats.shared.release() }
        }
    }

    func use() -> Use {
        users += 1
        if users == 1 { start() }
        return Use()
    }

    private func release() {
        users = max(users - 1, 0)
        guard users == 0 else { return }
        timer?.invalidate()
        timer = nil
        activityObserver.map(NotificationCenter.default.removeObserver)
        activityObserver = nil
        interface?.stop()
        interface = nil
        endOutage()
        usage.save()
    }

    private func start() {
        let interface = PrimaryInterface()
        interface.onChange = { [weak self] in self?.noteConnection() }
        self.interface = interface
        noteConnection()
        // Wi-Fi drops while the Mac sleeps; that isn't an outage.
        activityObserver = NotificationCenter.default.addObserver(forName: BarActivity.didChange, object: nil, queue: .main) {
            [weak self] _ in self?.noteConnection()
        }
        tick()
        timer = RepeatingTimer(interval: NetworkStats.interval, tolerance: 2) { [weak self] in self?.tick() }
    }

    private func tick() {
        readWiFi()
        usage.advance(to: .now())
        ticks += 1
        if ticks % 30 == 1 { usage.save() } // a write every five minutes is plenty
    }

    // MARK: Now

    var wifi: WiFi {
        guard pretend == "weak" || pretend == "offline" else { return latestWiFi }
        var wifi = latestWiFi
        wifi.dBm = pretend == "weak" ? -78 : nil
        return wifi
    }

    var connection: Connection {
        switch pretend {
        case "offline": return .offline
        case "wired": return .wired
        default: return NetworkStats.connection(primary: interface?.name, wifi: latestWiFi)
        }
    }

    /// A VPN's tunnel ("utun4") is the primary interface while it's up: what it runs over is what counts.
    static func connection(primary: String?, wifi: WiFi) -> Connection {
        guard let primary = primary else { return .offline }
        if primary == wifi.name { return .wifi }
        return wifi.dBm != nil && !primary.hasPrefix("en") ? .wifi : .wired
    }

    var offlineSince: Date? {
        if pretend == "offline" { return Date(timeIntervalSinceNow: -151) }
        return outages.last.flatMap { $0.end == nil ? $0.start : nil }
    }

    /// Bytes received and sent today.
    var today: UInt64 {
        usage.advance(to: .now())
        return usage.bytes
    }

    /// The wired link's speed in bits a second; nil when the port doesn't report a real one.
    var wiredSpeed: UInt64? {
        guard let name = interface?.name, name.hasPrefix("en") else { return nil }
        return InterfaceCounters.read()[name].map { $0.bitsPerSecond }.flatMap { $0 >= 1_000_000 ? $0 : nil }
    }

    // MARK: Recording

    /// From the network item, each second. Several items report the same speeds; one is enough.
    func record(down: Double, up: Double) {
        let now = Date()
        if let last = speeds.last, now.timeIntervalSince(last.time) < 0.8 { return }
        speeds.append(Speed(time: now, down: down, up: up))
        // Trimmed a minute at a time, not a sample each second.
        if let first = speeds.first, now.timeIntervalSince(first.time) > NetworkStats.keep + 60 {
            speeds.removeAll { now.timeIntervalSince($0.time) > NetworkStats.keep }
        }
    }

    /// Reads Wi-Fi again; `done` is called on the main thread.
    func readWiFi(done: (() -> Void)? = nil) {
        NetworkStats.wifiQueue.async {
            let wifi = NetworkStats.currentWiFi()
            DispatchQueue.main.async {
                self.latestWiFi = wifi
                let now = Date()
                if let dBm = wifi.dBm, self.signals.last.map({ now.timeIntervalSince($0.time) > 5 }) ?? true {
                    self.signals.append(Signal(time: now, dBm: dBm))
                    self.signals.removeAll { now.timeIntervalSince($0.time) > NetworkStats.keep }
                }
                done?()
            }
        }
    }

    private static func currentWiFi() -> WiFi {
        guard let interface = CWWiFiClient.shared().interface() else { return WiFi() }
        var wifi = WiFi(name: interface.interfaceName, isOn: interface.powerOn())
        let dBm = interface.rssiValue()
        guard wifi.isOn, dBm < 0 else { return wifi } // 0: not on a network
        wifi.dBm = dBm
        wifi.rate = interface.transmitRate()
        if let channel = interface.wlanChannel() {
            wifi.channel = channel.channelNumber
            switch channel.channelBand {
            case .band2GHz: wifi.band = "2.4 GHZ"
            case .band5GHz: wifi.band = "5 GHZ"
            case .band6GHz: wifi.band = "6 GHZ"
            default: break
            }
        }
        return wifi
    }

    private func noteConnection() {
        let offline = interface?.name == nil && BarActivity.shared.isAwake
        if !offline {
            endOutage()
        } else if outages.last?.end != nil || outages.isEmpty {
            outages.append(Outage(start: Date()))
        }
        outages.removeAll { $0.end.map { Date().timeIntervalSince($0) > NetworkStats.keep } ?? false }
    }

    private func endOutage() {
        if let last = outages.indices.last, outages[last].end == nil { outages[last].end = Date() }
    }

    // MARK: Wi-Fi's switch

    /// Turns Wi-Fi off and on again, or just on when it's off.
    static func restartWiFi() {
        guard !isRestarting else { return }
        isRestarting = true
        wifiQueue.async {
            defer { DispatchQueue.main.async { isRestarting = false } }
            guard let interface = CWWiFiClient.shared().interface() else { return }
            do {
                if interface.powerOn() {
                    try interface.setPower(false)
                    Thread.sleep(forTimeInterval: 1)
                }
                try interface.setPower(true)
            } catch {
                print("network page: \(error)")
                // Never leave it off because one of the two calls failed.
                if !interface.powerOn() { try? interface.setPower(true) }
            }
        }
    }
}

/// How strong a Wi-Fi signal is, in words, bars and color.
enum SignalLevel: Int {
    case weak = 1, fair, good, excellent

    init(dBm: Int) {
        self = dBm >= -60 ? .excellent : dBm >= -67 ? .good : dBm >= -75 ? .fair : .weak
    }

    var name: String {
        switch self {
        case .weak: return "WEAK"
        case .fair: return "FAIR"
        case .good: return "GOOD"
        case .excellent: return "EXCELLENT"
        }
    }

    var color: NSColor {
        switch self {
        case .weak: return Accent.orange
        case .fair: return Accent.yellow
        case .good, .excellent: return Accent.green
        }
    }
}

// MARK: - Data used today

/// Each network port's byte counts since the Mac started, from the kernel.
struct InterfaceCounters {
    let bytes: UInt64
    let bitsPerSecond: UInt64

    static func read() -> [String: InterfaceCounters] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return [:] }
        size += 4096 // room for a port that appears in between
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0 else { return [:] }
        var result: [String: InterfaceCounters] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= size {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                    let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(info.ifm_index), &name) != nil {
                        result[String(cString: name)] = InterfaceCounters(bytes: info.ifm_data.ifi_ibytes &+ info.ifm_data.ifi_obytes,
                                                                          bitsPerSecond: info.ifm_data.ifi_baudrate)
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return result
    }
}

/// The day's running total, from byte counts that start over with the Mac.
struct NetworkUsage: Codable, Equatable {
    /// The counts at one moment.
    struct Reading {
        let time: Date
        /// Changes each time the Mac starts.
        let boot: String
        let bootTime: Date
        /// Per physical port ("en0"): a VPN's tunnel would count its traffic a second time.
        let counts: [String: UInt64]

        static func now() -> Reading {
            var started = timeval()
            var size = MemoryLayout<timeval>.size
            sysctlbyname("kern.boottime", &started, &size, nil, 0)
            return Reading(time: Date(), boot: PerformanceStats.sysctlString("kern.bootsessionuuid") ?? "",
                           bootTime: Date(timeIntervalSince1970: TimeInterval(started.tv_sec)),
                           counts: InterfaceCounters.read().filter { $0.key.hasPrefix("en") }.mapValues { $0.bytes })
        }
    }

    private(set) var bytes: UInt64 = 0
    private var time: Date?
    private var boot = ""
    private var counts: [String: UInt64] = [:]

    mutating func advance(to now: Reading, calendar: Calendar = .current) {
        let sameDay = time.map { calendar.isDate($0, inSameDayAs: now.time) } ?? false
        // Seen a moment ago, so that what came since belongs to a day that has just begun.
        let recent = time.map { now.time.timeIntervalSince($0) < 600 } ?? false
        if !sameDay { bytes = 0 }
        if boot == now.boot, time != nil {
            if sameDay || recent {
                for (name, count) in now.counts {
                    let before = counts[name] ?? 0
                    bytes += count >= before ? count - before : count
                }
            }
        } else if calendar.isDate(now.bootTime, inSameDayAs: now.time) {
            // The Mac started today: everything it has counted is today's.
            bytes += now.counts.values.reduce(0, +)
        }
        // A port that's unplugged for a while keeps its last count.
        counts = boot == now.boot ? counts.merging(now.counts) { $1 } : now.counts
        boot = now.boot
        time = now.time
    }

    private static let path = appSupportDirectory + "/network-usage.json"

    static func load() -> NetworkUsage {
        path.fileData.flatMap { try? JSONDecoder().decode(NetworkUsage.self, from: $0) } ?? NetworkUsage()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(atPath: appSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: URL(fileURLWithPath: NetworkUsage.path), options: .atomic)
    }
}

// MARK: - Apps

/// Network use per app, grouped by the app each process belongs to.
final class AppTraffic {
    struct Usage {
        let name: String
        let icon: NSImage?
        /// Bytes a second, received and sent.
        let speed: Double
    }

    private var previous: [pid_t: UInt64] = [:]
    private var previousTime: Date?
    private var owners: [pid_t: (String, String)?] = [:]

    /// Busiest first; the first call only takes a baseline. Takes about a second,
    /// so off the main thread, one call at a time.
    func sample(limit: Int) -> [Usage] {
        let current = AppTraffic.counts(in: Command.output("/usr/bin/nettop",
                                                           ["-P", "-x", "-L", "1", "-t", "external", "-J", "bytes_in,bytes_out"]))
        let now = Date()
        let elapsed = previousTime.map { now.timeIntervalSince($0) } ?? 0
        var byApp: [String: (speed: Double, path: String)] = [:]
        for (pid, bytes) in current where pid != getpid() {
            guard elapsed > 0, let before = previous[pid], bytes > before else { continue }
            if owners[pid] == nil { owners[pid] = .some(AppEnergy.app(of: pid)) }
            guard let (name, path) = owners[pid] ?? nil else { continue }
            byApp[name, default: (0, path)].speed += Double(bytes - before) / elapsed
        }
        previous = current
        previousTime = now
        owners = owners.filter { current[$0.key] != nil }
        // Under half a KB a second is only keeping a connection open.
        return byApp.filter { $0.value.speed >= 512 }.sorted { $0.value.speed > $1.value.speed }.prefix(limit).map {
            Usage(name: $0.key, icon: AppEnergy.icon(for: $0.value.path), speed: $0.value.speed)
        }
    }

    /// Bytes so far per process, from lines like "Google Chrome H.79833,5215636,3786350,".
    static func counts(in output: String) -> [pid_t: UInt64] {
        var result: [pid_t: UInt64] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 4, let received = UInt64(fields[fields.count - 3]), let sent = UInt64(fields[fields.count - 2]),
                  let pid = fields[fields.count - 4].split(separator: ".").last.flatMap({ pid_t($0) }) else { continue }
            result[pid, default: 0] += received + sent
        }
        return result
    }
}

// MARK: - Ping

/// Milliseconds the router and the internet (1.1.1.1, Cloudflare) take to answer; nil when they don't.
struct PingTimes {
    let router: Double?
    let internet: Double?

    /// Takes up to a second: off the main thread.
    static func measure() -> PingTimes {
        var internet: Double?
        let group = DispatchGroup()
        DispatchQueue.global(qos: .utility).async(group: group) { internet = ping("1.1.1.1") }
        let router = routerAddress.flatMap(ping)
        group.wait()
        return PingTimes(router: router, internet: internet)
    }

    private static var routerAddress: String? {
        (SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any])?["Router"] as? String
    }

    private static func ping(_ host: String) -> Double? {
        milliseconds(in: Command.output("/sbin/ping", ["-c", "1", "-t", "1", host]))
    }

    /// From "64 bytes from 1.1.1.1: icmp_seq=0 ttl=57 time=7.513 ms".
    static func milliseconds(in output: String) -> Double? {
        guard let start = output.range(of: "time=")?.upperBound else { return nil }
        return Double(output[start...].prefix { $0.isNumber || $0 == "." })
    }
}

private enum Command {
    /// What a command prints, once it ends; empty if it can't run.
    static func output(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
