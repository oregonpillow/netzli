import Foundation
import InternetBoxKit
import LiveMetrics

/// What the actions need from the app, besides the routers and their caches (06 › Actions). The app's model gives it
/// (`AppModel`); tests give their own.
@MainActor
protocol ActionHost: EntitySource {
    /// How this iPhone is connected to a router, as the app last saw it, for the *This iPhone* warning: nil when it
    /// isn't connected to the router itself, e.g. away from home through the VPN.
    func thisIPhoneConnection(to router: RouterProfile) -> DeviceConnection?
    /// What the app last found the router can do, e.g. its internet interface.
    func capabilities(of router: RouterProfile) -> Capabilities?
    /// Whether Advanced mode is on in the app: the Advanced actions run only then (06 › Advanced).
    var advancedMode: Bool { get }
}

/// The question an action asks before a change, as the app asks it (06 › Asking first).
struct ActionQuestion: Hashable, Sendable {
    /// The catalog's question, e.g. "Restart the router? Internet and Wi-Fi will be down for a few minutes."
    var text: String
    /// "This iPhone will lose its connection to the router too.", when it will.
    var warning: String?
    /// The confirm button: "Restart" or "Turn off".
    var confirm: String

    var dialog: String { [text, warning].compactMap(\.self).joined(separator: " ") }
}

/// Why an action can't do its job, apart from the router and the connection (`RouterAccessError`).
enum ActionError: Error, Hashable, CustomLocalizedStringResourceConvertible {
    /// *Change schedule for now*, for a device without a schedule of its own, with its name.
    case noSchedule(String)
    /// *Change schedule for now*, allowing or blocking with a schedule that's off.
    case scheduleOff(String)
    /// An Advanced action while Advanced mode is off.
    case advancedModeOff

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noSchedule(let name): "\(name) has no schedule."
        case .scheduleOff(let name): "\(name)'s schedule is off."
        case .advancedModeOff: "Turn on Advanced mode in the app to use this."
        }
    }
}

/// What the actions in Shortcuts do (06 › Actions): each through `RouterAccess`, like the app's screens, and what
/// Shortcuts shows after it. The intents only pass their parameters on.
@MainActor
struct Actions {
    let host: any ActionHost
    var access: RouterAccess
    /// Asks the question; throws when the user doesn't confirm. The intent's `requestConfirmation`.
    var confirm: @MainActor (ActionQuestion) async throws -> Void
    var now: () -> Date = { .now }

    init(host: any ActionHost, confirm: @escaping @MainActor (ActionQuestion) async throws -> Void) {
        self.host = host
        access = RouterAccess(host: host)
        self.confirm = confirm
    }

    // MARK: - Internet

    /// What *Check internet* reads.
    struct InternetRead: Sendable {
        var wan: WANStatus
        var info: DeviceInfo?
        /// `devices.network_xt`'s samples, if the router gave them.
        var samples: JSONValue?
        var router: RouterProfile
        var date: Date
    }

    /// *Check internet*: whether it works, the line, the public IPv4 address, the speed now from the router's history
    /// (as on Home) and the router's uptime.
    func checkInternet(on serialNumber: String?) async throws -> (InternetStatus, LocalizedStringResource) {
        let date = now()
        let read = try await access.run(on: serialNumber) { box, router in
            async let wan = box.nmc.wanStatus(details: true)
            async let info = try? box.devices.info()
            async let samples = try? box.devices.networkXT()
            return InternetRead(
                wan: WANStatus(json: try await wan.body), info: await info.map { DeviceInfo(json: $0.body) },
                samples: await samples?.body, router: router, date: date)
        } cache: { read, snapshot in
            snapshot.wan = Cached(value: read.wan, updated: read.date)
            if let info = read.info { snapshot.info = Cached(value: info, updated: read.date) }
        }
        let capabilities = host.capabilities(of: read.router)
        let speed = read.samples.flatMap { samples in
            Self.speedNow(
                in: samples, interface: capabilities?.line.interface,
                kind: capabilities?.line.kind ?? InternetLine.kind(linkType: read.wan.linkType))
        }
        let status = InternetStatus()
        status.isWorking = read.wan.isConnected
        status.connectionType = Words.line(read.wan, capabilities: capabilities)
        status.publicIPv4Address = read.wan.ipAddress.flatMap { $0.isEmpty || $0 == "0.0.0.0" ? nil : $0 }
        status.download = speed.map { Self.mbps($0.down) }
        status.upload = speed.map { Self.mbps($0.up) }
        status.uptime = read.info?.upTime.map { Measurement(value: Double($0), unit: .seconds) }
        guard status.isWorking else { return (status, "Your internet isn't working.") }
        guard let speed else { return (status, "Your internet is working.") }
        let down = Words.speed(speed.down)
        let up = Words.speed(speed.up)
        return (status, "Your internet is working. Right now it's using \(down) down and \(up) up.")
    }

    /// The internet's speed now from `devices.network_xt`'s samples, as Home's figure: the interface the app found,
    /// if the samples have it, else the one they have (`InternetLine.interface`).
    nonisolated static func speedNow(in samples: JSONValue, interface: String?, kind: InternetLine.Kind) -> Speed? {
        let sampled = interface.flatMap { name in samples.arrayValue?.contains { $0[name] != nil } == true ? name : nil
        }
        guard let interface = sampled ?? InternetLine.interface(kind: kind, mibs: nil, samples: samples) else {
            return nil
        }
        var series = Series<Counters>()
        series.addHistory(
            EventLogSample.list(in: samples, interface: interface).map { .init($0, source: .internet, offset: 0) })
        guard let latest = series.latest else { return nil }
        return series.currentSpeed(now: latest.date)
    }

    /// Bit/s in Mbit/s, to one decimal.
    nonisolated static func mbps(_ bitsPerSecond: Double) -> Double {
        (bitsPerSecond / 100_000).rounded() / 10
    }

    // MARK: - Devices

    /// *Get devices*: the router's list now, filtered as the device list filters it, in the order of the pickers.
    func devices(
        _ filter: DeviceFilter, connectedOnly: Bool, on serialNumber: String?
    ) async throws -> ([DeviceEntity], LocalizedStringResource) {
        let (read, router) = try await access.run(on: serialNumber) { box, router in
            (try await EntityCatalog.read(.devices, from: box), router)
        } cache: { found, snapshot in
            found.0.add(to: &snapshot)
        }
        let schedules = read.schedules ?? host.cachedSnapshot(of: router.serialNumber)?.schedules?.value ?? []
        let blocked = Set(schedules.filter(\.isBlockingNow).compactMap { $0.id?.uppercased() })
        var devices = DeviceList.filtered(read.devices ?? [], filter: filter.filter, search: "", blocked: blocked)
        if connectedOnly { devices = devices.filter(\.isConnected) }
        var snapshot = Snapshot(serialNumber: router.serialNumber)
        snapshot.devices = Cached(value: devices, updated: read.date)
        snapshot.schedules = Cached(value: schedules, updated: read.date)
        let naming = await host.entityRouters().count > 1
        let entities = DeviceEntity.entities(of: router, in: snapshot, namingRouter: naming)
        guard filter == .all, connectedOnly else { return (entities, "\(entities.count) devices") }
        let wifi = devices.filter(\.isOnWiFi).count
        let wired = devices.filter(\.isWired).count
        return (entities, "\(devices.count) devices are connected: \(wifi) on Wi-Fi and \(wired) wired.")
    }

    /// *Is device connected*: from the router's list now, and how it's connected.
    func isConnected(_ device: DeviceEntity) async throws -> (Bool, LocalizedStringResource) {
        let mac = device.macAddress
        let read = try await access.run(on: device.serialNumber) { box in
            EntityCatalog.Read(devices: try await box.devices.summary())
        } cache: { read, snapshot in
            read.add(to: &snapshot)
        }
        guard let found = read.devices?.first(where: { $0.mac?.uppercased() == mac }) else {
            throw RouterAccessError.deviceGone(device.name)
        }
        let name = DeviceRow.name(found)
        guard found.isConnected else { return (false, "\(name) isn't connected.") }
        guard let link = Words.link(of: found) else { return (true, "\(name) is connected.") }
        return (true, "\(name) is connected, on \(link).")
    }

    /// *Block internet*, like the device's switch (01 › Devices): a device without a schedule is blocked until it's
    /// allowed again; one with a schedule follows it again.
    func block(_ device: DeviceEntity) async throws -> LocalizedStringResource {
        try await block(mac: device.macAddress, name: device.name, isListed: device.isListed, on: device.serialNumber)
    }

    /// *Block internet* for a device by its MAC address, e.g. from a new device's alert (06 › Alerts).
    func block(mac: String, name: String, isListed: Bool, on serial: String) async throws -> LocalizedStringResource {
        let schedule = try await changeDevice(mac: mac, name: name, isListed: isListed, on: serial) { box, mac in
            Schedule.single(in: try await box.devices.block(mac: mac).body)
        }
        return Self.access(of: name, with: schedule)
    }

    /// *Allow internet*: the schedule and the time limit off, and kept.
    func allow(_ device: DeviceEntity) async throws -> LocalizedStringResource {
        _ = try await changeDevice(device) { box, mac in
            Schedule.single(in: try await box.devices.unblock(mac: mac).body)
        }
        return "\(device.name) can use the internet again."
    }

    /// *Change schedule for now*, as the device's screen offers it (01 › Devices): only for a schedule of the device's
    /// own; allowing or blocking until it next changes only while it's on.
    func changeSchedule(_ device: DeviceEntity, to choice: ScheduleChoice) async throws -> LocalizedStringResource {
        let name = device.name
        let schedule = try await changeDevice(device) { box, mac in
            let current = Schedule.single(in: try await box.scheduler.deviceSchedule(mac: mac).body)
            guard let current else { throw ActionError.noSchedule(name) }
            if choice != .follow {
                guard current.isEnabled else { throw ActionError.scheduleOff(name) }
                // *Block internet*'s schedule blocks all week: it never changes.
                guard current.nextChange(after: 0) != nil else { throw ActionError.noSchedule(name) }
            }
            return Schedule.single(
                in: try await box.scheduler.overrideDeviceSchedule(
                    mac: mac, access: choice.access, untilNextChange: choice.untilNextChange
                ).body)
        }
        switch choice {
        case .follow: return Self.access(of: name, with: schedule)
        case .allowUntilNextChange: return "\(name) is allowed until its schedule next blocks."
        case .blockUntilNextChange: return "\(name) is blocked until its schedule next allows."
        }
    }

    /// *Wake device*, with Wake-on-LAN.
    func wake(_ device: DeviceEntity) async throws -> LocalizedStringResource {
        let mac = device.macAddress
        let name = device.name
        let isListed = device.isListed
        try await access.run(on: device.serialNumber) { box in
            try await Self.checkListed(mac, name: name, isListed: isListed, box: box)
            _ = try await box.devices.wakeOnLAN(mac: mac)
        }
        return "Sent. The device shows as connected once it's awake."
    }

    /// A change of a device's internet access, which answers with its schedule: kept in the cache.
    private func changeDevice(
        _ device: DeviceEntity, _ change: @escaping @Sendable (InternetBox, String) async throws -> Schedule?
    ) async throws -> Schedule? {
        try await changeDevice(
            mac: device.macAddress, name: device.name, isListed: device.isListed, on: device.serialNumber, change)
    }

    private func changeDevice(
        mac: String, name: String, isListed: Bool, on serialNumber: String,
        _ change: @escaping @Sendable (InternetBox, String) async throws -> Schedule?
    ) async throws -> Schedule? {
        try await access.run(on: serialNumber) { box in
            try await Self.checkListed(mac, name: name, isListed: isListed, box: box)
            return try await change(box, mac)
        } cache: { schedule, snapshot in
            snapshot.setSchedule(schedule, of: mac)
        }
    }

    /// A device the cache doesn't list may still be on the router's list: if it isn't, it's gone (06 › Entities).
    private nonisolated static func checkListed(
        _ mac: String, name: String, isListed: Bool, box: InternetBox
    ) async throws {
        guard !isListed else { return }
        let devices = try await box.devices.summary()
        guard devices.contains(where: { $0.mac?.uppercased() == mac }) else {
            throw RouterAccessError.deviceGone(name)
        }
    }

    /// What a device's schedule means for it now, after *Block internet* or *Follow the schedule*.
    static func access(of name: String, with schedule: Schedule?) -> LocalizedStringResource {
        guard let schedule, schedule.isEnabled else { return "\(name) can use the internet again." }
        if schedule.blocksAllWeek { return "\(name) can't use the internet now." }
        return schedule.isBlockingNow
            ? "\(name) follows its schedule again. It's blocked now."
            : "\(name) follows its schedule again. It's allowed now."
    }

    // MARK: - Wi-Fi

    /// *Turn guest Wi-Fi on or off*. Turning it on fails while Wi-Fi is off, with the kit's words.
    func setGuestWiFi(
        _ on: Bool, for duration: GuestDuration, askFirst: Bool, on serialNumber: String?
    ) async throws -> LocalizedStringResource {
        let hours = duration.hours
        let router = try await ask(
            "wifi.set_guest_enabled", ["enable": .bool(on), "hours": JSONValue(hours)],
            cutOff: on ? .nothing : .guestWiFi, on: serialNumber, askFirst: askFirst)
        let date = now()
        try await access.run(on: router) { box in
            try await Self.cuttingOff(!on) { _ = try await box.wifi.setGuestEnabled(on, hours: hours) }
        } cache: { _, snapshot in
            var guest = snapshot.guest?.value ?? GuestNetwork(json: [:])
            guest.isEnabled = on
            if on {
                guest.turnsOffAt = hours > 0 ? date.addingTimeInterval(TimeInterval(hours * 3600)) : nil
                snapshot.guestTimerSeconds = Cached(value: hours * 3600, updated: date)
            }
            snapshot.guest = Cached(value: guest, updated: date)
        }
        guard on else { return "The guest Wi-Fi is off." }
        guard hours > 0 else { return "The guest Wi-Fi is on." }
        return Self.guestOn(until: date.addingTimeInterval(TimeInterval(hours * 3600)), now: date)
    }

    /// What *Get guest Wi-Fi* reads.
    struct GuestRead: Sendable {
        var guest: GuestNetwork
        var secondsLeft: Int
        var name: String?
        var devices: EntityCatalog.Read
        var router: RouterProfile
        var date: Date
    }

    /// *Get guest Wi-Fi*: on or off, until when, its name and the devices on it.
    func guestWiFi(on serialNumber: String?) async throws -> (GuestWiFiStatus, LocalizedStringResource) {
        let date = now()
        let read = try await access.run(on: serialNumber) { box, router in
            async let guest = box.wifi.guest()
            async let secondsLeft = box.wifi.guestSecondsLeft()
            async let summary = try? box.wifi.summary()
            async let devices = EntityCatalog.read(.devices, from: box)
            let name = await summary?.networks.first { $0.isGuest && $0.ssid?.isEmpty == false }?.ssid
            return GuestRead(
                guest: GuestNetwork(json: try await guest.body), secondsLeft: try await secondsLeft, name: name,
                devices: try await devices, router: router, date: date)
        } cache: { read, snapshot in
            snapshot.guest = Cached(value: read.guest, updated: read.date)
            snapshot.guestTimerSeconds = Cached(value: read.secondsLeft, updated: read.date)
            read.devices.add(to: &snapshot)
        }
        var snapshot = Snapshot(serialNumber: read.router.serialNumber)
        snapshot.devices = Cached(
            value: (read.devices.devices ?? []).filter { $0.isConnected && $0.isOnGuestWiFi }, updated: read.date)
        snapshot.schedules = read.devices.schedules.map { Cached(value: $0, updated: read.date) }
        let naming = await host.entityRouters().count > 1
        let status = GuestWiFiStatus()
        status.isOn = read.guest.isEnabled
        status.name = read.name
        status.devices = DeviceEntity.entities(of: read.router, in: snapshot, namingRouter: naming)
        guard read.guest.isEnabled else { return (status, "The guest Wi-Fi is off.") }
        guard read.secondsLeft > 0 else { return (status, "The guest Wi-Fi is on.") }
        let end = read.date.addingTimeInterval(TimeInterval(read.secondsLeft))
        status.turnsOff = end
        return (status, Self.guestOn(until: end, now: read.date))
    }

    /// "The guest Wi-Fi is on. It turns off at 22:15.", or "tomorrow at", or on another day.
    static func guestOn(until end: Date, now: Date, calendar: Calendar = .current) -> LocalizedStringResource {
        let time = end.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(end, inSameDayAs: now) { return "The guest Wi-Fi is on. It turns off at \(time)." }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(end, inSameDayAs: tomorrow)
        {
            return "The guest Wi-Fi is on. It turns off tomorrow at \(time)."
        }
        let day = end.formatted(date: .abbreviated, time: .shortened)
        return "The guest Wi-Fi is on. It turns off on \(day)."
    }

    /// The network *Share Wi-Fi* and *Get Wi-Fi password* give: the one asked for, or by default the guest network
    /// while it's on, otherwise the home network. Its first card, as the Wi-Fi tab shows them (01 › Wi-Fi). Read from
    /// the router: the cache has no passwords.
    func sharedNetwork(_ choice: WiFiNetworkChoice?, on serialNumber: String?) async throws -> SharedNetwork {
        let (summary, guest) = try await access.run(on: serialNumber) { box in
            async let summary = box.wifi.summary()
            async let guest = box.wifi.guest()
            return (try await summary, GuestNetwork(json: try await guest.body))
        }
        let isGuest = choice.map { $0 == .guest } ?? guest.isEnabled
        let networks = summary.networks.filter { $0.isGuest == isGuest }
        guard let network = SharedNetwork.merged(WiFiStore.cards(networks)).first else {
            throw RouterAccessError.notAvailable
        }
        return network
    }

    /// *Turn Wi-Fi on or off*: every Wi-Fi network, the guest Wi-Fi's too.
    func setWiFi(_ on: Bool, askFirst: Bool, on serialNumber: String?) async throws {
        let router = try await ask(
            "wifi.set_enabled", ["enable": .bool(on)], cutOff: on ? .nothing : .wifi, on: serialNumber,
            askFirst: askFirst)
        let date = now()
        try await access.run(on: router) { box in
            try await Self.cuttingOff(!on) { _ = try await box.wifi.setEnabled(on) }
        } cache: { _, snapshot in
            guard var wifi = snapshot.wifi?.value else { return }
            wifi.enabled = on
            snapshot.wifi = Cached(value: wifi, updated: date)
        }
    }

    // MARK: - Router

    /// *Set router lights*: below 30 %, a light is off (08 › H24), so it's sent as off, as the app's sliders do.
    func setLights(_ light: RouterLight, brightness: Int, on serialNumber: String?) async throws {
        let brightness = brightness < 30 ? 0 : min(brightness, 100)
        let lights = light.lights
        try await access.run(on: serialNumber) { box in
            for light in lights { _ = try await box.led.set(light, brightness: brightness) }
        }
    }

    /// *Turn VPN device on or off*: whether it may connect. The kit says when the router has no VPN device of that
    /// name.
    func setVPNClient(_ client: VPNClientEntity, on: Bool) async throws {
        let name = client.name
        let date = now()
        try await access.run(on: client.serialNumber) { box in
            _ = try await box.wireguard.setClient(name: name, enabled: on)
        } cache: { _, snapshot in
            guard var clients = snapshot.vpnClients?.value,
                let index = clients.firstIndex(where: { $0.alias == name })
            else { return }
            clients[index].isEnabled = on
            snapshot.vpnClients = Cached(value: clients, updated: date)
        }
    }

    /// *Restart router*.
    func restart(askFirst: Bool, on serialNumber: String?) async throws -> LocalizedStringResource {
        let router = try await ask("nmc.reboot", [:], cutOff: .restart, on: serialNumber, askFirst: askFirst)
        try await access.run(on: router) { box in
            try await Self.cuttingOff(true) { _ = try await box.nmc.reboot() }
        }
        return "Your router is restarting. Internet and Wi-Fi are back in about 3 minutes."
    }

    // MARK: - Advanced

    /// *Turn port forwarding on or off*: the rule keeps the rest of its settings. Turning on a rule that would take the
    /// VPN's port while the VPN is on fails with the kit's refusal: the app asks to turn the VPN off first, an action
    /// doesn't (01 › Security (A)).
    func setPortForwarding(_ rule: PortForwardEntity, on: Bool) async throws {
        try checkAdvancedMode()
        let id = rule.ruleID
        let date = now()
        _ = try await access.run(on: rule.serialNumber) { box in
            _ = try await box.firewall.enablePortForwarding(name: id, enable: on)
            return PortForwardingRule.list(in: try await box.firewall.portForwarding().body)
        } cache: { rules, snapshot in
            snapshot.portForwarding = Cached(value: rules, updated: date)
        }
    }

    /// *Set DNS servers for devices*: up to 2 IPv4 addresses, e.g. a Pi-hole; none gives devices the router again.
    /// Checked as the kit checks them, before the router is contacted.
    func setDNSServers(_ servers: [String], on serialNumber: String?) async throws -> LocalizedStringResource {
        try checkAdvancedMode()
        let servers = servers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        do {
            _ = try InternetBox.DNS.checkedServers(servers, version: .ipv4)
        } catch {
            throw RouterAccess.failure(error)
        }
        try await access.run(on: serialNumber) { box in
            _ = try await box.dns.setDeviceServers(servers)
        }
        return servers.isEmpty
            ? "Devices ask the router again when they next reconnect."
            : "Devices use the new DNS servers when they next reconnect."
    }

    /// The Advanced actions run only while Advanced mode is on (06 › Advanced): checked before anything else.
    private func checkAdvancedMode() throws {
        guard host.advancedMode else { throw ActionError.advancedModeOff }
    }

    // MARK: - Asking first

    /// Asks the app's question first, when *Ask first* is on and the app would ask (06 › Asking first), with the
    /// *This iPhone* warning: once the router answers, so there's no question when it can't be reached. Returns the
    /// router to run on.
    private func ask(
        _ function: String, _ arguments: [String: JSONValue], cutOff: CutOff, on serialNumber: String?,
        askFirst: Bool
    ) async throws -> String? {
        guard askFirst, let catalog = FunctionCatalog.function(named: function),
            let question = catalog.question(for: arguments)
        else { return serialNumber }
        let router = try await access.router(serialNumber)
        let warning = cutOff.cutsOff(host.thisIPhoneConnection(to: router)) ? ChangeCoordinator.thisIPhoneWarning : nil
        try await confirm(
            ActionQuestion(
                text: String(localized: String.LocalizationValue(question)), warning: warning,
                confirm: ChangeCoordinator.confirmTitle(for: catalog)))
        return router.serialNumber
    }

    /// A change that may cut this job's connection off, e.g. Wi-Fi off from this iPhone on Wi-Fi, or a restart: a
    /// connection lost before the answer means the router is making it. The router answered who it is a moment ago.
    private nonisolated static func cuttingOff(
        _ cuts: Bool, _ change: @Sendable () async throws -> Void
    ) async throws {
        do {
            try await change()
        } catch RouterError.unreachable where cuts {
            return
        }
    }
}

extension Snapshot {
    /// A device's schedule, as a change answered it; nil when it has none.
    mutating func setSchedule(_ schedule: Schedule?, of mac: String, updated: Date = .now) {
        var list = schedules?.value ?? []
        list.removeAll { $0.id?.uppercased() == mac }
        if let schedule { list.append(schedule) }
        schedules = Cached(value: list, updated: updated)
    }
}
