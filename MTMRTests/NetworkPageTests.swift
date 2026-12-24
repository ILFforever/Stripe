//
//  NetworkPageTests.swift
//  Stripe
//
//  The network page's options, figures, and the day's data count.
//

import Foundation
import Testing

@Suite struct NetworkPageTests {
    @Test func optionsAndRanges() {
        func options(_ json: String) -> NetworkOptions? {
            guard case let .network(options)? = json.data(using: .utf8)?.barItemDefinitions()?.first?.type else { return nil }
            return options
        }
        let plain = options(#"[ { "type": "network", "flip": true } ]"#)
        #expect(plain?.flip == true && plain?.units == "dynamic" && plain?.holdAction == .details)
        #expect(plain?.panel == NetworkPanelOptions())
        let set = options(#"[ { "type": "network", "holdOpens": "nothing", "panelTiles": ["ping", "nonsense"], "panelGraphShows": "signal", "panelGraphMinutes": 500 } ]"#)
        #expect(set?.holdAction == .nothing && set?.panel.tiles == [.ping] && set?.panel.graphShows == .signal)
        #expect(set?.panel.graphMinutes == 10) // out of range: the default stays
    }

    @Test func connectionKind() {
        let on = NetworkStats.WiFi(name: "en0", isOn: true, dBm: -50), idle = NetworkStats.WiFi(name: "en0", isOn: true)
        #expect(NetworkStats.connection(primary: nil, wifi: on) == .offline)
        #expect(NetworkStats.connection(primary: "en0", wifi: on) == .wifi)
        #expect(NetworkStats.connection(primary: "en7", wifi: on) == .wired)
        #expect(NetworkStats.connection(primary: "utun4", wifi: on) == .wifi)
        #expect(NetworkStats.connection(primary: "utun4", wifi: idle) == .wired)
    }

    @Test func everyTileFitsTheBar() {
        let all = Set(NetworkPanelOptions.Tile.allCases)
        let full = NetworkPanelContent.fit(all, button: false, in: 1004)
        #expect(full.dropped.isEmpty && (full.graph ?? 0) >= 140)
        #expect(NetworkPanelContent.fit(NetworkPanelOptions.defaultTiles, button: false, in: 1004).graph == 297)
        // A narrower bar loses the apps first, and the signal and graph never.
        #expect(NetworkPanelContent.fit(all, button: false, in: 900).dropped == [.apps])
        #expect(NetworkPanelContent.fit(all, button: false, in: 400).dropped.isDisjoint(with: [.signal, .graph]))
    }

    @Test func figures() {
        let fast = NetworkPanelContent.speeds(down: 4.2 * 1_048_576, up: 0.3 * 1_048_576)
        #expect(fast.down == "4.2" && fast.up == "0.3" && fast.unit == "MB/S")
        let slow = NetworkPanelContent.speeds(down: 0, up: 500 * 1024)
        #expect(slow.down == "0.0" && slow.up == "500" && slow.unit == "KB/S")
        #expect(NetworkPanelContent.speeds(down: 1000 * 1024, up: 0).unit == "MB/S")
        #expect(NetworkPanelContent.size(6.8 * 1_073_741_824) == ("6.8", "GB"))
        #expect(PingTimes.milliseconds(in: "64 bytes from 1.1.1.1: icmp_seq=0 ttl=57 time=7.513 ms") == 7.513)
        #expect(PingTimes.milliseconds(in: "Request timeout for icmp_seq 0") == nil)
    }

    @Test func appCounts() {
        let output = ",bytes_in,bytes_out,\nGoogle Chrome H.79833,100,20,\nio.tailscale.ip.61190,5,6,\nodd, name.12,1,2,\n"
        #expect(AppTraffic.counts(in: output) == [79833: 120, 61190: 11, 12: 3])
    }

    @Test func graphHoldsThenBreaks() {
        let values = NetworkGraphView.averages([(1, 10), (1.5, 20), (4, 8)], from: 0, step: 2, count: 8, holding: 5)
        #expect(values == [nil, 15, 8, 8, 8, nil, nil, nil])
    }

    @Test func todaysData() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 86400))
        func reading(_ hours: Double, _ boot: String, bootedAt: Double, _ counts: [String: UInt64]) -> NetworkUsage.Reading {
            NetworkUsage.Reading(time: day.addingTimeInterval(hours * 3600), boot: boot,
                                 bootTime: day.addingTimeInterval(bootedAt * 3600), counts: counts)
        }
        var usage = NetworkUsage()
        // First seen on a Mac started yesterday: counting begins now.
        usage.advance(to: reading(9, "a", bootedAt: -20, ["en0": 1000]), calendar: calendar)
        #expect(usage.bytes == 0)
        usage.advance(to: reading(12, "a", bootedAt: -20, ["en0": 1500, "en7": 40]), calendar: calendar)
        #expect(usage.bytes == 540)
        // Restarted: the counts start over, the day goes on.
        usage.advance(to: reading(14, "b", bootedAt: 13, ["en0": 60]), calendar: calendar)
        #expect(usage.bytes == 600)
        // Just past midnight, then a day nobody watched begin.
        usage.advance(to: reading(23.95, "b", bootedAt: 13, ["en0": 100]), calendar: calendar)
        usage.advance(to: reading(24.05, "b", bootedAt: 13, ["en0": 130]), calendar: calendar)
        #expect(usage.bytes == 30)
        usage.advance(to: reading(60, "b", bootedAt: 13, ["en0": 9000]), calendar: calendar)
        #expect(usage.bytes == 0)
    }
}
