import Foundation

/// A device on the home network, from `devices.summary()`: pyinternetbox's summary, typed, with a few more fields of
/// the same answer for the device's screen.
public struct DeviceSummary: Sendable, Hashable, Codable {
    public var name: String?
    /// The device's key: its MAC address, upper case with colons.
    public var mac: String?
    public var ip: String?
    /// The web UI's device type, which picks its icon, e.g. "smartphone".
    public var type: String?
    public var manufacturer: String?
    public var isConnected: Bool
    /// How it's connected, or last was.
    public var connection: DeviceConnection?
    /// When it last connected, e.g. "2026-11-22T08:39:48Z".
    public var lastConnection: String?
    /// The signal strength in dBm, for connected Wi-Fi devices.
    public var signalDBm: Int64?
    /// When the router first saw it, e.g. "2026-11-19T20:15:36Z" (`FirstSeen`).
    public var firstSeen: String?
    /// Its IPv6 addresses, global ones first (`IPv6Address`).
    public var ipv6Addresses: [String]?
    /// The Wi-Fi standard it uses, e.g. "ax" (`OperatingStandard`), for connected Wi-Fi devices.
    public var wifiStandard: String?
    /// e.g. "80MHz" (`LinkBandwidth`), for connected Wi-Fi devices.
    public var channelWidth: String?
    /// The signal-to-noise ratio in dB (`SignalNoiseRatio`), for connected Wi-Fi devices.
    public var signalNoiseRatio: Int64?
    /// Data it used over the last day, week and month (`Bandwidth`, 04 › Sources, S13). The router counts Wi-Fi
    /// devices only, so nil for wired ones.
    public var usage: UsageTotals?

    public init(json device: JSONValue) {
        name = device["Name"]?.stringValue
        mac = device["Key"]?.stringValue
        ip = device["IPAddress"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        type = device["DeviceType"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        manufacturer = [device["Manufacturer"], device["MACVendor"]]
            .compactMap { $0?.stringValue }.first { !$0.isEmpty }
        isConnected = device["Active"]?.isTruthy ?? false
        connection = DeviceConnection(device: device)
        lastConnection = device["LastConnection"]?.stringValue
        firstSeen = device["FirstSeen"]?.stringValue
        let addresses = (device["IPv6Address"]?.arrayValue ?? []).compactMap { entry -> (String, Bool)? in
            guard let address = entry["Address"]?.stringValue, !address.isEmpty else { return nil }
            return (address, entry["Scope"]?.stringValue == "link" || address.lowercased().hasPrefix("fe80:"))
        }
        ipv6Addresses = addresses.filter { !$0.1 }.map(\.0) + addresses.filter(\.1).map(\.0)
        usage = UsageTotals(device: device)
        if isConnected, case .wifi = connection {
            if let signal = device["SignalStrength"], signal.isTruthy { signalDBm = signal.intValue }
            wifiStandard = device["OperatingStandard"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
            channelWidth = device["LinkBandwidth"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
            signalNoiseRatio = device["SignalNoiseRatio"].flatMap { $0.isTruthy ? $0.intValue : nil }
        }
    }

    /// `lastConnection` as a date.
    public var lastConnectionDate: Date? { RouterDate.parse(lastConnection) }
    /// `firstSeen` as a date.
    public var firstSeenDate: Date? { RouterDate.parse(firstSeen) }

    /// The signal in a word (08 › Q5), for connected Wi-Fi devices.
    public var signalQuality: SignalQuality? { signalDBm.map(SignalQuality.init(dBm:)) }

    /// The Wi-Fi generation of `wifiStandard`: 4 for "n", 5 for "ac", 6 for "ax", 7 for "be"; nil for older ones.
    public var wifiGeneration: Int? {
        switch wifiStandard?.lowercased() {
        case "n": 4
        case "ac": 5
        case "ax": 6
        case "be": 7
        default: nil
        }
    }
}

/// How a device connects, or last connected (devices.py: _connection).
public enum DeviceConnection: Sendable, Hashable, Codable {
    /// An Ethernet port, e.g. "ETH4".
    case ethernet(port: String)
    /// Wi-Fi, on the guest network or not. The band is nil if the router doesn't say.
    case wifi(band: WiFiBand?, guest: Bool)
    /// Another interface the router names.
    case other(interface: String)

    init?(device: JSONValue) {
        let interface = device["InterfaceName"]?.stringValue ?? ""
        if interface.uppercased().hasPrefix("ETH") {
            self = .ethernet(port: interface)
        } else if interface.lowercased().hasPrefix("wl") {
            let band = device["OperatingFrequencyBand"]?.stringValue.flatMap(WiFiBand.init(rawValue:))
            self = .wifi(band: band, guest: interface.lowercased().contains("guest"))
        } else if !interface.isEmpty {
            self = .other(interface: interface)
        } else {
            return nil
        }
    }
}

/// A Wi-Fi band, as the router names it.
public enum WiFiBand: String, Sendable, Hashable, Codable, CaseIterable {
    case twoPointFourGHz = "2.4GHz"
    case fiveGHz = "5GHz"
    case sixGHz = "6GHz"
}
