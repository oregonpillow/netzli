import Foundation
import InternetBoxKit
import os

/// What the entities come from (06 › Entities): the saved routers and their snapshot caches, or the demo's router.
/// The app's model gives it (`AppModel`); tests give their own.
@MainActor
protocol EntitySource: RouterAccessHost {
    /// The routers to choose from, the active one first; in demo mode, the demo's.
    func entityRouters() async -> [RouterProfile]
    /// What the app last read from a router; nil in demo mode, where the demo's router answers.
    func cachedSnapshot(of serialNumber: String) -> Snapshot?
}

/// What Shortcuts' pickers list, and what a shortcut's choices are now, by their IDs (06 › Entities). From the snapshot
/// cache, so the pickers work away from home. A list the cache doesn't have yet, e.g. the VPN devices before Remote
/// access was first opened, is read from the router, when it answers.
@MainActor
struct EntityCatalog {
    /// The lists that entities come from.
    enum List: Sendable {
        /// The devices, with their schedules.
        case devices
        case portForwarding
        case vpnClients
    }

    /// How long reading a list the cache doesn't have may take: Shortcuts waits for its picker meanwhile.
    static let readLimit: Duration = .seconds(10)
    private static let logger = Logger(subsystem: "netzli", category: "entities")

    let source: any EntitySource
    /// How the lists the cache doesn't have are read.
    var access: RouterAccess

    init(source: any EntitySource) {
        self.source = source
        access = RouterAccess(host: source)
    }

    // MARK: - Routers

    func routers() async -> [RouterEntity] {
        await source.entityRouters().map(RouterEntity.init)
    }

    /// The routers with these IDs; one that's no longer saved keeps its ID, so an action says what's wrong.
    func routers(for ids: [String]) async -> [RouterEntity] {
        let routers = await routers()
        return ids.map { id in routers.first { $0.id == id } ?? RouterEntity(gone: id) }
    }

    // MARK: - Things on a router

    /// The entities of a kind on the saved routers, or on those with these serial numbers: the active router's first,
    /// each router's in the order its picker shows them.
    func all<Entity: SnapshotEntity>(
        _ kind: Entity.Type = Entity.self, on serialNumbers: Set<String>? = nil
    ) async
        -> [Entity]
    {
        let routers = await source.entityRouters()
        let chosen = routers.filter { serialNumbers?.contains($0.serialNumber) ?? true }
        let named = routers.count > 1
        // Each router's list at once: one that doesn't answer mustn't keep the others waiting.
        let snapshots = chosen.map { router in Task { await snapshot(of: router, with: Entity.list) } }
        var entities: [Entity] = []
        for (router, snapshot) in zip(chosen, snapshots) {
            entities += Entity.entities(of: router, in: await snapshot.value, namingRouter: named)
        }
        return entities
    }

    /// The entities with these IDs. One that's gone, e.g. a forgotten device, keeps its ID, so the action that has it
    /// says what's wrong (06 › Errors), rather than Shortcuts.
    func entities<Entity: SnapshotEntity>(for ids: [String]) async -> [Entity] {
        let wanted = ids.compactMap(EntityID.init)
        let found = await all(Entity.self, on: Set(wanted.map(\.serialNumber)))
        return wanted.map { id in
            found.first { $0.id == id.description } ?? Entity(gone: id)
        }
    }

    func entities<Entity: SnapshotEntity>(matching search: String) async -> [Entity] {
        let search = search.trimmingCharacters(in: .whitespaces)
        return await all(Entity.self).filter { $0.matches(search) }
    }

    /// The router's snapshot, with `list` read from the router if the cache doesn't have it.
    private func snapshot(of router: RouterProfile, with list: List) async -> Snapshot {
        var snapshot = source.cachedSnapshot(of: router.serialNumber) ?? Snapshot(serialNumber: router.serialNumber)
        guard !snapshot.has(list) else { return snapshot }
        do {
            let read = try await access.run(on: router.serialNumber, within: Self.readLimit) { box in
                try await Self.read(list, from: box)
            } cache: { read, snapshot in
                read.add(to: &snapshot)
            }
            read.add(to: &snapshot)
        } catch {
            Self.logger.notice("A list for Shortcuts can't be read: \(error, privacy: .public)")
        }
        return snapshot
    }

    /// What a read for a picker found.
    struct Read: Sendable {
        var devices: [DeviceSummary]?
        var schedules: [Schedule]?
        var portForwarding: [PortForwardingRule]?
        var vpnClients: [WireGuardClient]?
        var date = Date.now

        func add(to snapshot: inout Snapshot) {
            if let devices { snapshot.devices = Cached(value: devices, updated: date) }
            if let schedules { snapshot.schedules = Cached(value: schedules, updated: date) }
            if let portForwarding { snapshot.portForwarding = Cached(value: portForwarding, updated: date) }
            if let vpnClients { snapshot.vpnClients = Cached(value: vpnClients, updated: date) }
        }
    }

    private nonisolated static func read(_ list: List, from box: InternetBox) async throws -> Read {
        switch list {
        case .devices:
            async let devices = box.devices.summary()
            // Without the schedules, the devices are still worth listing.
            async let schedules = try? Schedule.list(in: await box.scheduler.completeSchedules(type: "ToD").body)
            return Read(devices: try await devices, schedules: await schedules)
        case .portForwarding:
            return Read(portForwarding: PortForwardingRule.list(in: try await box.firewall.portForwarding().body))
        case .vpnClients:
            return Read(vpnClients: WireGuardClient.list(in: try await box.wireguard.clients().body))
        }
    }
}

extension Snapshot {
    func has(_ list: EntityCatalog.List) -> Bool {
        switch list {
        case .devices: devices != nil
        case .portForwarding: portForwarding != nil
        case .vpnClients: vpnClients != nil
        }
    }
}

/// The ID of something on a router: its serial number and the thing's own key, e.g. a device's MAC address
/// (06 › Entities).
struct EntityID: Hashable, Sendable, CustomStringConvertible {
    var serialNumber: String
    var key: String

    init(serialNumber: String, key: String) {
        self.serialNumber = serialNumber
        self.key = key
    }

    /// "<serial number>/<key>"; nil for anything else.
    init?(_ text: String) {
        guard let slash = text.firstIndex(of: "/") else { return nil }
        serialNumber = String(text[..<slash])
        key = String(text[text.index(after: slash)...])
        if serialNumber.isEmpty || key.isEmpty { return nil }
    }

    var description: String { "\(serialNumber)/\(key)" }
}

extension LocalizedStringResource {
    /// Text that's already in the user's language, e.g. a device's name: shown as it is, not looked up in the string
    /// catalog.
    static func verbatim(_ text: String) -> LocalizedStringResource {
        LocalizedStringResource(String.LocalizationValue(text), table: "Verbatim")
    }
}
