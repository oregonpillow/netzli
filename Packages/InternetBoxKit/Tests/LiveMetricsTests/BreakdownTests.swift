import Foundation
import InternetBoxKit
import Testing

@testable import LiveMetrics

/// 01 › Live, *Breakdown*: the parts' speeds over time, for the stacked chart.
@Suite("Breakdown")
struct BreakdownTests {
    typealias Point = Series<Counters>.Point

    static let start = Date(timeIntervalSinceReferenceDate: 816_000_000)
    static func date(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    /// The access points of the tested box: 5 GHz, 2.4 GHz and the guest network.
    static let accessPoints = [
        WiFiAccessPointInfo(name: "wl0", isGuest: false, radio: "wifi0_bcm", band: .fiveGHz),
        WiFiAccessPointInfo(name: "wl1", isGuest: false, radio: "wifi1_bcm", band: .twoPointFourGHz),
        WiFiAccessPointInfo(name: "wlguest2", isGuest: true, radio: "wifi1_bcm", band: .twoPointFourGHz),
    ]

    static let parts: [LiveSnapshot.Part] = [.wired, .wifi(.twoPointFourGHz), .wifi(.fiveGHz), .guest]

    /// A port's history every 15 s, from 0 to 60 s, at `mbps`.
    static func portHistory(mbps: Int64) -> Series<Counters> {
        var series = Series<Counters>()
        series.addHistory(
            stride(from: 0, through: 60, by: 15).map { seconds in
                Point(
                    routerTime: date(Double(seconds)), interval: 15, offset: 0,
                    value: Counters(down: Int64(seconds) * mbps * 125_000, up: 0))
            })
        return series
    }

    /// An access point's samples every 5 s at `kbps`, at the given seconds.
    static func accessPoint(kbps: Int64, at seconds: [Int]) -> Series<Counters> {
        var series = Series<Counters>()
        for (index, second) in seconds.enumerated() {
            let value = Counters(down: Int64(second) * kbps * 125, up: Int64(second) * 125)
            series.add(
                Point(at: Moment(time: Double(second), date: date(Double(second))), interval: 5, value: value),
                startsRun: index == 0)
        }
        return series
    }

    static func snapshot(wl0: [Int] = Array(stride(from: 20, through: 60, by: 5)), ports: Bool = true) -> LiveSnapshot {
        var snapshot = LiveSnapshot()
        snapshot.accessPoints = accessPoints
        let all = Array(stride(from: 20, through: 60, by: 5))
        snapshot.interfaces["wl0"] = accessPoint(kbps: 1_000, at: wl0)
        snapshot.interfaces["wl1"] = accessPoint(kbps: 100, at: all)
        snapshot.interfaces["wlguest2"] = accessPoint(kbps: 0, at: all)
        if ports {
            snapshot.ports["ETH3"] = LiveSnapshot.Port()
            snapshot.ports["ETH3"]?.traffic = portHistory(mbps: 8)
            snapshot.ports["ETH4"] = LiveSnapshot.Port()
            snapshot.ports["ETH4"]?.traffic = portHistory(mbps: 1)
        }
        return snapshot
    }

    @Test("Each part's speed every 5 s, where every part has one; wired adds up the ports")
    func chart() {
        let points = Self.snapshot().breakdownChart(Self.parts, now: Self.date(62), step: 5)
        // The access points' first pair ends at 25 s.
        #expect(Set(points.map(\.date)) == Set(stride(from: 25, through: 60, by: 5).map { Self.date(Double($0)) }))
        #expect(points.count == 8 * 4)
        let first = points.prefix(4)
        #expect(first.map(\.part) == Self.parts)
        #expect(first.map(\.speed.down) == [9_000_000, 100_000, 1_000_000, 0])
        #expect(first.map(\.speed.up) == [0, 1_000, 1_000, 1_000])
        #expect(Set(points.map(\.segment)) == [0])
    }

    @Test("Where a part has no speed, e.g. across a gap, nothing is drawn, and a new segment starts")
    func gap() {
        let points = Self.snapshot(wl0: [20, 25, 30, 35, 55, 60]).breakdownChart(
            Self.parts, now: Self.date(60), step: 5)
        let dates = points.filter { $0.part == .wired }.map(\.date)
        #expect(dates == [25, 30, 35, 60].map { Self.date(Double($0)) })
        #expect(points.filter { $0.date == Self.date(60) }.map(\.segment) == [1, 1, 1, 1])
    }

    @Test("A filter shows some parts; wired without a port with a link is left out; access points not read yet hold it")
    func parts() {
        let wifi = Self.snapshot().breakdownChart([.wifi(.fiveGHz)], now: Self.date(60), step: 5)
        #expect(wifi.count == 8 && wifi.allSatisfy { $0.part == .wifi(.fiveGHz) && $0.speed.down == 1_000_000 })

        let withoutPorts = Self.snapshot(ports: false).breakdownChart(Self.parts, now: Self.date(60), step: 5)
        #expect(Set(withoutPorts.map(\.part)) == [.wifi(.twoPointFourGHz), .wifi(.fiveGHz), .guest])

        var unread = Self.snapshot()
        unread.interfaces["wlguest2"] = nil
        #expect(unread.breakdownChart(Self.parts, now: Self.date(60), step: 5).isEmpty)
        #expect(Self.snapshot().breakdownChart([], now: Self.date(60), step: 5).isEmpty)
    }
}

/// 01 › Devices: the list's speeds and its *Activity* sort; 01 › Live, *Top devices*: ports named after their device.
@Suite("Devices' speeds")
struct DeviceSpeedTests {
    static func device(_ mac: String, interface: String, connected: Bool = true) -> DeviceSummary {
        DeviceSummary(json: ["Key": .string(mac), "InterfaceName": .string(interface), "Active": .bool(connected)])
    }

    static func port(_ macs: [String], mbps: Int64) -> LiveSnapshot.Port {
        var port = LiveSnapshot.Port()
        port.status = EthernetPortStatus(
            name: "", json: ["NetDevState": "up", "LLinks": .array(macs.map { ["Key": .string($0)] })])
        port.traffic = BreakdownTests.portHistory(mbps: mbps)
        return port
    }

    @Test("Wi-Fi devices on the main networks, and wired devices alone on their port; not guests, not shared ports")
    func speeds() throws {
        var snapshot = LiveSnapshot()
        snapshot.ports["ETH3"] = Self.port(["AA:00:00:00:00:03", "AA:00:00:00:00:99"], mbps: 8)
        snapshot.ports["ETH4"] = Self.port(["AA:00:00:00:00:04", "AA:00:00:00:00:05"], mbps: 1)
        let stats = try #require(StationStats(json: ["MACAddress": "AA:00:00:00:00:01", "TxBytes": 0, "RxBytes": 0]))
        snapshot.stations["AA:00:00:00:00:01"] = LiveSnapshot.Station(
            accessPoint: "wl0", band: .fiveGHz, stats: stats, lastSeen: BreakdownTests.date(60))
        snapshot.stations["AA:00:00:00:00:01"]?.traffic = BreakdownTests.accessPoint(kbps: 500, at: [50, 55, 60])
        let devices = [
            Self.device("AA:00:00:00:00:01", interface: "wl0"),
            Self.device("aa:00:00:00:00:02", interface: "wlguest2"),
            // The other device behind ETH3 isn't connected: this one is alone there.
            Self.device("AA:00:00:00:00:03", interface: "ETH3"),
            Self.device("AA:00:00:00:00:99", interface: "ETH3", connected: false),
            Self.device("AA:00:00:00:00:04", interface: "ETH4"),
            Self.device("AA:00:00:00:00:05", interface: "ETH4"),
        ]
        let speeds = snapshot.speeds(of: devices, now: BreakdownTests.date(60))
        #expect(speeds.keys.sorted() == ["AA:00:00:00:00:01", "AA:00:00:00:00:03"])
        #expect(speeds["AA:00:00:00:00:01"]?.down == 500_000)
        #expect(speeds["AA:00:00:00:00:03"]?.down == 8_000_000)

        let connected = Set(devices.filter(\.isConnected).compactMap(\.mac))
        #expect(snapshot.devices(behind: "eth3", connected: connected) == ["AA:00:00:00:00:03"])
        #expect(snapshot.devices(behind: "ETH4", connected: nil).count == 2)
        #expect(snapshot.devices(behind: "ETH9", connected: nil).isEmpty)
    }
}
