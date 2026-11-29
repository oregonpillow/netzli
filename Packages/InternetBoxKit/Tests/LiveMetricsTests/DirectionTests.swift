import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import LiveMetrics

/// 04 › Directions: which counter is the download, for each source. One mapping for the whole app.
@Suite("Directions")
struct DirectionTests {
    struct Row: Sendable, CustomTestStringConvertible {
        var source: CounterSource
        /// What the table says the download is.
        var download: String
        var testDescription: String { "\(source): ↓ is \(download)" }
    }

    static let table: [Row] = [
        Row(source: .internet, download: "RxBytes"),  // S1, S2: the router's internet interface
        Row(source: .accessPoint, download: "TxBytes"),  // S3: the router, sending to Wi-Fi devices
        Row(source: .bridge, download: "TxBytes"),  // S4: the router, towards the home network
        Row(source: .ethernetPort, download: "TxBytes"),  // S5: the router's port
        Row(source: .deviceLog, download: "RxBytes"),  // S6: the device
        Row(source: .station, download: "TxBytes"),  // S7: the router's access point
        Row(source: .usageTotals, download: "RxBytes"),  // S13: the device (08 › H8)
        Row(source: .vpnClient, download: "SentBytes"),  // WireGuard: the router's VPN server (08 › H17)
    ]

    @Test("Each row of the table", arguments: table)
    func row(_ row: Row) {
        let counters = row.source.counters(received: 1_000, sent: 20)
        let received = row.download == "RxBytes"
        #expect(counters == (received ? Counters(down: 1_000, up: 20) : Counters(down: 20, up: 1_000)))
        #expect(row.source.receivedIsDownload == received)
    }

    @Test("The table covers every source")
    func everySource() {
        #expect(Set(Self.table.map(\.source)) == Set(CounterSource.allCases))
    }

    @Test("History intervals")
    func historyIntervals() {
        #expect(CounterSource.internet.historyInterval == 10)
        #expect(CounterSource.ethernetPort.historyInterval == 15)
        #expect(CounterSource.deviceLog.historyInterval == 15)
        #expect(CounterSource.station.historyInterval == nil)
    }

    /// For the same phone, the device's event log (S6) and the access point's station stats (S7) count from opposite
    /// sides: S6's RxBytes is S7's TxBytes. Recorded a few seconds apart on the Internet Box 4.
    @Test("A device's log and its access point agree, in the app's directions")
    func logAndStation() async throws {
        let box = InternetBox(connection: DemoRouter(fixture: try DemoRouter.bundledFixture()))
        let stations = StationStats.list(in: try await box.wifi.stationStats(id: 1).body)
        let station = try #require(stations.first { $0.mac == "02:00:00:00:00:02" })
        let log = EventLogSample.list(in: try await box.events.log(mac: "02:00:00:00:00:02").body)
        let fromLog = CounterSource.deviceLog.counters(try #require(log.last))
        let fromStation = try #require(CounterSource.station.counters(station))
        #expect(fromLog.down > 100_000_000)
        #expect(fromLog.down > fromLog.up)
        #expect(abs(Double(fromLog.down - fromStation.down)) / Double(fromLog.down) < 0.001)
        #expect(abs(Double(fromLog.up - fromStation.up)) / Double(fromLog.up) < 0.001)
    }

    @Test("Counters from the typed models")
    func models() {
        let stats = NetDevStats(json: ["RxBytes": 5, "TxBytes": 9])
        #expect(CounterSource.accessPoint.counters(stats) == Counters(down: 9, up: 5))
        #expect(CounterSource.internet.counters(stats) == Counters(down: 5, up: 9))
        #expect(CounterSource.internet.counters(NetDevStats(json: ["RxBytes": 5])) == nil)
        let usage = UsageTotals.Amount(rxBytes: 8_464_171_732, txBytes: 256_672_912)
        #expect(CounterSource.usageTotals.counters(usage) == Counters(down: 8_464_171_732, up: 256_672_912))
        let sample = EventLogSample(timestamp: .now, rxBytes: 3, txBytes: 4)
        #expect(CounterSource.ethernetPort.counters(sample) == Counters(down: 4, up: 3))
    }
}
