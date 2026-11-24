import Foundation
import InternetBoxKit

/// Traffic in the two directions the app shows everywhere (04 › Directions): ↓ download, towards the devices at home,
/// and ↑ upload, away from them. Counters in bytes, or speeds in bits per second.
public struct Traffic<Amount: Sendable & Hashable>: Sendable, Hashable {
    public var down: Amount
    public var up: Amount

    public init(down: Amount, up: Amount) {
        self.down = down
        self.up = up
    }
}

extension Traffic: Codable where Amount: Codable {}

/// Byte counters, in the app's directions.
public typealias Counters = Traffic<Int64>
/// A speed in bits per second, in the app's directions.
public typealias Speed = Traffic<Double>

/// Where counters come from, and so which of them is the download (04 › Directions): the sources count from different
/// sides. One mapping for the whole app.
public enum CounterSource: Sendable, CaseIterable {
    /// S1, S2: the router's internet interface, e.g. `veip0`.
    case internet
    /// S3: a Wi-Fi access point, sending to Wi-Fi devices.
    case accessPoint
    /// S4: the home network's bridge.
    case bridge
    /// S5: an Ethernet port of the router.
    case ethernetPort
    /// S6: a Wi-Fi device's event log, which counts from the device's side.
    case deviceLog
    /// S7: the access point's counters for each device.
    case station
    /// S13: a Wi-Fi device's data used, from the device's side (08 › H8).
    case usageTotals
    /// A WireGuard client of the router's VPN server (`wireguard.client_status`): `SentBytes` and `ReceivedBytes`.
    case vpnClient

    /// Whether what the source received (`RxBytes`, `ReceivedBytes`) is the download.
    public var receivedIsDownload: Bool {
        switch self {
        case .internet, .deviceLog, .usageTotals: true
        case .accessPoint, .bridge, .ethernetPort, .station, .vpnClient: false
        }
    }

    /// How often the router's history samples the source, in seconds (04 › Sources): nil for sources without one.
    public var historyInterval: Double? {
        switch self {
        case .internet: 10
        case .ethernetPort, .deviceLog: 15
        case .accessPoint, .bridge, .station, .usageTotals, .vpnClient: nil
        }
    }

    /// The counters in the app's directions.
    public func counters(received: Int64, sent: Int64) -> Counters {
        receivedIsDownload ? Counters(down: received, up: sent) : Counters(down: sent, up: received)
    }
}

extension CounterSource {
    /// An event log's sample in the app's directions.
    public func counters(_ sample: EventLogSample) -> Counters {
        counters(received: sample.rxBytes, sent: sample.txBytes)
    }

    /// An interface's counters in the app's directions; nil without them.
    public func counters(_ stats: NetDevStats) -> Counters? {
        guard let rx = stats.rxBytes, let tx = stats.txBytes else { return nil }
        return counters(received: rx, sent: tx)
    }

    /// An access point's counters for a device, in the app's directions; nil without them.
    public func counters(_ station: StationStats) -> Counters? {
        guard let rx = station.rxBytes, let tx = station.txBytes else { return nil }
        return counters(received: rx, sent: tx)
    }

    /// A device's data used, in the app's directions.
    public func counters(_ amount: UsageTotals.Amount) -> Counters {
        counters(received: amount.rxBytes, sent: amount.txBytes)
    }
}
