import Foundation

/// The fibre line, from `sysbus.veip()` (`veip0`). Works without the password.
public struct FibreLine: Sendable, Hashable, Codable {
    public var isEnabled: Bool?
    /// e.g. "XGS-PON".
    public var ponMode: String?
    /// The optical power the router receives, in dBm (`SignalRxPower` is in thousandths of a dBm).
    public var receivedPowerDBm: Double?
    /// The optical power the router sends, in dBm.
    public var transmittedPowerDBm: Double?
    /// The line's rates, in kbit/s: not the subscription's speed.
    public var downstreamMaxKbps: Int64?
    public var upstreamMaxKbps: Int64?
    public var downstreamCurrentKbps: Int64?
    public var upstreamCurrentKbps: Int64?

    public init(json: JSONValue) {
        isEnabled = json["Enable"]?.boolValue
        ponMode = json["PonMode"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        receivedPowerDBm = json["SignalRxPower"]?.doubleValue.map { $0 / 1000 }
        transmittedPowerDBm = json["SignalTxPower"]?.doubleValue.map { $0 / 1000 }
        downstreamMaxKbps = json["DownstreamMaxRate"]?.intValue
        upstreamMaxKbps = json["UpstreamMaxRate"]?.intValue
        downstreamCurrentKbps = json["DownstreamCurrRate"]?.intValue
        upstreamCurrentKbps = json["UpstreamCurrRate"]?.intValue
    }

    public var signal: FibreSignal? { receivedPowerDBm.map(FibreSignal.init(receivedPowerDBm:)) }
}

/// The received optical power of a fibre line, in a word (08 › Q4). XGS-PON receivers work to about −28 dBm.
public enum FibreSignal: String, Sendable, Hashable, Codable {
    /// Above −8 dBm.
    case tooStrong
    /// From −8 to −24 dBm.
    case good
    /// Below −24, to −27 dBm.
    case fair
    /// Below −27 dBm: Home shows an alert.
    case weak

    public init(receivedPowerDBm power: Double) {
        if power > -8 {
            self = .tooStrong
        } else if power >= -24 {
            self = .good
        } else if power >= -27 {
            self = .fair
        } else {
            self = .weak
        }
    }
}

/// A Wi-Fi device's signal strength in a word (08 › Q5).
public enum SignalQuality: String, Sendable, Hashable, Codable, Comparable {
    /// Below −75 dBm.
    case weak
    /// From −75 dBm.
    case fair
    /// From −67 dBm.
    case good
    /// From −55 dBm.
    case excellent

    public init(dBm: Int64) {
        if dBm >= -55 {
            self = .excellent
        } else if dBm >= -67 {
            self = .good
        } else if dBm >= -75 {
            self = .fair
        } else {
            self = .weak
        }
    }

    private var rank: Int {
        switch self {
        case .weak: 0
        case .fair: 1
        case .good: 2
        case .excellent: 3
        }
    }

    public static func < (lhs: SignalQuality, rhs: SignalQuality) -> Bool { lhs.rank < rhs.rank }
}

extension WANStatus {
    /// Whether the internet works: the link is up and the connection is bound (DHCP, as on fibre), connected (PPP) or
    /// renewing its DHCP lease, with an address. The web interface's rule (`hasInternetConnection` in its code); fibre
    /// answers "Bound" (01 › Home; DSL: 08 › H12).
    public var isConnected: Bool {
        guard linkState?.lowercased() == "up" else { return false }
        let state = connectionState ?? ""
        let connected =
            state == "Bound" || state == "Connected"
            || (state == "Renewing" && connectionProtocol?.lowercased() == "dhcp")
        return connected && ipAddress != "0.0.0.0"
    }
}

/// Devices that use the same IP address, from `nmc.ipConflicts()`. The web interface flattens the answer's values into
/// the device keys (MAC addresses) it marks; the keys are probably the addresses. Not seen with a conflict yet.
public struct IPConflict: Sendable, Hashable, Codable {
    /// The answer's key, probably the address.
    public var address: String
    /// The devices' keys: MAC addresses.
    public var devices: [String]

    public init(address: String, devices: [String]) {
        self.address = address
        self.devices = devices
    }

    /// The conflicts in an answer's body: `{"<key>": ["<MAC>", …]}` or `{"<key>": "<MAC>"}`; empty without conflicts.
    public static func list(in body: JSONValue) -> [IPConflict] {
        (body.objectValue ?? [:]).keys.sorted().compactMap { address in
            let value = body[address] ?? .null
            guard value.isTruthy else { return nil }
            let devices = value.arrayValue?.compactMap(\.stringValue) ?? value.stringValue.map { [$0] } ?? []
            return IPConflict(address: address, devices: devices)
        }
    }
}

/// The router's address on the home network and the range it gives out, from `nmc.lanIP()`.
public struct LANAddress: Sendable, Hashable, Codable {
    /// e.g. "192.168.1.1".
    public var address: String?
    public var netmask: String?
    public var dhcpEnabled: Bool?
    public var dhcpMinAddress: String?
    public var dhcpMaxAddress: String?
    /// How long a device keeps an address, in seconds.
    public var leaseTime: Int64?

    public init(json: JSONValue) {
        address = json["Address"]?.stringValue
        netmask = json["Netmask"]?.stringValue
        dhcpEnabled = json["DHCPEnable"]?.boolValue
        dhcpMinAddress = json["DHCPMinAddress"]?.stringValue
        dhcpMaxAddress = json["DHCPMaxAddress"]?.stringValue
        leaseTime = json["LeaseTime"]?.intValue
    }

    /// The home network, e.g. 192.168.1.0/24, to check addresses against.
    public var network: LocalNetwork? {
        guard let address = address.flatMap(IPv4Address.init), let netmask = netmask.flatMap(IPv4Address.init) else {
            return nil
        }
        return LocalNetwork(address: address, netmask: netmask)
    }
}

/// An interface's counters since the router started, from `sysbus.netDevStats(interface:)`. On the internet interface
/// (`veip0`), received is downloaded and sent is uploaded; on the bridge and the access points it's the other way
/// round (04 › Directions).
public struct NetDevStats: Sendable, Hashable, Codable {
    public var rxBytes: Int64?
    public var txBytes: Int64?
    public var rxPackets: Int64?
    public var txPackets: Int64?
    public var rxErrors: Int64?
    public var txErrors: Int64?
    public var rxDropped: Int64?
    public var txDropped: Int64?

    public init(json: JSONValue) {
        rxBytes = json["RxBytes"]?.intValue
        txBytes = json["TxBytes"]?.intValue
        rxPackets = json["RxPackets"]?.intValue
        txPackets = json["TxPackets"]?.intValue
        rxErrors = json["RxErrors"]?.intValue
        txErrors = json["TxErrors"]?.intValue
        rxDropped = json["RxDropped"]?.intValue
        txDropped = json["TxDropped"]?.intValue
    }
}
