import Foundation

/// The router's identity and state, from `devices.info()` (`DeviceInfo:get`). Works without the password.
public struct DeviceInfo: Sendable, Hashable, Codable {
    public var manufacturer: String?
    /// e.g. "IB4-00".
    public var modelName: String?
    /// e.g. "IB4-00 Arcadyan ch".
    public var modelDescription: String?
    public var productClass: String?
    /// Identifies a router: it keys the profile, the Keychain entry and the cache (02 › Discovery).
    public var serialNumber: String?
    public var hardwareVersion: String?
    /// The firmware, e.g. "15.21.36".
    public var softwareVersion: String?
    /// Seconds since the router started.
    public var upTime: Int64?
    public var deviceStatus: String?
    public var baseMAC: String?

    public init(json: JSONValue) {
        manufacturer = json["Manufacturer"]?.stringValue
        modelName = json["ModelName"]?.stringValue
        modelDescription = json["Description"]?.stringValue
        productClass = json["ProductClass"]?.stringValue
        serialNumber = json["SerialNumber"]?.stringValue
        hardwareVersion = json["HardwareVersion"]?.stringValue
        softwareVersion = json["SoftwareVersion"]?.stringValue
        upTime = json["UpTime"]?.intValue
        deviceStatus = json["DeviceStatus"]?.stringValue
        baseMAC = json["BaseMAC"]?.stringValue
    }

    /// Whether the answer is an Internet Box's: it has a manufacturer, model, serial number and firmware
    /// (02 › Discovery).
    public var isInternetBox: Bool {
        [manufacturer, modelName, serialNumber, softwareVersion].allSatisfy { !($0 ?? "").isEmpty }
    }
}

/// The internet connection, from `nmc.wanStatus(details:)` (`NMC:getWANStatus`). Without the password only the link
/// and connection states are there.
public struct WANStatus: Sendable, Hashable, Codable {
    /// e.g. "gpon" for fibre.
    public var linkType: String?
    /// e.g. "up".
    public var linkState: String?
    /// e.g. "dhcp".
    public var connectionProtocol: String?
    /// e.g. "Bound".
    public var connectionState: String?
    public var lastConnectionError: String?
    public var macAddress: String?
    public var ipAddress: String?
    public var remoteGateway: String?
    public var dnsServers: String?
    public var ipv6Address: String?
    public var ipv6DelegatedPrefix: String?

    public init(json: JSONValue) {
        linkType = json["LinkType"]?.stringValue
        linkState = json["LinkState"]?.stringValue
        connectionProtocol = json["Protocol"]?.stringValue
        connectionState = json["ConnectionState"]?.stringValue
        lastConnectionError = json["LastConnectionError"]?.stringValue
        macAddress = json["MACAddress"]?.stringValue
        ipAddress = json["IPAddress"]?.stringValue
        remoteGateway = json["RemoteGateway"]?.stringValue
        dnsServers = json["DNSServers"]?.stringValue
        ipv6Address = json["IPv6Address"]?.stringValue
        ipv6DelegatedPrefix = json["IPv6DelegatedPrefix"]?.stringValue
    }
}

/// The router's network status, from `nmc.status()` (`NMC:get`). Works without the password.
public struct NMCStatus: Sendable, Hashable, Codable {
    /// What connects to the internet, e.g. "XGS-PON" on the Internet Box 4's fibre: a label, not an interface's name.
    /// The interface ("veip0") comes from `sysbus.mibs` and `devices.network_xt` (`InternetLine.interface`).
    public var activeWANInterface: String?
    public var wanMode: String?
    /// Whether the router looks for devices that use the same IP address. The web interface shows `nmc.ipConflicts()`
    /// only while it's on, and takes a missing value as on.
    public var ipv4ConflictDetection: Bool?

    public init(json: JSONValue) {
        activeWANInterface = json["ActiveWANInterface"]?.stringValue
        wanMode = json["WanMode"]?.stringValue
        ipv4ConflictDetection = json["IPv4AddressConflictDetection"]?.boolValue
    }
}
