import Foundation

/// A device on the home network, from `devices.summary()`: pyinternetbox's summary, typed.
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
        if isConnected, case .wifi = connection, let signal = device["SignalStrength"], signal.isTruthy {
            signalDBm = signal.intValue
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
