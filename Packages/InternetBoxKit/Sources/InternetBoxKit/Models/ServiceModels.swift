import Foundation

/// The guest Wi-Fi, from `wifi.guest()`.
public struct GuestNetwork: Sendable, Hashable, Codable {
    public var isEnabled: Bool
    /// e.g. "Enabled".
    public var status: String?
    /// The router's address on the guest network, e.g. "10.128.0.1".
    public var address: String?
    public var netmask: String?
    public var dhcpMinAddress: String?
    public var dhcpMaxAddress: String?
    /// When it turns off by itself (`ActivationTimeout`, a Unix time), or nil if it stays on. The router keeps it
    /// after the guest Wi-Fi is turned off (08 › H25).
    public var turnsOffAt: Date?

    public init(json: JSONValue) {
        isEnabled = json["Enable"]?.boolValue ?? false
        status = json["Status"]?.stringValue
        address = json["Address"]?.stringValue
        netmask = json["Netmask"]?.stringValue
        dhcpMinAddress = json["DHCPMinAddress"]?.stringValue
        dhcpMaxAddress = json["DHCPMaxAddress"]?.stringValue
        turnsOffAt = json["ActivationTimeout"]?.intValue.flatMap { time in
            time > 0 ? Date(timeIntervalSince1970: TimeInterval(time)) : nil
        }
    }

    /// The guest network, 10.128.0.0/16 by default, to check fixed addresses against (01 › Devices).
    public var network: LocalNetwork {
        if let address = address.flatMap(IPv4Address.init), let netmask = netmask.flatMap(IPv4Address.init) {
            return LocalNetwork(address: address, netmask: netmask)
        }
        return LocalNetwork(address: IPv4Address(0x0A80_0001), netmask: IPv4Address(0xFFFF_0000))
    }

    /// The seconds left until the guest Wi-Fi turns off by itself, from `wifi.activationTimer()`'s answer, or 0 if it
    /// stays on. The timer counts down, also after the guest Wi-Fi goes off (08 › H25).
    public static func secondsLeft(in body: JSONValue) -> Int {
        max(0, body.intValue.map { Int(clamping: $0) } ?? 0)
    }
}

/// The VPN server, from `wireguard.serverStatus()`.
public struct WireGuardServer: Sendable, Hashable, Codable {
    /// The router's name for it, "default".
    public var alias: String?
    public var isEnabled: Bool
    /// e.g. "Enabled" or "Disabled".
    public var status: String?
    public var listenPort: Int?
    /// The VPN's addresses, e.g. "10.0.1.0/24".
    public var subnet: String?

    public init(json: JSONValue) {
        alias = json["Alias"]?.stringValue
        isEnabled = json["Enable"]?.boolValue ?? false
        status = json["Status"]?.stringValue
        listenPort = json["ListenPort"]?.intValue.map { Int(clamping: $0) }
        subnet = json["SubnetIPv4"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The server in the answer's body, which is keyed by the router's paths, e.g. "WireGuard.Server.1.": the first
    /// entry with an alias.
    public static func first(in body: JSONValue) -> WireGuardServer? {
        WireGuardEntries.objects(in: body).first.map(WireGuardServer.init(json:))
    }
}

/// A VPN client, from `wireguard.clients()`: its name, state and public key. Its pre-shared key isn't kept.
public struct WireGuardClient: Sendable, Hashable, Codable, Identifiable {
    /// Its name, 3–16 letters, digits, - or _: also its ID in the router's calls.
    public var alias: String
    public var isEnabled: Bool
    /// Whether it may reach devices at home, not only the internet.
    public var intranetAccess: Bool
    /// Its address in the VPN, e.g. "10.0.1.2".
    public var privateIPAddress: String?
    /// e.g. "Enabled" or "Disabled".
    public var status: String?
    /// The public key of its configuration, in base 64 (`WireGuard.publicKey(ofConfiguration:)`); nil until the
    /// configuration is made. Not a secret.
    public var publicKey: String?

    public var id: String { alias }

    public init(alias: String, json: JSONValue) {
        self.alias = alias
        isEnabled = json["Enable"]?.boolValue ?? false
        intranetAccess = json["IntranetAccess"]?.boolValue ?? false
        privateIPAddress = json["PrivateIPAddress"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        status = json["Status"]?.stringValue
        publicKey = json["PublicKey"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The clients in the answer's body, which is keyed by the router's paths, e.g. "WireGuard.Server.1.Client.1.",
    /// in the router's order.
    public static func list(in body: JSONValue) -> [WireGuardClient] {
        WireGuardEntries.objects(in: body).compactMap { json in
            guard let alias = json["Alias"]?.stringValue, !alias.isEmpty else { return nil }
            return WireGuardClient(alias: alias, json: json)
        }
    }
}

/// A VPN client's connection, from `wireguard.clientStatus(alias:)`.
public struct WireGuardClientStatus: Sendable, Hashable, Codable {
    public var isConnected: Bool
    /// Seconds since it connected, while it's connected.
    public var connectionDuration: Int64?
    public var lastConnected: Date?
    public var receivedBytes: Int64?
    public var sentBytes: Int64?

    public init(json: JSONValue) {
        isConnected = json["Connected"]?.boolValue ?? false
        connectionDuration = json["ConnectionDuration"]?.intValue
        lastConnected = RouterDate.parse(json["LastConnectTimestamp"]?.stringValue)
        receivedBytes = json["ReceivedBytes"]?.intValue
        sentBytes = json["SentBytes"]?.intValue
    }

    /// The status in the answer's body, keyed by the router's path, e.g. "WireGuard.Server.1.Client.1.InfoStats.".
    public static func first(in body: JSONValue) -> WireGuardClientStatus? {
        guard let object = body.objectValue else { return nil }
        let entry = object.keys.sorted().compactMap { object[$0] }.first { $0["Connected"] != nil }
        return entry.map(WireGuardClientStatus.init(json:)) ?? (body["Connected"] != nil ? .init(json: body) : nil)
    }
}

/// WireGuard's answers are keyed by the router's paths, with an empty entry for the list itself:
/// `{"WireGuard.Server.1.Client.": {}, "WireGuard.Server.1.Client.1.": {"Alias": …}}`.
enum WireGuardEntries {
    /// The entries with an alias, by their number in the path.
    static func objects(in body: JSONValue) -> [JSONValue] {
        guard let object = body.objectValue else { return [] }
        return object.keys.sorted { number(in: $0) < number(in: $1) }.compactMap { key in
            guard let entry = object[key], entry["Alias"] != nil else { return nil }
            return entry
        }
    }

    /// The last number in a path such as "WireGuard.Server.1.Client.12.": 12.
    static func number(in path: String) -> Int {
        path.split(separator: ".").last.flatMap { Int($0) } ?? 0
    }
}

/// The DNS servers the router gives devices on the home network, from `dns.user()` or `dns.userIPv6()`: e.g.
/// ["192.168.1.53"] for a Pi-hole. None: the router itself.
public enum DeviceDNSServers {
    /// The addresses in the answer's "DNSServers", e.g. "1.1.1.1,9.9.9.9", in order.
    public static func list(in body: JSONValue) -> [String] {
        (body["DNSServers"]?.stringValue ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// A DynDNS host name, from `dyndns.hosts()`. Its password isn't kept.
public struct DynDNSHost: Sendable, Hashable, Codable {
    /// e.g. "myhome.ddns.net".
    public var hostname: String
    /// e.g. "Swisscom" or "dyndns".
    public var service: String?
    public var isEnabled: Bool
    /// e.g. "UPDATED".
    public var status: String?
    public var lastUpdate: Date?

    public init?(json: JSONValue) {
        guard let hostname = json["hostname"]?.stringValue, !hostname.isEmpty else { return nil }
        self.hostname = hostname
        service = json["service"]?.stringValue
        isEnabled = json["enable"]?.boolValue ?? false
        status = json["status"]?.stringValue
        lastUpdate = RouterDate.parse(json["last_update"]?.stringValue)
    }

    public static func list(in body: JSONValue) -> [DynDNSHost] {
        (body.arrayValue ?? []).compactMap(DynDNSHost.init(json:))
    }
}

/// A fixed IP address reserved for a device, from `dhcp.staticLeases(pool:)`.
public struct StaticLease: Sendable, Hashable, Codable {
    /// Upper case with colons, like the devices' keys.
    public var mac: String
    public var ipAddress: String

    public init?(json: JSONValue) {
        guard let mac = json["MACAddress"]?.stringValue, let ip = json["IPAddress"]?.stringValue,
            let normalized = try? MACAddress.normalized(mac)
        else { return nil }
        self.mac = normalized
        ipAddress = ip
    }

    public init(mac: String, ipAddress: String) {
        self.mac = mac
        self.ipAddress = ipAddress
    }

    public static func list(in body: JSONValue) -> [StaticLease] {
        (body.arrayValue ?? []).compactMap(StaticLease.init(json:))
    }
}

/// A port forwarding rule, from `firewall.portForwarding()`: it sends a port, or a range of ports, from the internet to
/// a device at home.
public struct PortForwardingRule: Sendable, Hashable, Codable, Identifiable {
    /// Who made a rule.
    public enum Origin: String, Sendable, Hashable, Codable {
        /// The router's web page, or an app such as Netzli.
        case webUI = "webui"
        /// A device itself, with UPnP.
        case upnp
        /// The router: its web page doesn't show these.
        case `internal`
        /// The provider's remote management (TR-069), which the web page leaves out too.
        case cwmp
    }

    /// The router's ID, e.g. "webui_minecraft".
    public var id: String
    /// e.g. "minecraft": its description, or its ID.
    public var name: String
    /// nil for one the app doesn't know.
    public var origin: Origin?
    public var isEnabled: Bool
    public var forwardsTCP: Bool
    public var forwardsUDP: Bool
    /// The port, or range of ports, on the internet side, e.g. "25565" or "8000-8010".
    public var externalPort: String?
    /// The port, or range, on the device.
    public var internalPort: String?
    /// The device's address, e.g. "192.168.1.20".
    public var destinationIPAddress: String?
    /// The addresses it takes connections from, e.g. "198.51.100.0/24"; nil for all.
    public var sourcePrefix: String?

    public init(id: String, json: JSONValue) {
        self.id = id
        name = json["Description"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? id
        origin = json["Origin"]?.stringValue.flatMap(Origin.init(rawValue:))
        isEnabled = json["Enable"]?.boolValue ?? false
        let protocols = InternetBox.Firewall.protocols(of: json)
        forwardsTCP = protocols.contains("6")
        forwardsUDP = protocols.contains("17")
        externalPort = Self.port(json["ExternalPort"])
        internalPort = Self.port(json["InternalPort"])
        destinationIPAddress = json["DestinationIPAddress"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        sourcePrefix = json["SourcePrefix"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The external ports, e.g. 8000...8010, or nil if the router keeps something else.
    public var externalPorts: ClosedRange<Int>? {
        InternetBox.Firewall.ports(externalPort.map(JSONValue.string))
    }

    /// Whether it's on and sends this UDP port from the internet to a device, e.g. the VPN's. (firewall.py:
    /// _forwards_udp)
    public func forwards(udpPort port: Int) -> Bool {
        isEnabled && forwardsUDP && externalPorts?.contains(port) == true
    }

    /// TCP, UDP or both; nil if it forwards neither, e.g. another protocol.
    public var portProtocol: InternetBox.Firewall.PortProtocol? {
        switch (forwardsTCP, forwardsUDP) {
        case (true, true): .both
        case (true, false): .tcp
        case (false, true): .udp
        case (false, false): nil
        }
    }

    /// Whether it forwards one of these external ports, with one of the protocols, on or off: the router's web page
    /// forwards each port only once.
    public func shares(_ ports: ClosedRange<Int>, protocol portProtocol: InternetBox.Firewall.PortProtocol) -> Bool {
        guard let own = externalPorts, own.overlaps(ports) else { return false }
        return (forwardsTCP && portProtocol != .udp) || (forwardsUDP && portProtocol != .tcp)
    }

    /// Whether the router's web page shows it: rules made there, or by an app, and those devices opened.
    public var isShownOnWebPage: Bool { origin == .webUI || origin == .upnp }

    /// Whether `setPortForwarding` changes it in place, given its name: a rule from the web page or an app whose ID is
    /// "webui_" and its name, as the router makes it from the name (03), and that takes connections from anywhere, as
    /// `setPortForwarding` sets it.
    public var isEditable: Bool {
        origin == .webUI && id == "webui_\(name)" && sourcePrefix == nil
    }

    /// The port the router keeps for itself, which the web page refuses to forward: the provider's remote management
    /// (TR-069).
    public static let reservedPort = 7547

    /// The rule of another that forwards one of these external ports with one of the protocols, as the router's web
    /// page checks before saving a rule (03): any but the provider's, on or off, also those devices opened and the
    /// router's own. `except` is the ID of the rule that's changed.
    public static func sharing(
        _ ports: ClosedRange<Int>, protocol portProtocol: InternetBox.Firewall.PortProtocol,
        in rules: [PortForwardingRule], except id: String? = nil
    ) -> PortForwardingRule? {
        rules.first { $0.id != id && $0.origin != .cwmp && $0.shares(ports, protocol: portProtocol) }
    }

    /// The rules in the answer's body, which is keyed by their IDs, sorted by ID.
    public static func list(in body: JSONValue) -> [PortForwardingRule] {
        guard let rules = body.objectValue else { return [] }
        return rules.keys.sorted().compactMap { id in
            guard let rule = rules[id], rule.objectValue != nil else { return nil }
            return PortForwardingRule(id: id, json: rule)
        }
    }

    private static func port(_ value: JSONValue?) -> String? {
        switch value {
        case .string(let text)? where !text.isEmpty: text
        case .int(let number)?: String(number)
        default: nil
        }
    }
}

/// What's wrong with a new port forwarding rule's name, by the router's web page's rules (03). The app checks it as it's
/// typed (01 › Security (A)).
public enum PortForwardingNameProblem: Sendable, Hashable {
    /// Not 1 to 40 letters, digits, spaces or symbols, or with accents or emoji: the web page takes printable ASCII only.
    case characters
    /// Another rule has this name, or the ID that the router would give the new rule: saving would change that rule.
    case taken

    /// The problem with `name`, without spaces at its ends, as a new rule's name among `rules`; nil if there's none.
    public static func check(_ name: String, among rules: [PortForwardingRule]) -> PortForwardingNameProblem? {
        let name = name.trimmingCharacters(in: .whitespaces)
        let scalars = name.unicodeScalars
        guard (1...40).contains(scalars.count), scalars.allSatisfy(WiFiPasswordRule.isPrintableASCII) else {
            return .characters
        }
        return rules.contains { $0.name == name || $0.id == "webui_\(name)" } ? .taken : nil
    }
}

/// The firewall's state, from `firewall.status()`.
public struct FirewallStatus: Sendable, Hashable, Codable {
    /// Whether devices may open ports to the internet themselves, with UPnP.
    public var isUPnPEnabled: Bool

    public init(json: JSONValue) {
        isUPnPEnabled = json["UpnpPortForwardingEnable"]?.boolValue ?? false
    }
}

/// The firewall's mode, as the router's web page sets it: one choice for the IPv4 and the IPv6 level together. The page
/// shows the mode by the IPv6 level alone (03).
public enum FirewallMode: String, Sendable, Hashable, Codable, CaseIterable {
    /// IPv4 "Low" and IPv6 "Off".
    case off
    /// "Medium" for both.
    case standard
    /// "High" for both.
    case strict

    public var level: InternetBox.Firewall.Level {
        switch self {
        case .off: .low
        case .standard: .medium
        case .strict: .high
        }
    }

    public var ipv6Level: InternetBox.Firewall.IPv6Level {
        switch self {
        case .off: .off
        case .standard: .medium
        case .strict: .high
        }
    }

    /// The mode the web page shows for an IPv6 level; nil for "Custom".
    public init?(ipv6Level: InternetBox.Firewall.IPv6Level) {
        guard let mode = Self.allCases.first(where: { $0.ipv6Level == ipv6Level }) else { return nil }
        self = mode
    }

    /// The mode whose IPv4 level this is; nil for "Custom".
    public init?(level: InternetBox.Firewall.Level) {
        guard let mode = Self.allCases.first(where: { $0.level == level }) else { return nil }
        self = mode
    }
}

/// The firewall's levels, from `firewall.level()` and `firewall.ipv6Level()`.
public struct FirewallLevels: Sendable, Hashable, Codable {
    /// e.g. "High"; a level the app doesn't know stays as the router says it.
    public var level: String?
    public var ipv6Level: String?

    public init(level: String?, ipv6Level: String?) {
        self.level = level
        self.ipv6Level = ipv6Level
    }

    /// From the bodies of the two answers, e.g. "High".
    public init(level: JSONValue, ipv6Level: JSONValue) {
        self.init(level: level.stringValue, ipv6Level: ipv6Level.stringValue)
    }

    /// The mode, as the router's web page shows it: by the IPv6 level. nil while a level is "Custom", which the app
    /// leaves out (05), or one it doesn't know.
    public var mode: FirewallMode? {
        guard let level = level.flatMap(InternetBox.Firewall.Level.init(rawValue:)), level != .custom,
            let ipv6Level = ipv6Level.flatMap(InternetBox.Firewall.IPv6Level.init(rawValue:))
        else { return nil }
        return FirewallMode(ipv6Level: ipv6Level)
    }

    /// The mode of the IPv4 level when it isn't the IPv6 level's, e.g. after only one of them was set: choosing a mode
    /// sets both.
    public var otherIPv4Mode: FirewallMode? {
        guard let mode, let level = level.flatMap(InternetBox.Firewall.Level.init(rawValue:)),
            let other = FirewallMode(level: level), other != mode
        else { return nil }
        return other
    }
}

/// The device that gets every connection from the internet that no port forwarding rule handles, from
/// `firewall.dmz()`.
public struct DMZHost: Sendable, Hashable, Codable, Identifiable {
    /// "webui" for the one set in the web UI or with `firewall.setDMZ(destinationIP:)`.
    public var id: String
    /// The device's address, e.g. "192.168.1.20".
    public var destinationIPAddress: String?
    public var isEnabled: Bool

    public init(id: String, json: JSONValue) {
        self.id = id
        destinationIPAddress = json["DestinationIPAddress"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        isEnabled = json["Enable"]?.boolValue ?? true
    }

    /// The hosts in the answer's body, which is keyed by their IDs: "webui" first.
    public static func list(in body: JSONValue) -> [DMZHost] {
        guard let hosts = body.objectValue else { return [] }
        return hosts.keys.sorted { ($0 == "webui" ? 0 : 1, $0) < ($1 == "webui" ? 0 : 1, $1) }.compactMap { id in
            guard let host = hosts[id], host.objectValue != nil else { return nil }
            return DMZHost(id: id, json: host)
        }
    }
}

/// Why an address can't be a device's fixed IP address, checked before it's sent (01 › Devices). The router refuses an
/// address outside the guest Wi-Fi's network and the router's own (dhcp.py: add_static_lease); the app takes the home
/// network to be the same, and leaves out the addresses no device can have, and the ones of other devices (08).
public enum FixedAddressProblem: Sendable, Hashable {
    /// Not an IPv4 address, e.g. "192.168.1".
    case notAnAddress
    /// Outside the network, e.g. 192.168.1.60 on 192.168.0.0/24.
    case outsideNetwork
    /// The network's own address or its broadcast address, e.g. 192.168.0.0 or 192.168.0.255.
    case networkAddress
    /// The router's own address on the network.
    case routerAddress
    /// Another device's fixed IP address: that device's MAC address.
    case taken(by: String)

    /// The problem with `ip` as the fixed IP address of the device `mac` on `network`, whose fixed addresses are
    /// `leases`; nil if there's none.
    public static func check(
        _ ip: String, mac: String, network: LocalNetwork, leases: [StaticLease]
    ) -> FixedAddressProblem? {
        guard let address = IPv4Address(ip.trimmingCharacters(in: .whitespaces)) else { return .notAnAddress }
        guard network.contains(address) else { return .outsideNetwork }
        if address == network.networkAddress || address == network.broadcastAddress { return .networkAddress }
        if address == network.address { return .routerAddress }
        let mac = mac.uppercased()
        if let other = leases.first(where: { IPv4Address($0.ipAddress) == address && $0.mac.uppercased() != mac }) {
            return .taken(by: other.mac)
        }
        return nil
    }
}

/// The session's user, from `httpService.currentUser()`.
public struct CurrentUser: Sendable, Hashable, Codable {
    /// e.g. "admin".
    public var user: String?
    /// e.g. ["http", "admin"].
    public var groups: [String]

    public init(json: JSONValue) {
        user = json["user"]?.stringValue
        groups = json["groups"]?.arrayValue?.compactMap(\.stringValue) ?? []
    }
}

/// One of the router's lights, from `led.status(_:)`.
public struct LightStatus: Sendable, Hashable, Codable {
    /// 0 (off) to 100.
    public var brightness: Int?
    /// e.g. "PlainWhite".
    public var color: String?

    public init(json: JSONValue) {
        brightness = json["Brightness"]?.intValue.map { Int(clamping: $0) }
        color = json["CurrentColor"]?.stringValue
    }
}

/// The router's model in the app's words (01 › Names and icons): "Internet-Box 4" for "IB4-…", and so on.
public enum RouterModelName {
    /// The models Netzli has been tested on, by `ProductClass`: those whose *Tested* is ✅ in 00 › *Supported routers*.
    /// A report from any other asks how it goes (01 › *Reporting a problem*). A test checks it against the table.
    public static let tested: Set<String> = ["IB4-00", "IB5-P-00"]

    public static func isTested(_ productClass: String?) -> Bool {
        productClass.map { tested.contains($0.uppercased()) } ?? false
    }

    /// "Internet-Box 4" for "IB4-00", "Internet-Box 5 Pro" for "IB5-P-00", "Internet-Box 2" for "SG2-NP-00"; anything
    /// else as the router names it; nil for no model.
    public static func display(_ modelName: String?) -> String? {
        guard let modelName, !modelName.isEmpty else { return nil }
        guard let generation = generation(of: modelName) else { return modelName }
        let isPro = modelName.uppercased().split(separator: "-").dropFirst().first == "P"
        return "Internet-Box \(generation)" + (isPro ? " Pro" : "")
    }

    /// The number in "IB<n>-…", e.g. 4 for "IB4-00", or in "SG<n>-…", as an Internet Box 2 names itself ("SG2-NP-00",
    /// firmware 14.40.10).
    public static func generation(of modelName: String) -> Int? {
        let upper = modelName.uppercased()
        guard upper.hasPrefix("IB") || upper.hasPrefix("SG"), let dash = upper.firstIndex(of: "-") else { return nil }
        let digits = upper[upper.index(upper.startIndex, offsetBy: 2)..<dash]
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
        return Int(digits)
    }
}
