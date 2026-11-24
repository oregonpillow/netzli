import Foundation

/// What a router can do: probed after login, cached for each router, and probed again when its firmware changes or
/// after a day (02 › Capabilities). It holds no secrets, so it can be cached as it is.
public struct Capabilities: Sendable, Hashable, Codable {
    public var serialNumber: String
    /// e.g. "IB4-00".
    public var model: String
    /// e.g. "15.21.36".
    public var firmware: String
    public var line: InternetLine
    /// The router's own Wi-Fi access points, the main ones first.
    public var accessPoints: [WiFiAccessPointInfo]
    /// The bands of the Wi-Fi networks in `wifi.ssid()`, also those the router doesn't send itself.
    public var networkBands: [WiFiBand]
    /// The router or a band of its Wi-Fi sends on 6 GHz.
    public var hasSixGHz: Bool
    /// The Ethernet ports that answer, e.g. "ETH0" to "ETH4".
    public var ethernetPorts: [String]
    public var hasWireGuard: Bool
    /// How many WLAN-Boxes are on the network (devices of type "wlan box").
    public var wlanBoxes: Int
    /// Functions this router doesn't have: they answered "not found" (404). Their features hide.
    public var missingFunctions: Set<String>
    public var probedAt: Date

    public init(
        serialNumber: String, model: String, firmware: String, line: InternetLine, accessPoints: [WiFiAccessPointInfo],
        networkBands: [WiFiBand], hasSixGHz: Bool, ethernetPorts: [String], hasWireGuard: Bool, wlanBoxes: Int,
        missingFunctions: Set<String>, probedAt: Date
    ) {
        self.serialNumber = serialNumber
        self.model = model
        self.firmware = firmware
        self.line = line
        self.accessPoints = accessPoints
        self.networkBands = networkBands
        self.hasSixGHz = hasSixGHz
        self.ethernetPorts = ethernetPorts
        self.hasWireGuard = hasWireGuard
        self.wlanBoxes = wlanBoxes
        self.missingFunctions = missingFunctions
        self.probedAt = probedAt
    }

    /// Whether to probe again: the firmware changed, or the last probe is a day old.
    public func needsRefresh(firmware: String?, now: Date = .now) -> Bool {
        (firmware != nil && firmware != self.firmware) || now.timeIntervalSince(probedAt) >= 24 * 60 * 60
            || now < probedAt
    }

    public func has(_ function: String) -> Bool {
        !missingFunctions.contains(function)
    }

    /// Notes a function as missing after a `notAvailable` answer, if that's what the answer means for it
    /// (`marksMissing`).
    public mutating func noteNotAvailable(_ function: String) {
        if Self.marksMissing(function) { missingFunctions.insert(function) }
    }

    /// Reads of one item by its ID: for them "not found" means the item doesn't exist, not that the router lacks
    /// the function, e.g. `mst.config(id)` or `wireguard.client_status(alias)`.
    public static let itemReads: Set<String> = [
        "dhcp.static_leases", "events.log", "events.poll", "events.subscribe", "events.unsubscribe",
        "lan.ethernet_port", "led.status", "mst.config", "mst.stats", "scheduler.device_schedule",
        "sysbus.net_dev_stats", "wifi.radio", "wifi.station_stats", "wireguard.client_status",
    ]

    /// Whether "not found" (404) from a function means the router doesn't have it: for reads, except reads of one
    /// item (`itemReads`). For a change it means the item is gone, which the change's error says.
    public static func marksMissing(_ function: String) -> Bool {
        guard let entry = FunctionCatalog.function(named: function) else { return false }
        return entry.action == .read && !itemReads.contains(function)
    }
}

/// A Wi-Fi access point of the router, without its settings: e.g. "wl0" on the radio "wifi0_bcm", 5 GHz.
public struct WiFiAccessPointInfo: Sendable, Hashable, Codable {
    public var name: String
    public var isGuest: Bool
    public var radio: String?
    public var band: WiFiBand?

    public init(name: String, isGuest: Bool, radio: String?, band: WiFiBand?) {
        self.name = name
        self.isGuest = isGuest
        self.radio = radio
        self.band = band
    }

    public init(_ accessPoint: AccessPoint) {
        self.init(
            name: accessPoint.name, isGuest: accessPoint.isGuest, radio: accessPoint.radio, band: accessPoint.band)
    }
}

/// The internet line: fibre or DSL, and the interface that counts its traffic.
public struct InternetLine: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case fibre
        case dsl
        /// Through the WAN Ethernet port, e.g. from another modem.
        case ethernet
        case unknown
    }

    public var kind: Kind
    /// `nmc.wan_status`'s LinkType, e.g. "gpon".
    public var linkType: String?
    /// `nmc.status`'s ActiveWANInterface, e.g. "XGS-PON": a label to show, not an interface's name.
    public var activeWANInterface: String?
    /// The interface whose counters are the internet traffic, e.g. "veip0" on fibre (04 › Sources, S1 and S2). Nil
    /// if none was found: then there are no internet speeds.
    public var interface: String?

    public init(kind: Kind, linkType: String?, activeWANInterface: String?, interface: String?) {
        self.kind = kind
        self.linkType = linkType
        self.activeWANInterface = activeWANInterface
        self.interface = interface
    }

    /// The kind of line from `nmc.wan_status`'s LinkType: "gpon" on the Internet Box 4's fibre. The DSL names are
    /// a guess until a DSL box is checked (08 › H12).
    public static func kind(linkType: String?) -> Kind {
        guard let type = linkType?.lowercased(), !type.isEmpty else { return .unknown }
        if type.contains("pon") || type == "sfp" { return .fibre }
        if type.contains("dsl") { return .dsl }
        if type.hasPrefix("eth") { return .ethernet }
        return .unknown
    }

    /// The internet interface (04 › DSL lines): the interface `devices.network_xt` samples, if `sysbus.mibs` lists
    /// it as an internet interface (`wan`), preferring one of the line's kind (`gpon`, `dslline`, `eth`); otherwise
    /// the internet interface of the line's kind in `sysbus.mibs`; otherwise the sampled one.
    ///
    /// - Parameters:
    ///   - mibs: `sysbus.mibs()`'s status: sections such as "wan" and "gpon", each keyed by interface.
    ///   - samples: `devices.network_xt()`'s status: samples keyed by interface, plus "Timestamp".
    public static func interface(kind: Kind, mibs: JSONValue?, samples: JSONValue?) -> String? {
        func keys(_ section: String) -> Set<String> { mibs?[section]?.objectValue.map { Set($0.keys) } ?? [] }
        let wan = keys("wan")
        let sections: [String] =
            switch kind {
            case .fibre: ["gpon", "sfp"]
            case .dsl: ["dslline", "dsl"]
            case .ethernet: ["eth"]
            case .unknown: []
            }
        let ofKind = sections.reduce(into: Set<String>()) { $0.formUnion(keys($1)) }.intersection(wan)
        var sampled = Set<String>()
        for sample in samples?.arrayValue ?? [] {
            sampled.formUnion(sample.objectValue.map { Set($0.keys) } ?? [])
        }
        sampled.subtract(["Timestamp", "brmptcp"])
        for candidates in [sampled.intersection(ofKind), sampled.intersection(wan), ofKind, sampled] {
            if let first = candidates.sorted().first { return first }
        }
        return nil
    }
}

// MARK: - Probing

extension Capabilities {
    /// Probes a router: about 15 reads, at most 3 at a time. Fails if the router can't be reached or the login
    /// fails; a function that answers "not found" is noted as missing, and other refusals leave that capability
    /// out.
    public static func probe(_ box: InternetBox, now: Date = .now) async throws -> Capabilities {
        let info = DeviceInfo(json: try await box.devices.info().body)
        async let wanStatus = attempt("nmc.wan_status") { WANStatus(json: try await box.nmc.wanStatus().body) }
        async let nmcStatus = attempt("nmc.status") { NMCStatus(json: try await box.nmc.status().body) }
        async let mibs = attempt("sysbus.mibs") { try await box.sysbus.mibs().status ?? .null }
        async let samples = attempt("devices.network_xt") { try await box.devices.networkXT().status ?? .null }
        async let accessPoints = attempt("wifi.summary") { try await box.wifi.accessPoints() }
        async let ssids = attempt("wifi.ssid") { try await box.wifi.ssid().status ?? .null }
        async let wireGuard = attempt("wireguard.app_status") { try await box.wireguard.appStatus() }
        async let devices = attempt("devices.summary") { try await box.devices.summary() }
        var ports: [String] = []
        for port in 0...4 {
            if case .value = try await attempt("lan.ethernet_port", { try await box.lan.ethernetPort(port) }) {
                ports.append("ETH\(port)")
            }
        }

        let results: [any ProbedValue] = try await [
            wanStatus, nmcStatus, mibs, samples, accessPoints, ssids, wireGuard, devices,
        ]
        let missing = Set(results.compactMap(\.missingFunction))

        let linkType = try await wanStatus.value?.linkType
        let kind = InternetLine.kind(linkType: linkType)
        let line = InternetLine(
            kind: kind, linkType: linkType, activeWANInterface: try await nmcStatus.value?.activeWANInterface,
            interface: InternetLine.interface(kind: kind, mibs: try await mibs.value, samples: try await samples.value))

        let points = (try await accessPoints.value ?? []).map(WiFiAccessPointInfo.init)
        let networks = try await ssids.value?.objectValue ?? [:]
        let networkBands = Set(networks.values.compactMap { WiFiBand(ssidBand: $0["Band"]) })
        let localSixGHz = networks.values.contains { network in
            WiFiBand(ssidBand: network["Band"]) == .sixGHz && network["HasLocalBSS"]?.boolValue == true
        }

        return Capabilities(
            serialNumber: info.serialNumber ?? "", model: info.modelName ?? "", firmware: info.softwareVersion ?? "",
            line: line, accessPoints: points, networkBands: WiFiBand.allCases.filter(networkBands.contains),
            hasSixGHz: points.contains { $0.band == .sixGHz } || localSixGHz, ethernetPorts: ports,
            hasWireGuard: try await wireGuard.isValue,
            wlanBoxes: (try await devices.value ?? []).filter { $0.type?.lowercased() == "wlan box" }.count,
            missingFunctions: missing, probedAt: now)
    }

    /// A read's value; or that it's missing (404, or refused for every session); or nothing, when the router refused
    /// otherwise. Losing the connection, a refused login and certificate problems fail the probe.
    enum Probed<Value: Sendable>: ProbedValue {
        case value(Value)
        case missing(String)
        case refused

        var value: Value? {
            if case .value(let value) = self { value } else { nil }
        }

        var isValue: Bool { value != nil }

        var missingFunction: String? {
            if case .missing(let function) = self { function } else { nil }
        }
    }

    static func attempt<Value: Sendable>(
        _ function: String, _ read: @Sendable () async throws -> Value
    ) async throws -> Probed<Value> {
        do {
            return .value(try await read())
        } catch let error as RouterError {
            switch error {
            case .notAvailable, .notPermitted:
                return marksMissing(function) ? .missing(function) : .refused
            case .rejected, .unexpectedAnswer, .invalidInput:
                return .refused
            case .unreachable, .certificate, .wrongPassword, .loginBlocked:
                throw error
            }
        }
    }
}

protocol ProbedValue: Sendable {
    var missingFunction: String? { get }
}

extension WiFiBand {
    /// A band as `wifi.ssid()` writes it: "2.4", "5" or "6".
    init?(ssidBand: JSONValue?) {
        switch ssidBand?.stringValue ?? ssidBand.map({ $0.jsonString() }) {
        case "2.4": self = .twoPointFourGHz
        case "5": self = .fiveGHz
        case "6": self = .sixGHz
        default: return nil
        }
    }
}
