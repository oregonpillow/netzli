import AppIntents
import Foundation
import InternetBoxKit

/// Something on a router that a shortcut can choose (06 › Entities): its ID is the router's serial number and its own
/// key, so a shortcut keeps it when it's renamed.
protocol SnapshotEntity: AppEntity where ID == String {
    /// The snapshot's list it comes from.
    static var list: EntityCatalog.List { get }
    /// The router's, in the order its picker shows them. `namingRouter`: the subtitles say which router, as there's
    /// more than one.
    @MainActor static func entities(of router: RouterProfile, in snapshot: Snapshot, namingRouter: Bool) -> [Self]
    /// One the router no longer has, or a router that's no longer saved: what its ID says.
    init(gone id: EntityID)
    /// Whether a picker's search finds it.
    func matches(_ search: String) -> Bool
}

extension SnapshotEntity {
    /// Whether one of `texts` contains `search`, ignoring case and accents. An empty search matches everything.
    static func any(_ texts: [String?], contain search: String) -> Bool {
        search.isEmpty
            || texts.contains { $0?.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// "Wi-Fi 5 GHz · Home", when there's more than one router.
    static func subtitle(_ text: String, router: RouterProfile, naming: Bool) -> String {
        naming ? String(localized: "\(text) · \(router.name)") : text
    }
}

// MARK: - Devices

/// A device on a saved router: its name, how it's connected and its icon.
struct DeviceEntity: SnapshotEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Device"
    static let defaultQuery = DeviceQuery()
    static let list = EntityCatalog.List.devices

    /// "<serial number>/<MAC address>", in upper case.
    let id: String
    let serialNumber: String
    @Property(title: "Name") var name: String
    @Property(title: "MAC address") var macAddress: String
    @Property(title: "IP address") var ipAddress: String?
    @Property(title: "Type") var type: String
    @Property(title: "Connected") var isConnected: Bool
    /// "Wi-Fi 5 GHz", "Ethernet (ETH3)" or "Offline".
    @Property(title: "Network") var network: String
    /// Its schedule blocks it now.
    @Property(title: "Blocked") var isBlocked: Bool
    /// Whether the cache lists it: one that isn't may be gone, which an action checks (06 › Entities).
    let isListed: Bool
    private let symbol: String
    private let subtitle: String

    /// - Parameter schedules: every device's on the router, for whether it's blocked.
    init(_ device: DeviceSummary, mac: String, on router: RouterProfile, schedules: [Schedule], namingRouter: Bool) {
        id = EntityID(serialNumber: router.serialNumber, key: mac).description
        serialNumber = router.serialNumber
        isListed = true
        symbol = DeviceIcons.symbol(for: device.type)
        let network =
            device.isConnected ? Words.link(of: device) ?? String(localized: "Connected") : String(localized: "Offline")
        subtitle = Self.subtitle(network, router: router, naming: namingRouter)
        name = DeviceRow.name(device)
        macAddress = mac
        ipAddress = device.ip
        type = String(localized: DeviceIcons.entry(for: device.type).name)
        isConnected = device.isConnected
        self.network = network
        isBlocked = schedules.contains { $0.id?.uppercased() == mac && $0.isBlockingNow }
    }

    init(gone id: EntityID) {
        self.id = id.description
        serialNumber = id.serialNumber
        isListed = false
        symbol = DeviceIcons.generic.symbol
        subtitle = String(localized: "The router doesn't list it any more.")
        name = id.key
        macAddress = id.key
        type = String(localized: DeviceIcons.generic.name)
        isConnected = false
        network = String(localized: "Offline")
        isBlocked = false
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: .verbatim(name), subtitle: .verbatim(subtitle), image: .init(systemName: symbol))
    }

    /// Connected devices first, by name, then those with a schedule, then the others, as recently seen (06 ›
    /// Entities).
    static func entities(of router: RouterProfile, in snapshot: Snapshot, namingRouter: Bool) -> [DeviceEntity] {
        let schedules = snapshot.schedules?.value ?? []
        let scheduled = Set(schedules.compactMap { $0.id?.uppercased() })
        // Connected ones by name, then offline ones, the most recently seen first.
        let sorted = DeviceList.sorted(snapshot.devices?.value ?? [], by: .name)
        let offline = sorted.filter { !$0.isConnected }
        let hasSchedule = { (device: DeviceSummary) in device.mac.map { scheduled.contains($0.uppercased()) } ?? false }
        let ordered = sorted.filter(\.isConnected) + offline.filter(hasSchedule) + offline.filter { !hasSchedule($0) }
        return ordered.compactMap { device in
            device.mac.map { mac in
                DeviceEntity(
                    device, mac: mac.uppercased(), on: router, schedules: schedules, namingRouter: namingRouter)
            }
        }
    }

    func matches(_ search: String) -> Bool {
        Self.any([name, macAddress, ipAddress], contain: search)
    }
}

struct DeviceQuery: EntityStringQuery {
    @Dependency private var app: AppModel

    @MainActor
    func entities(for identifiers: [String]) async throws -> [DeviceEntity] {
        await EntityCatalog(source: app).entities(for: identifiers)
    }

    @MainActor
    func suggestedEntities() async throws -> [DeviceEntity] {
        await EntityCatalog(source: app).all()
    }

    @MainActor
    func entities(matching string: String) async throws -> [DeviceEntity] {
        await EntityCatalog(source: app).entities(matching: string)
    }
}

// MARK: - Routers

/// A saved router: its name, e.g. "Home", and its model. Actions that aren't about a device have it as an optional
/// parameter; left empty, `RouterAccess` picks the router (06 › Entities).
struct RouterEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Router"
    static let defaultQuery = RouterQuery()

    /// The serial number.
    let id: String
    @Property(title: "Name") var name: String
    /// e.g. "Internet-Box 4".
    @Property(title: "Model") var model: String
    /// Where the app reaches it, e.g. "internetbox.swisscom.ch".
    @Property(title: "Address") var address: String

    init(_ profile: RouterProfile) {
        id = profile.serialNumber
        name = profile.name
        model = Words.model(profile.model)
        address = profile.address.description
    }

    init(gone serialNumber: String) {
        id = serialNumber
        name = serialNumber
        model = Words.model(nil)
        address = ""
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: .verbatim(name), subtitle: .verbatim(model), image: .init(systemName: "wifi.router"))
    }
}

struct RouterQuery: EntityQuery {
    @Dependency private var app: AppModel

    @MainActor
    func entities(for identifiers: [String]) async throws -> [RouterEntity] {
        await EntityCatalog(source: app).routers(for: identifiers)
    }

    @MainActor
    func suggestedEntities() async throws -> [RouterEntity] {
        await EntityCatalog(source: app).routers()
    }
}

// MARK: - Port forwarding

/// A port forwarding rule, as Security shows them: its name, its ports and the device it forwards them to.
struct PortForwardEntity: SnapshotEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Port forwarding rule"
    static let defaultQuery = PortForwardQuery()
    static let list = EntityCatalog.List.portForwarding

    /// "<serial number>/<the rule's ID>".
    let id: String
    let serialNumber: String
    /// The router's ID for it, e.g. "webui_minecraft".
    let ruleID: String
    @Property(title: "Name") var name: String
    /// The device's name, or else the rule's address.
    @Property(title: "Device") var device: String
    /// The ports on the internet side, e.g. "25565" or "8000-8010".
    @Property(title: "Ports") var ports: String
    /// "TCP", "UDP" or "TCP and UDP".
    @Property(title: "Protocol") var portProtocol: String
    @Property(title: "On") var isOn: Bool
    private let subtitle: String

    init(_ rule: PortForwardingRule, device: String, on router: RouterProfile, namingRouter: Bool) {
        id = EntityID(serialNumber: router.serialNumber, key: rule.id).description
        serialNumber = router.serialNumber
        ruleID = rule.id
        subtitle = Self.subtitle(Words.forwarding(rule, to: device), router: router, naming: namingRouter)
        name = rule.name
        self.device = device
        ports = rule.externalPort ?? ""
        portProtocol = rule.portProtocol.map(Words.portProtocol) ?? ""
        isOn = rule.isEnabled
    }

    init(gone id: EntityID) {
        self.id = id.description
        serialNumber = id.serialNumber
        ruleID = id.key
        subtitle = String(localized: "The router doesn't list it any more.")
        name = id.key
        device = ""
        ports = ""
        portProtocol = ""
        isOn = false
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: .verbatim(name), subtitle: .verbatim(subtitle))
    }

    /// By their first port, as Security shows them; without the router's own rules, which its web page doesn't show.
    @MainActor
    static func entities(of router: RouterProfile, in snapshot: Snapshot, namingRouter: Bool) -> [PortForwardEntity] {
        let devices = snapshot.devices?.value ?? []
        return MoreStore.shown(snapshot.portForwarding?.value ?? []).map { rule in
            let device = rule.destinationIPAddress.map { ip in
                let found = devices.filter { $0.ip == ip && DevicesStore.takesForwarding($0) }
                return (found.first(where: \.isConnected) ?? found.first).map(DeviceRow.name) ?? ip
            }
            return PortForwardEntity(rule, device: device ?? "–", on: router, namingRouter: namingRouter)
        }
    }

    func matches(_ search: String) -> Bool {
        Self.any([name, device, ports], contain: search)
    }
}

struct PortForwardQuery: EntityStringQuery {
    @Dependency private var app: AppModel

    @MainActor
    func entities(for identifiers: [String]) async throws -> [PortForwardEntity] {
        await EntityCatalog(source: app).entities(for: identifiers)
    }

    @MainActor
    func suggestedEntities() async throws -> [PortForwardEntity] {
        await EntityCatalog(source: app).all()
    }

    @MainActor
    func entities(matching string: String) async throws -> [PortForwardEntity] {
        await EntityCatalog(source: app).entities(matching: string)
    }
}

// MARK: - VPN devices

/// A device that may connect to the router's VPN (a WireGuard client): its name, and whether it's on.
struct VPNClientEntity: SnapshotEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "VPN device"
    static let defaultQuery = VPNClientQuery()
    static let list = EntityCatalog.List.vpnClients

    /// "<serial number>/<its name>": the name is its ID on the router too.
    let id: String
    let serialNumber: String
    @Property(title: "Name") var name: String
    @Property(title: "On") var isOn: Bool
    private let subtitle: String

    init(_ client: WireGuardClient, on router: RouterProfile, namingRouter: Bool) {
        id = EntityID(serialNumber: router.serialNumber, key: client.alias).description
        serialNumber = router.serialNumber
        let state = client.isEnabled ? String(localized: "On") : String(localized: "Off")
        subtitle = Self.subtitle(state, router: router, naming: namingRouter)
        name = client.alias
        isOn = client.isEnabled
    }

    init(gone id: EntityID) {
        self.id = id.description
        serialNumber = id.serialNumber
        subtitle = String(localized: "The router doesn't list it any more.")
        name = id.key
        isOn = false
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: .verbatim(name), subtitle: .verbatim(subtitle))
    }

    static func entities(of router: RouterProfile, in snapshot: Snapshot, namingRouter: Bool) -> [VPNClientEntity] {
        (snapshot.vpnClients?.value ?? [])
            .sorted { $0.alias.localizedStandardCompare($1.alias) == .orderedAscending }
            .map { VPNClientEntity($0, on: router, namingRouter: namingRouter) }
    }

    func matches(_ search: String) -> Bool {
        Self.any([name], contain: search)
    }
}

struct VPNClientQuery: EntityStringQuery {
    @Dependency private var app: AppModel

    @MainActor
    func entities(for identifiers: [String]) async throws -> [VPNClientEntity] {
        await EntityCatalog(source: app).entities(for: identifiers)
    }

    @MainActor
    func suggestedEntities() async throws -> [VPNClientEntity] {
        await EntityCatalog(source: app).all()
    }

    @MainActor
    func entities(matching string: String) async throws -> [VPNClientEntity] {
        await EntityCatalog(source: app).entities(matching: string)
    }
}
