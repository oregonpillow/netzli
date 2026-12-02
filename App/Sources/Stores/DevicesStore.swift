import Foundation
import InternetBoxKit

/// A device's daily time limit and today's use (01 › Devices, *Internet blocking*). No limit: `limit` is nil.
struct DeviceTimeLimit: Hashable, Sendable {
    var limit: TimeLimit?
    var use: TimeLimitUse?
}

/// The devices on the home network (01 › Devices): the list, their schedules, time limits and fixed addresses.
@MainActor
@Observable
final class DevicesStore {
    @ObservationIgnored weak var router: RouterStore?

    var list: Loaded<[DeviceSummary]>
    /// Every device's schedule, from `scheduler.complete_schedules("ToD")`: one call for all (01 › Devices).
    var schedules: Loaded<[Schedule]>
    /// Time limits of single devices, by MAC address, for their screens.
    var timeLimits: [String: Loaded<DeviceTimeLimit>] = [:]
    /// Every device's time limit, by MAC address, for Internet blocking.
    var allTimeLimits = Loaded<[String: DeviceTimeLimit]>()
    /// The fixed IP addresses on the home network and on the guest network.
    var homeLeases = Loaded<[StaticLease]>()
    var guestLeases = Loaded<[StaticLease]>()
    /// When the list was shown before it appeared this time: devices first seen since then get "New".
    private(set) var badgesSince: Date?

    init(snapshot: Snapshot?) {
        list = Loaded(snapshot?.devices)
        schedules = Loaded(snapshot?.schedules)
    }

    func refresh() async {
        guard let router else { return }
        list.start()
        schedules.start()
        async let devices = router.read("devices.summary") { try await $0.devices.summary() }
        async let schedules = readSchedules()
        let results = await (devices, schedules)
        list.apply(results.0)
        self.schedules.apply(results.1)
        if let found = results.0.value {
            router.noteDevices(found, localAddress: router.isDemo ? nil : LocalNetwork.current()?.address)
        }
    }

    /// Reads every device's schedule again, e.g. after a change to one.
    func reloadSchedules() async {
        schedules.start()
        schedules.apply(await readSchedules())
    }

    private func readSchedules() async -> ReadOutcome<[Schedule]> {
        guard let router else { return .cancelled }
        return await router.read("scheduler.complete_schedules") {
            Schedule.list(in: try await $0.scheduler.completeSchedules(type: "ToD").body)
        }
    }

    // MARK: - Looking things up

    var all: [DeviceSummary] { list.value ?? [] }
    var connected: [DeviceSummary] { all.filter(\.isConnected) }

    /// The connected devices' MAC addresses, in upper case like the router's other lists; nil before the list loads.
    var connectedMACs: Set<String>? {
        list.value.map { Set($0.filter(\.isConnected).compactMap { $0.mac?.uppercased() }) }
    }

    /// The device alone on the guest Wi-Fi, if there is one, in upper case: its speed is the guest Wi-Fi's (04 › Guest
    /// Wi-Fi).
    var aloneOnGuestWiFi: String? { DeviceList.aloneOnGuestWiFi(all) }

    /// The device with this MAC address, in any case: the router's lists don't all write them alike.
    func device(_ mac: String) -> DeviceSummary? {
        let mac = mac.uppercased()
        return all.first { $0.mac?.uppercased() == mac }
    }

    func schedule(for mac: String) -> Schedule? {
        schedules.value?.first { $0.id?.uppercased() == mac.uppercased() }
    }

    /// The devices their schedule blocks now (01 › Devices, *Blocked*).
    var blocked: Set<String> {
        Set((schedules.value ?? []).filter(\.isBlockingNow).compactMap { $0.id?.uppercased() })
    }

    /// This iPhone's MAC address, if it's in the list (02 › This iPhone).
    var thisDevice: String? {
        guard let mac = router?.profile.thisDeviceMAC, device(mac) != nil else { return nil }
        return mac
    }

    /// How this iPhone is connected to the router, for the *This iPhone* warning (01 › Safety): nil when it isn't
    /// connected to the router itself, e.g. away from home through the VPN.
    var thisDeviceConnection: DeviceConnection? {
        guard let mac = thisDevice, let device = device(mac), device.isConnected else { return nil }
        return device.connection
    }

    /// Devices first seen since the list was last shown.
    var newSinceLastLook: Set<String> {
        guard let profile = router?.profile else { return [] }
        return NewDevices.new(in: profile, since: profile.deviceListShown).intersection(all.compactMap(\.mac))
    }

    /// The "New" badges while the list is shown.
    var newBadges: Set<String> {
        guard let profile = router?.profile else { return [] }
        return NewDevices.new(in: profile, since: badgesSince).intersection(all.compactMap(\.mac))
    }

    /// The list appeared: its badges compare with the time it was shown before.
    func listAppeared() {
        badgesSince = router?.deviceListAppeared()
    }

    // MARK: - Time limits

    /// A device's time limit and today's use, for its screen: the IDs first, then its own (`mst.get`, `mst.config`,
    /// `mst.stats`). Internet blocking's list gets it too, once it's loaded.
    func loadTimeLimit(for mac: String) async {
        guard let router, let id = try? InternetBox.MST.id(mac: mac) else { return }
        defer {
            // Into Internet blocking's list as `loadAllTimeLimits()` makes it: by upper-case MAC, only with a limit.
            if allTimeLimits.value != nil, let loaded = timeLimits[mac]?.value {
                allTimeLimits.value?[mac.uppercased()] = loaded.limit == nil ? nil : loaded
            }
        }
        var loaded = timeLimits[mac] ?? Loaded()
        loaded.start()
        timeLimits[mac] = loaded
        let ids = await router.read("mst.get") { Set(TimeLimit.ids(in: try await $0.mst.get().body)) }
        guard let found = ids.value else {
            timeLimits[mac]?.apply(ids.map { _ in DeviceTimeLimit() })
            return
        }
        guard found.contains(id) else {
            timeLimits[mac]?.apply(.value(DeviceTimeLimit()))
            return
        }
        async let config = router.read("mst.config") { TimeLimit(json: try await $0.mst.config(id: id).body) }
        async let stats = router.read("mst.stats") { TimeLimitUse(json: try await $0.mst.stats(id: id).body) }
        let (limit, use) = await (config, stats)
        switch limit {
        case .value(let limit): timeLimits[mac]?.apply(.value(DeviceTimeLimit(limit: limit, use: use.value)))
        case .hidden: timeLimits[mac]?.apply(.value(DeviceTimeLimit()))
        default: timeLimits[mac]?.apply(limit.map { DeviceTimeLimit(limit: $0) })
        }
    }

    /// Every device's time limit, for Internet blocking: today's use only for limits below a whole day.
    func loadAllTimeLimits() async {
        guard let router else { return }
        allTimeLimits.start()
        let ids = await router.read("mst.get") { TimeLimit.ids(in: try await $0.mst.get().body) }
        guard let found = ids.value else {
            allTimeLimits.apply(ids.map { _ in [:] })
            return
        }
        var limits: [String: DeviceTimeLimit] = [:]
        var failure: ReadOutcome<[String: DeviceTimeLimit]>?
        await withTaskGroup(of: (String, ReadOutcome<TimeLimit>).self) { group in
            for id in found {
                group.addTask {
                    (id, await router.read("mst.config") { TimeLimit(json: try await $0.mst.config(id: id).body) })
                }
            }
            for await (id, outcome) in group {
                switch outcome {
                case .value(let limit): limits[Self.mac(limit: limit, id: id)] = DeviceTimeLimit(limit: limit)
                case .hidden: break
                case .failed(let error): failure = .failed(error)
                case .connectionLost: failure = .connectionLost
                case .cancelled: failure = .cancelled
                }
            }
        }
        if let failure {
            allTimeLimits.apply(failure)
            return
        }
        let limited = limits.filter { $0.value.limit?.hasLimit == true }.keys
        await withTaskGroup(of: (String, TimeLimitUse?).self) { group in
            for mac in limited {
                guard let id = try? InternetBox.MST.id(mac: mac) else { continue }
                group.addTask {
                    (
                        mac,
                        await router.read("mst.stats") { TimeLimitUse(json: try await $0.mst.stats(id: id).body) }.value
                    )
                }
            }
            for await (mac, use) in group { limits[mac]?.use = use }
        }
        allTimeLimits.apply(.value(limits))
        for (mac, limit) in limits { timeLimits[mac] = Loaded(value: limit, updated: .now) }
    }

    /// The MAC address of a time limit: its subject, or else its ID with colons.
    static func mac(limit: TimeLimit, id: String) -> String {
        if let mac = limit.mac { return mac }
        let pairs = stride(from: 0, to: id.count, by: 2).map { offset in
            let start = id.index(id.startIndex, offsetBy: offset)
            return String(id[start..<(id.index(start, offsetBy: 2, limitedBy: id.endIndex) ?? id.endIndex)])
        }
        return pairs.joined(separator: ":").uppercased()
    }

    // MARK: - Fixed IP addresses

    func loadFixedAddresses() async {
        guard let router else { return }
        homeLeases.start()
        guestLeases.start()
        async let home = router.read("dhcp.static_leases") {
            StaticLease.list(in: try await $0.dhcp.staticLeases(pool: .default).body)
        }
        async let guest = router.read("dhcp.static_leases") {
            StaticLease.list(in: try await $0.dhcp.staticLeases(pool: .guest).body)
        }
        let results = await (home, guest)
        homeLeases.apply(results.0)
        guestLeases.apply(results.1)
    }

    /// The network a device is on, or last was, for its fixed IP address (01 › Devices): the guest Wi-Fi's, or the
    /// home network's.
    static func pool(of device: DeviceSummary) -> InternetBox.DHCP.Pool {
        if case .wifi(_, guest: true) = device.connection { return .guest }
        return .default
    }

    /// The fixed IP addresses of the home or the guest network.
    func leases(in pool: InternetBox.DHCP.Pool) -> Loaded<[StaticLease]> {
        pool == .guest ? guestLeases : homeLeases
    }

    /// A device's fixed IP address on the home or the guest network.
    func fixedAddress(of mac: String, in pool: InternetBox.DHCP.Pool) -> StaticLease? {
        let mac = mac.uppercased()
        return (leases(in: pool).value ?? []).first { $0.mac == mac }
    }

    // MARK: - Port forwarding and the DMZ (A)

    /// Whether port forwarding and the DMZ may send connections to a device, as on the router's web page (01 ›
    /// Security (A)): on the home network, and not a VPN device, whose MAC address starts with "76:70:6E" ("vpn"), nor
    /// a TV box, which the provider runs.
    static func takesForwarding(_ device: DeviceSummary) -> Bool {
        if case .wifi(_, guest: true) = device.connection { return false }
        if device.mac?.uppercased().hasPrefix("76:70:6E:") == true { return false }
        return device.type?.lowercased().hasPrefix("tv box") != true
    }

    /// Where port forwarding and the DMZ send a device's connections: its fixed IP address on the home network, or else,
    /// while it's connected, its IPv4 address now. nil for a device they can't send them to.
    func forwardingTarget(_ device: DeviceSummary) -> ForwardingTarget? {
        guard Self.takesForwarding(device) else { return nil }
        if let mac = device.mac, let lease = fixedAddress(of: mac, in: .default) {
            return ForwardingTarget(device: device, address: lease.ipAddress, isFixed: true)
        }
        guard device.isConnected, let ip = device.ip, IPv4Address(ip) != nil else { return nil }
        return ForwardingTarget(device: device, address: ip, isFixed: false)
    }

    /// The devices that port forwarding and the DMZ can send connections to: connected ones by name, then offline ones
    /// with a fixed IP address, by when they were last seen.
    var forwardingTargets: [ForwardingTarget] {
        DeviceList.sorted(all, by: .name).compactMap(forwardingTarget)
    }

    /// The device at an address on the home network, e.g. a rule's: the one with this fixed IP address, or else the
    /// one that has it now, or last had it.
    func device(at ip: String) -> DeviceSummary? {
        if let lease = homeLeases.value?.first(where: { $0.ipAddress == ip }), let device = device(lease.mac) {
            return device
        }
        let home = all.filter { $0.ip == ip && Self.takesForwarding($0) }
        return home.first(where: \.isConnected) ?? home.first
    }

    /// The name of the device that a port forwarding rule sends connections to, or else the rule's address.
    func deviceName(for rule: PortForwardingRule) -> String {
        guard let ip = rule.destinationIPAddress else { return "–" }
        return device(at: ip).map(DeviceRow.name) ?? ip
    }

    func addToSnapshot(_ snapshot: inout Snapshot) {
        snapshot.devices = list.cached
        snapshot.schedules = schedules.cached
    }
}
