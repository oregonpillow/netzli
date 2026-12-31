import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// 07 › P6.2: what Shortcuts' pickers list, and what a shortcut's choices are now, from the snapshot cache (06 ›
/// Entities, *Testing*).
@MainActor
@Suite("Entities")
struct EntityTests {
    static let home = profile("SN0000000001", "Home")
    static let office = profile("SN0000000002", "Office")
    static let annasIPad = "AA:BB:CC:00:00:01"
    static let lenasLaptop = "AA:BB:CC:00:00:02"
    static let gamingPC = "AA:BB:CC:00:00:03"
    static let zoesPhone = "AA:BB:CC:00:00:04"

    /// Home's cache: two connected devices, Lena's laptop offline and blocked by its schedule, the PC offline; a rule
    /// made on the web page, one a device opened, and one of the router's own; two VPN devices.
    static var homeSnapshot: Snapshot {
        var snapshot = Snapshot(serialNumber: home.serialNumber)
        let read = Date(timeIntervalSince1970: 1_700_000_000)
        snapshot.devices = Cached(
            value: [
                .sample(
                    gamingPC.lowercased(), name: "Gaming PC", connected: false, ip: "192.168.1.20", type: "computer"),
                .sample(zoesPhone, name: "Zoë's phone", ip: "192.168.1.12", type: "smartphone"),
                .sample(lenasLaptop, name: "Lena's laptop", connected: false, type: "laptop"),
                .sample(annasIPad, name: "Anna's iPad", ip: "192.168.1.10", type: "ipad"),
            ], updated: read)
        snapshot.schedules = Cached(
            value: [
                Schedule(id: lenasLaptop, isEnabled: true, periods: [.init(begin: 0, end: 604_800)], value: "Disable")
            ],
            updated: read)
        snapshot.portForwarding = Cached(
            value: [
                PortForwardingRule(
                    id: "webui_minecraft",
                    json: [
                        "Description": "minecraft", "Origin": "webui", "Enable": true, "Protocol": "6",
                        "ExternalPort": "25565", "InternalPort": "25565", "DestinationIPAddress": "192.168.1.20",
                    ]),
                PortForwardingRule(
                    id: "upnp_1",
                    json: [
                        "Description": "Game", "Origin": "upnp", "Enable": true, "Protocol": "17",
                        "ExternalPort": "3074",
                        "InternalPort": "3074", "DestinationIPAddress": "192.168.1.30",
                    ]),
                PortForwardingRule(
                    id: "internal_1",
                    json: ["Origin": "internal", "Enable": true, "Protocol": "6", "ExternalPort": "1000"]),
            ], updated: read)
        snapshot.vpnClients = Cached(
            value: [
                WireGuardClient(alias: "thomas-laptop", json: ["Enable": true]),
                WireGuardClient(alias: "Anna", json: ["Enable": false]),
            ], updated: read)
        return snapshot
    }

    static var officeSnapshot: Snapshot {
        var snapshot = Snapshot(serialNumber: office.serialNumber)
        snapshot.devices = Cached(
            value: [.sample("AA:BB:CC:00:00:09", name: "Printer", type: "printer")], updated: .now)
        return snapshot
    }

    @Test("A device picker: connected devices, then those with a schedule, then the others; the active router's first")
    func suggestedDevices() async throws {
        let source = FakeSource(
            profiles: [Self.office, Self.home], active: Self.home.serialNumber,
            snapshots: [Self.homeSnapshot, Self.officeSnapshot])
        let devices: [DeviceEntity] = await EntityCatalog(source: source).all()
        #expect(devices.map(\.name) == ["Anna's iPad", "Zoë's phone", "Lena's laptop", "Gaming PC", "Printer"])
        #expect(devices[3].id == "SN0000000001/\(Self.gamingPC)", "the MAC address in upper case")
        #expect(devices[4].serialNumber == Self.office.serialNumber)

        let ipad = devices[0]
        #expect(ipad.macAddress == Self.annasIPad)
        #expect(ipad.ipAddress == "192.168.1.10")
        #expect(ipad.type == "iPad")
        #expect(ipad.isConnected && !ipad.isBlocked)
        #expect(ipad.network == "Ethernet (ETH1)")
        #expect(String(localized: ipad.displayRepresentation.title) == "Anna's iPad")
        #expect(
            ipad.displayRepresentation.subtitle.map { String(localized: $0) } == "Ethernet (ETH1) · Home",
            "two routers: the subtitle says which")
        #expect(devices[2].isBlocked && devices[2].network == "Offline")

        let one = FakeSource(profiles: [Self.home], snapshots: [Self.homeSnapshot])
        let alone: [DeviceEntity] = await EntityCatalog(source: one).all()
        #expect(alone[0].displayRepresentation.subtitle.map { String(localized: $0) } == "Ethernet (ETH1)")
    }

    @Test("A shortcut's devices by their IDs: renamed, forgotten, and on a router that's no longer saved")
    func devicesByID() async throws {
        var renamed = Self.homeSnapshot
        renamed.devices?.value[3].name = "Anna's new name"
        renamed.devices?.value.remove(at: 0)
        let source = FakeSource(profiles: [Self.home], snapshots: [renamed])
        let ids = [
            "SN0000000001/\(Self.annasIPad)", "SN0000000001/\(Self.gamingPC)", "SN0000000009/\(Self.zoesPhone)",
            "not an ID",
        ]
        let devices: [DeviceEntity] = await EntityCatalog(source: source).entities(for: ids)
        #expect(devices.map(\.id) == Array(ids.prefix(3)))
        #expect(devices[0].name == "Anna's new name")
        #expect(devices[1].name == Self.gamingPC, "forgotten: its MAC address")
        #expect(
            devices[1].displayRepresentation.subtitle.map { String(localized: $0) }
                == "The router doesn't list it any more.")
        #expect(devices[2].serialNumber == "SN0000000009")

        let routers = await EntityCatalog(source: source).routers(for: ["SN0000000001", "SN0000000009"])
        #expect(routers.map(\.name) == ["Home", "SN0000000009"])
    }

    @Test("Searching by name, IP address or MAC address, ignoring case and accents")
    func search() async throws {
        let catalog = EntityCatalog(source: FakeSource(profiles: [Self.home], snapshots: [Self.homeSnapshot]))
        let byName: [DeviceEntity] = await catalog.entities(matching: " zoe ")
        #expect(byName.map(\.name) == ["Zoë's phone"])
        let byAddress: [DeviceEntity] = await catalog.entities(matching: "192.168.1.2")
        #expect(byAddress.map(\.name) == ["Gaming PC"])
        let byMAC: [DeviceEntity] = await catalog.entities(matching: "cc:00:00:02")
        #expect(byMAC.map(\.name) == ["Lena's laptop"])
        let rules: [PortForwardEntity] = await catalog.entities(matching: "gaming")
        #expect(rules.map(\.name) == ["minecraft"], "by its device")
        let clients: [VPNClientEntity] = await catalog.entities(matching: "THOMAS")
        #expect(clients.map(\.name) == ["thomas-laptop"])
    }

    @Test("Port forwarding rules as Security shows them, and VPN devices by name")
    func rulesAndVPNDevices() async throws {
        let catalog = EntityCatalog(source: FakeSource(profiles: [Self.home], snapshots: [Self.homeSnapshot]))
        let rules: [PortForwardEntity] = await catalog.all()
        #expect(rules.map(\.ruleID) == ["upnp_1", "webui_minecraft"], "by their first port, not the router's own")
        let minecraft = rules[1]
        #expect(minecraft.id == "SN0000000001/webui_minecraft")
        #expect(minecraft.device == "Gaming PC")
        #expect((minecraft.ports, minecraft.portProtocol, minecraft.isOn) == ("25565", "TCP", true))
        #expect(minecraft.displayRepresentation.subtitle.map { String(localized: $0) } == "TCP 25565 → Gaming PC")
        #expect(rules[0].device == "192.168.1.30", "no device has the address")

        let clients: [VPNClientEntity] = await catalog.all()
        #expect(clients.map(\.name) == ["Anna", "thomas-laptop"])
        #expect(clients.map(\.isOn) == [false, true])
        #expect(clients[1].id == "SN0000000001/thomas-laptop")
        #expect(clients[1].displayRepresentation.subtitle.map { String(localized: $0) } == "On")
    }

    @Test("A list the cache doesn't have is read from the router, when it answers, and kept")
    func readsMissingList() async throws {
        let demo = try DemoRouter.household()
        var snapshot = Self.homeSnapshot
        snapshot.portForwarding = nil
        let source = FakeSource(profiles: [Self.home, Self.office], snapshots: [snapshot])
        var catalog = EntityCatalog(source: source)
        catalog.access.link = { profile, _ in
            Self.link(profile, connection: demo, answers: profile.serialNumber == Self.home.serialNumber)
        }
        let rules: [PortForwardEntity] = await catalog.all()
        #expect(!rules.isEmpty)
        #expect(rules.allSatisfy { $0.serialNumber == Self.home.serialNumber })
        #expect(source.snapshots[Self.home.serialNumber]?.portForwarding != nil, "kept in the cache")
        #expect(source.snapshots[Self.office.serialNumber]?.portForwarding == nil, "the office didn't answer")
        #expect(await demo.changes.isEmpty)

        let clients: [VPNClientEntity] = await catalog.all()
        #expect(clients.map(\.name) == ["Anna", "thomas-laptop"], "the cache has them: nothing read")
    }

    @Test("In demo mode, the demo's router")
    func demo() async throws {
        let source = FakeSource(profiles: [Self.home], snapshots: [Self.homeSnapshot], demo: try DemoRouter.household())
        let catalog = EntityCatalog(source: source)
        let devices: [DeviceEntity] = await catalog.all()
        #expect(devices.count == 18)
        #expect(devices.first?.isConnected == true)
        #expect(devices.allSatisfy { $0.serialNumber == AppModel.demoProfile().serialNumber })
        let rules: [PortForwardEntity] = await catalog.all()
        let clients: [VPNClientEntity] = await catalog.all()
        #expect(!rules.isEmpty && !clients.isEmpty)
        #expect(await catalog.routers().map(\.model) == ["Internet-Box 4"])
    }

    @Test("The app's model: the active router first, its cache; the demo's router in demo mode")
    func appModel() async throws {
        let test = TestStorage()
        defer { test.remove() }
        test.storage.saveProfiles(
            ProfilesFile(activeSerial: Self.home.serialNumber, profiles: [Self.office, Self.home]))
        test.storage.saveSnapshot(Self.homeSnapshot)
        let app = AppModel(storage: test.storage)
        defer { app.router?.stop() }
        #expect(await app.entityRouters().map(\.serialNumber) == [Self.home.serialNumber, Self.office.serialNumber])
        #expect(app.cachedSnapshot(of: Self.home.serialNumber)?.devices?.value.count == 4)

        await app.enterDemo()
        #expect(await app.entityRouters().map(\.serialNumber) == [AppModel.demoProfile().serialNumber])
        #expect(app.cachedSnapshot(of: Self.home.serialNumber) == nil)
        app.leaveDemo()
    }

    @Test("The snapshot file keeps the newer of each value, the screens' or a job's")
    func keepingNewer() {
        var screens = Self.homeSnapshot
        var job = Snapshot(serialNumber: Self.home.serialNumber)
        job.devices = Cached(value: [], updated: .now)
        job.vpnClients = Cached(value: [], updated: .distantPast)
        job.guestTimerSeconds = Cached(value: 60, updated: .now)
        screens.portForwarding = nil
        var merged = screens.keepingNewer(from: job)
        #expect(merged.devices?.value.isEmpty == true, "the job's is newer")
        #expect(merged.vpnClients?.value.count == 2, "the screens' is newer")
        #expect(merged.guestTimerSeconds?.value == 60)
        #expect(merged.portForwarding == nil)
        merged = screens.keepingNewer(from: Self.officeSnapshot)
        #expect(merged.devices?.value.count == 4, "another router's")
    }

    @Test("The choices")
    func choices() {
        #expect(GuestDuration.allCases.map(\.hours) == [1, 4, 24, 0])
        #expect(RouterLight.both.lights == [.status, .wireless])
        #expect(DeviceFilter.allCases.map(\.filter) == [.all, .wifi, .wired, .guest])
        #expect(ScheduleChoice.follow.access == .schedule && !ScheduleChoice.follow.untilNextChange)
        #expect(
            ScheduleChoice.blockUntilNextChange.access == .block && ScheduleChoice.blockUntilNextChange.untilNextChange)
        let titles = GuestDuration.allCases.compactMap { GuestDuration.caseDisplayRepresentations[$0] }
        #expect(
            titles.map { String(localized: $0.title) } == [
                "for 1 hour", "for 4 hours", "for 1 day", "until I turn it off",
            ])
    }

    static func profile(_ serial: String, _ name: String) -> RouterProfile {
        RouterProfile(serialNumber: serial, name: name, address: try! RouterAddress("127.0.0.1:1"))
    }

    /// A router that answers who it is, or not, and takes calls with `connection`.
    nonisolated static func link(
        _ profile: RouterProfile, connection: any RouterConnection, answers: Bool
    ) -> RouterLink {
        RouterLink(
            connection: connection, isDemo: false, address: profile.address,
            probe: { _ in
                answers ? .internetBox(DeviceInfo(json: ["SerialNumber": .string(profile.serialNumber)])) : .nothing
            },
            moved: { _ in link(profile, connection: connection, answers: answers) }, logout: {},
            certificateFailure: { nil })
    }
}

/// The app, as the entities see it.
@MainActor
private final class FakeSource: EntitySource {
    var profiles: [RouterProfile]
    var activeSerial: String?
    private(set) var snapshots: [String: Snapshot]
    let demoRouter: (any RouterConnection)?

    init(
        profiles: [RouterProfile], active: String? = nil, snapshots: [Snapshot],
        demo: (any RouterConnection)? = nil
    ) {
        self.profiles = profiles
        activeSerial = active
        self.snapshots = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.serialNumber, $0) })
        demoRouter = demo
    }

    func entityRouters() async -> [RouterProfile] {
        guard demoRouter == nil else { return [AppModel.demoProfile()] }
        return profiles.filter { $0.serialNumber == activeSerial } + profiles.filter { $0.serialNumber != activeSerial }
    }

    func cachedSnapshot(of serialNumber: String) -> Snapshot? {
        demoRouter == nil ? snapshots[serialNumber] : nil
    }

    func password(serialNumber: String) -> String? { "secret" }
    func passwordRefused(serialNumber: String) {}
    func demo() async -> (profile: RouterProfile, connection: any RouterConnection)? {
        demoRouter.map { (AppModel.demoProfile(), $0) }
    }

    func updateSnapshot(of serialNumber: String?, _ update: (inout Snapshot) -> Void) {
        guard let serialNumber else { return }
        var snapshot = snapshots[serialNumber] ?? Snapshot(serialNumber: serialNumber)
        update(&snapshot)
        snapshots[serialNumber] = snapshot
    }
}
