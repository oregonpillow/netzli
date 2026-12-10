import DemoRouter
import Foundation
import Testing

@testable import InternetBoxKit

/// The typed models of Live's sources (04 › Sources), from the answers recorded on the Internet Box 4, and from event
/// payloads written after the router's (event channels aren't recorded: 07 › P0.5).
@Suite("Live models")
struct LiveModelTests {
    static func date(_ text: String) throws -> Date {
        try Date(text, strategy: .iso8601)
    }

    @Test("The router's clock")
    func routerClock() async throws {
        #expect(RouterClock.parse("Mon, 23 Nov 2026 21:32:20 GMT+0100") == (try Self.date("2026-11-23T20:32:20Z")))
        #expect(RouterClock.parse("Sun, 28 Jun 2026 01:02:03 GMT+0200") == (try Self.date("2026-06-27T23:02:03Z")))
        #expect(RouterClock.parse("Tue, 01 Dec 2026 10:00:00 GMT-0530") == (try Self.date("2026-12-01T15:30:00Z")))
        #expect(RouterClock.parse("Tue, 01 Dec 2026 10:00:00 GMT") == (try Self.date("2026-12-01T10:00:00Z")))
        #expect(RouterClock.parse("Tue, 01 Dec 2026 10:00:00") == (try Self.date("2026-12-01T10:00:00Z")))
        for wrong in ["", "yesterday", "Tue, 01 Foo 2026 10:00:00 GMT", "Tue, 01 Dec 2026 10:00 GMT+0100"] {
            #expect(RouterClock.parse(wrong) == nil, "\(wrong)")
        }

        let box = try RecordedAnswerTests.box()
        let time = RouterClock.date(in: try await box.sysbus.time().body)
        #expect(time == (try Self.date("2026-11-23T20:32:20Z")))
    }

    @Test("Event logs: the internet's, a port's and a Wi-Fi device's")
    func eventLogs() async throws {
        let box = try RecordedAnswerTests.box()
        let internet = EventLogSample.list(in: try await box.devices.networkXT().body, interface: "veip0")
        // 100 samples, one of which has an empty "veip0": a quirk of the router (04 › Sources).
        #expect(internet.count == 99)
        #expect(internet.first?.timestamp == (try Self.date("2026-11-23T20:15:40Z")))
        #expect(internet.last?.rxBytes == 458_434_515_928)
        #expect(internet.last?.txBytes == 510_042_975_625)
        #expect(zip(internet, internet.dropFirst()).allSatisfy { $0.timestamp < $1.timestamp })
        #expect(internet.allSatisfy { $0.signalDBm == nil })
        #expect(EventLogSample.list(in: try await box.devices.networkXT().body, interface: "eth9").isEmpty)

        let port = EventLogSample.list(in: try await box.events.log(mac: "ETH3").body)
        #expect(port.count == 72)
        #expect(port.last?.txBytes == 17_876_636_070)
        #expect(port.last?.rxBytes == 733_594_598)

        let phone = EventLogSample.list(in: try await box.events.log(mac: "02:00:00:00:00:07").body)
        #expect(phone.count == 100)
        #expect(phone.last?.rxBytes == 10_627_120)
        #expect(phone.last?.signalDBm == -58)
        #expect(phone.last?.signalNoiseRatio == 29)
        #expect(phone.last?.noiseDBm == -87)

        // A device that wasn't connected: the router keeps no samples.
        #expect(EventLogSample.list(in: try await box.events.log(mac: "02:00:00:00:00:0f").body).isEmpty)
        #expect(EventLogSample(json: ["Timestamp": "2026-11-23T20:15:40Z", "RxBytes": 1]) == nil)
    }

    @Test("Devices on the access points")
    func stations() async throws {
        let box = try RecordedAnswerTests.box()
        let fiveGHz = StationStats.list(in: try await box.wifi.stationStats(id: 0).body)
        let phone = try #require(fiveGHz.first)
        #expect(phone.mac == "02:00:00:00:00:07")
        #expect(phone.isActive)
        #expect(phone.downlinkRateKbps == 720_580)
        #expect(phone.uplinkRateKbps == 172_050)
        #expect(phone.standard == "ax")
        #expect(phone.wifiGeneration == 6)
        #expect(phone.channelWidth == "80MHz")
        #expect(phone.connectedSeconds == 1788)
        #expect(phone.txBytes != nil && phone.rxBytes != nil)

        // The phone moved to 5 GHz a moment ago: 2.4 GHz still lists it, as not active.
        let twoGHz = StationStats.list(in: try await box.wifi.stationStats(id: 1).body)
        #expect(twoGHz.map(\.mac) == ["02:00:00:00:00:02", "02:00:00:00:00:06", "02:00:00:00:00:07"])
        #expect(twoGHz.map(\.isActive) == [true, true, false])
        #expect(twoGHz.first?.signalQuality == .excellent)
        #expect(StationStats(json: ["Active": true]) == nil)
        #expect(StationStats(json: ["MACAddress": "aa:bb:cc:dd:ee:ff"])?.mac == "AA:BB:CC:DD:EE:FF")
    }

    @Test("A device on the guest Wi-Fi: the same fields as on the main Wi-Fi (08 › H29)")
    func guestStation() async throws {
        let box = try RecordedAnswerTests.box()
        let guests = StationStats.list(in: try await box.wifi.stationStats(accessPoint: "wlguest2").body)
        let phone = try #require(guests.first)
        #expect(guests.count == 1)
        #expect(phone.mac == "02:00:00:00:00:01")
        #expect(phone.isActive)
        #expect(phone.downlinkRateKbps == 216_660)
        #expect(phone.uplinkRateKbps == 229_410)
        #expect(phone.signalDBm == -58)
        #expect(phone.signalQuality == .good)
        #expect(phone.standard == "ax")
        #expect(phone.channelWidth == "20MHz")
        #expect(phone.connectedSeconds == 264)
        #expect(phone.txBytes == 70_116)
        #expect(phone.rxBytes == 166_081)
    }

    @Test("Access point and radio names: letters, digits and _, so they can't reach another function")
    func names() {
        #expect(InternetBox.WiFi.isInterfaceName("wl0"))
        #expect(InternetBox.WiFi.isInterfaceName("wlguest2"))
        #expect(InternetBox.WiFi.isInterfaceName("vap5g0priv"))
        #expect(InternetBox.WiFi.isInterfaceName("wifi1_bcm"))
        #expect(InternetBox.WiFi.isInterfaceName("rad6g0"))
        #expect(!InternetBox.WiFi.isInterfaceName(""))
        #expect(!InternetBox.WiFi.isInterfaceName("wl0:getMIBs"))
        #expect(!InternetBox.WiFi.isInterfaceName("wl0/../x"))
        #expect(!InternetBox.WiFi.isInterfaceName("wl-1"))
        #expect(!InternetBox.WiFi.isInterfaceName("wlé"))
    }

    @Test("Wi-Fi radios")
    func radios() async throws {
        let box = try RecordedAnswerTests.box()
        let fiveGHz = RadioStatus(json: try await box.wifi.radio(id: 0).body)
        #expect(fiveGHz.band == .fiveGHz)
        #expect(fiveGHz.channel == 52)
        #expect(fiveGHz.channelWidth == "160MHz")
        #expect(fiveGHz.channelWidthSetting == "Auto")
        #expect(fiveGHz.channelLoad == 3)
        #expect(fiveGHz.interference == 0)
        #expect(fiveGHz.isAutoChannel == true)
        #expect(fiveGHz.isSearchingChannel == false)
        #expect(
            fiveGHz.possibleChannels == [
                36, 40, 44, 48, 52, 56, 60, 64, 100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 140,
            ])

        let twoGHz = RadioStatus(json: try await box.wifi.radio(id: 1).body)
        #expect(twoGHz.band == .twoPointFourGHz)
        #expect(twoGHz.channel == 13)
        #expect(twoGHz.channelWidthSetting == "20MHz")
        #expect(twoGHz.possibleChannels == Array(1...13))
        #expect(twoGHz.channelLoad == 11)
        #expect(twoGHz.noiseDBm == -95)
        #expect(twoGHz.isAutoChannel == false)
        #expect(twoGHz.status == "Up")
        #expect(twoGHz.isEnabled == true)
        #expect(twoGHz.connectedDevices == 2)
    }

    @Test("A band that's off: its setting, and its status, which may lag (wifi.py: set_band_enabled)")
    func bandOff() {
        let off = RadioStatus(json: ["PersistentEnable": false, "Enable": false, "RadioStatus": "Down"])
        #expect(off.isEnabled == false && off.status == "Down")
        let comingUp = RadioStatus(json: ["PersistentEnable": true, "Enable": true, "RadioStatus": "Down"])
        #expect(comingUp.isEnabled == true && comingUp.status == "Down")
        #expect(RadioStatus(json: ["Enable": false]).isEnabled == false, "without PersistentEnable")
        #expect(RadioStatus(json: ["RadioStatus": "Up"]).isEnabled == nil)
    }

    @Test("Ethernet ports and the devices behind them")
    func ports() async throws {
        let box = try RecordedAnswerTests.box()
        let single = EthernetPortStatus(name: "ETH3", json: try await box.lan.ethernetPort(3).body)
        #expect(single.name == "ETH3")
        #expect(single.isUp)
        #expect(single.bitRateMbps == 1000)
        #expect(single.duplex == "Full")
        #expect(single.macs == ["02:00:00:00:00:10"])

        let shared = EthernetPortStatus(name: "ETH4", json: try await box.lan.ethernetPort(4).body)
        #expect(shared.bitRateMbps == 10_000)
        #expect(shared.macs.count > 1)

        let empty = EthernetPortStatus(name: "ETH0", json: try await box.lan.ethernetPort(0).body)
        #expect(!empty.isUp)
        #expect(empty.bitRateMbps == 0)
        #expect(empty.duplex == nil)
        #expect(empty.macs.isEmpty)

        #expect(EthernetPortStatus.number(of: "ETH3") == 3)
        #expect(EthernetPortStatus.number(of: "eth10") == 10)
        #expect(EthernetPortStatus.number(of: "wl0") == nil)
    }

    @Test("Data used by Wi-Fi devices")
    func usage() async throws {
        let box = try RecordedAnswerTests.box()
        let devices = try #require(try await box.devices.get(expression: "lan and not self").status?.arrayValue)
        func usage(_ mac: String) -> UsageTotals? {
            devices.first { $0["Key"]?.stringValue == mac }.flatMap(UsageTotals.init(device:))
        }
        let phone = try #require(usage("02:00:00:00:00:07"))
        #expect(phone.day == UsageTotals.Amount(rxBytes: 8_464_171_732, txBytes: 256_672_912))
        #expect(phone.week?.rxBytes == 8_470_857_991)
        #expect(phone.month?.txBytes == 257_746_501)
        // A wired device has none.
        #expect(usage("02:00:00:00:00:0C") == nil)
        #expect(UsageTotals(device: ["Bandwidth": [["Id": "Last1Day"]]]) == nil)
        // The device list has them, from the same answer.
        let summary = try await box.devices.summary()
        #expect(summary.first { $0.mac == "02:00:00:00:00:07" }?.usage == phone)
        #expect(summary.first { $0.mac == "02:00:00:00:00:0C" }.map { $0.usage == nil } == true)
    }

    /// A `sysinfo` event, as in 04 › Examples.
    static let sysinfo: JSONValue = [
        "data": [
            "handler": "Devices.Device.HGW",
            "object": [
                "attributes": [
                    "HGW": [
                        "Timestamp": "2026-11-22T16:56:09Z", "uptime": 247_301, "loadaverage_1min": 156_992,
                        "loadaverage_5min": 150_336, "loadaverage_15min": 150_176, "totalram": 1_001_700_000,
                        "freeram": 323_548_000, "sharedram": 5_256_000, "bufferram": 40_004_000,
                        "cachedram": 125_024_000, "totalswap": 0, "procs": 303, "mem_unit": 1,
                    ]
                ],
                "reason": "sysinfo",
            ],
        ]
    ]

    /// A `cpu` event, as in 04 › Examples.
    static let cpu: JSONValue = [
        "data": [
            "handler": "Devices.Device.HGW",
            "object": [
                "attributes": [
                    "HGW": [
                        "cpu": [
                            "Timestamp": "2026-11-22T17:08:39Z", "User": 2, "Nice": 0, "System": 2, "Idle": 96,
                            "IOwait": 0, "Irq": 0, "Softirq": 0, "Steal": 0, "Guest": 0, "Guest_nice": 0, "Total": 4,
                        ],
                        "cpu1": ["Timestamp": "2026-11-22T17:08:39Z", "User": 5, "System": 3, "Idle": 92, "Total": 8],
                        "cpu0": ["Timestamp": "2026-11-22T17:08:39Z", "User": 1, "System": 1, "Idle": 98],
                        "cpu10": ["Timestamp": "2026-11-22T17:08:39Z", "Total": 1],
                    ]
                ],
                "reason": "cpu",
            ],
        ]
    ]

    @Test("The router's health from its events")
    func healthEvents() throws {
        let sysinfo = try #require(RouterEvent(json: Self.sysinfo)?.systemInfo)
        #expect(sysinfo.timestamp == (try Self.date("2026-11-22T16:56:09Z")))
        #expect(sysinfo.uptime == 247_301)
        // ÷ 65536: 2.40, 2.29, 2.29.
        #expect(abs((sysinfo.load1 ?? 0) - 2.3955) < 0.0001)
        #expect(abs((sysinfo.load5 ?? 0) - 2.2939) < 0.0001)
        #expect(abs((sysinfo.load15 ?? 0) - 2.2915) < 0.0001)
        #expect(sysinfo.totalRAM == 1_001_700_000)
        #expect(sysinfo.processes == 303)
        // Used: total − free − cached − buffered.
        let used = Double(1_001_700_000 - 323_548_000 - 125_024_000 - 40_004_000) / 1_001_700_000
        #expect(abs((sysinfo.memoryUsedFraction ?? 0) - used) < 0.0001)
        #expect(RouterEvent(json: Self.sysinfo)?.cpu == nil)
        let units = SystemInfo(json: ["mem_unit": 1024, "totalram": 1000, "freeram": 500])
        #expect(units.totalRAM == 1_024_000)
        #expect(units.memoryUsedFraction == 0.5)

        let cpu = try #require(RouterEvent(json: Self.cpu)?.cpu)
        #expect(cpu.all?.busy == 4)
        #expect(cpu.all?.user == 2)
        #expect(cpu.cores.map(\.name) == ["cpu0", "cpu1", "cpu10"])
        // Without Total, busy is what isn't idle.
        #expect(cpu.cores.map(\.busy) == [2, 8, 1])
        #expect(RouterEvent(json: Self.cpu)?.systemInfo == nil)
    }

    @Test("A channel's answer")
    func batches() throws {
        let opened = try RouterAnswer(checking: ["status": ["channelid": 42, "events": []]])
        #expect(EventBatch(answer: opened) == EventBatch(channelID: 42, events: []))

        let polled = try RouterAnswer(
            checking: ["status": ["channelid": 42, "events": [Self.sysinfo, ["data": "nothing"], Self.cpu]]])
        let batch = EventBatch(answer: polled)
        #expect(batch.channelID == 42)
        #expect(batch.events.map(\.reason) == ["sysinfo", "cpu"])
        #expect(batch.events.map(\.handler) == ["Devices.Device.HGW", "Devices.Device.HGW"])
        #expect(RouterEvent(json: ["data": ["handler": "NMC.Wifi"]]) == nil)
    }
}
