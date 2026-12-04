import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// The stores against the demo router and against routers that can't be reached (07 › P1.11, P1 › *Done when*).
@MainActor
@Suite("Stores")
struct StoreTests {
    /// Whether a section has something to show, without a problem.
    static func expectShown<Value>(
        _ loaded: Loaded<Value>, _ name: String, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(
            loaded.value != nil && loaded.phase == .idle, "\(name): \(loaded.phase)", sourceLocation: sourceLocation)
    }

    @Test("Every store's refresh only reads, and the demo fills every section")
    func readOnly() async throws {
        let (router, demo) = try RouterStore.demo()
        await router.refresh()
        await router.devices.loadTimeLimit(for: "02:00:00:00:00:06")
        await router.devices.loadAllTimeLimits()
        await router.more.loadInternet()
        await router.more.loadRemoteAccess()
        await router.more.loadNetwork()
        await router.more.loadRouter()

        let changes = await demo.changes
        #expect(changes.isEmpty, "\(changes)")
        #expect(await demo.requests.count > 30)

        #expect(router.state == .demo)
        #expect(router.capabilities?.serialNumber == "SN0000000001")
        for (name, loaded) in [
            ("info", router.info.erased), ("wan", router.wan.erased), ("nmcStatus", router.nmcStatus.erased),
            ("conflicts", router.conflicts.erased), ("bootHistory", router.bootHistory.erased),
            ("sensors", router.sensors.erased), ("mitigation", router.mitigation.erased),
            ("memory", router.memory.erased), ("fibre", router.fibre.erased),
            ("devices", router.devices.list.erased), ("schedules", router.devices.schedules.erased),
            ("allTimeLimits", router.devices.allTimeLimits.erased), ("homeLeases", router.devices.homeLeases.erased),
            ("guestLeases", router.devices.guestLeases.erased), ("wifi", router.wifi.summary.erased),
            ("guest", router.wifi.guest.erased), ("guestTimer", router.wifi.guestTimer.erased),
            ("wifiSchedule", router.wifi.schedule.erased), ("traffic", router.more.traffic.erased),
            ("lan", router.more.lan.erased), ("rebootInfo", router.more.rebootInfo.erased),
            ("statusLight", router.more.statusLight.erased), ("wifiLight", router.more.wifiLight.erased),
            ("vpnServer", router.more.vpnServer.erased), ("vpnClients", router.more.vpnClients.erased),
            ("dynDNS", router.more.dynDNS.erased),
        ] {
            Self.expectShown(loaded, name)
        }
        Self.expectShown(try #require(router.devices.timeLimits["02:00:00:00:00:06"]), "timeLimit")

        #expect(router.devices.all.count == 18)
        #expect(router.devices.thisDevice == DemoHousehold.thisDevice)
        #expect(router.devices.blocked.contains("02:00:00:00:00:02"), "the Nintendo Switch is blocked all week")
        #expect(router.devices.newSinceLastLook == DemoHousehold.newDevices)
        #expect(router.wifi.homeCards.count == 1, "both bands share their name and password")
        #expect(router.more.vpnStatus.count == 2)
        #expect(router.alerts().contains { $0.kind == .blocked })
    }

    @Test("Not at home: the banner and what's kept, without errors in the sections")
    func notAtHome() async throws {
        let test = TestStorage()
        defer { test.remove() }
        // What the demo showed, kept as a router's snapshot.
        let (demo, _) = try RouterStore.demo()
        await demo.refresh()
        await demo.more.loadRemoteAccess()
        let serial = "SN0000000001"
        let profile = RouterProfile(serialNumber: serial, name: "Home", address: try RouterAddress("127.0.0.1:1"))
        test.storage.saveProfiles(ProfilesFile(activeSerial: serial, profiles: [profile]))
        test.storage.saveSnapshot(demo.snapshot)
        try test.storage.setPassword("not-a-real-password", serialNumber: serial)

        let app = AppModel(storage: test.storage)
        let router = try #require(app.router)
        #expect(router.state == .connecting)
        #expect(router.devices.all.count == 18, "the snapshot shows at once")
        await router.refresh()
        defer { router.stop() }

        #expect(router.state == .notAtHome)
        #expect(router.devices.all.count == 18)
        #expect(router.wifi.summary.value?.networks.isEmpty == false)
        #expect(router.wifi.summary.value?.networks.allSatisfy { $0.password == nil } == true)
        for (name, loaded) in [
            ("wan", router.wan.erased), ("devices", router.devices.list.erased), ("wifi", router.wifi.summary.erased),
            ("vpnClients", router.more.vpnClients.erased),
        ] {
            let look = SectionLook(loaded, isOffline: router.state.isOffline)
            #expect(look.showsRows && look.isDimmed && look.note == nil, "\(name)")
        }
        #expect(app.profiles.first?.lastSeen == nil, "it wasn't seen")
    }

    @Test("Another Internet Box at the router's address")
    func differentRouter() async throws {
        let other = DeviceInfo(json: ["SerialNumber": "SN0000000002", "ModelName": "IB4-00"])
        let router = RouterStore(
            profile: Self.profile, link: .fake(probe: .internetBox(other), error: Self.unreachable))
        await router.refresh()
        #expect(router.state == .differentRouter(other))
    }

    @Test("A certificate that fails the check")
    func certificate() async throws {
        let details = try JSONDecoder().decode(
            CertificateDetails.self, from: Data(#"{"host": "192.168.1.1", "reason": "Not trusted"}"#.utf8))
        let router = RouterStore(
            profile: Self.profile, link: .fake(probe: .untrustedCertificate(details), error: Self.unreachable))
        await router.refresh()
        #expect(router.state == .certificateFailed(details))
    }

    @Test("Found by its name, the router's home address is learned, and the app moves there (02 › Discovery)")
    func learnsHomeAddress() async throws {
        let info = Self.info
        let router = RouterStore(
            profile: Self.profile, link: .fake(connection: try DemoRouter.household()) { _ in .internetBox(info) })
        defer { router.stop() }
        await router.refresh()
        #expect(router.profile.homeAddress == Self.home, "the demo's nmc.lan_ip")
        #expect(router.link.address == Self.home)
        #expect(router.state == .connected)
    }

    @Test("The home address when the router answers there, otherwise the saved address")
    func homeAddressFirst() async throws {
        let (home, info) = (Self.home, Self.info)
        var profile = Self.profile
        profile.homeAddress = home
        let other = DeviceInfo(json: ["SerialNumber": "SN0000000002", "ModelName": "IB4-00"])
        for (atHome, expected) in [
            (Discovery.ProbeResult.internetBox(info), home), (.nothing, RouterAddress.standard),
            (.internetBox(other), .standard),
        ] {
            let router = RouterStore(
                profile: profile,
                link: .fake(connection: try DemoRouter.household()) { $0 == home ? atHome : .internetBox(info) })
            defer { router.stop() }
            await router.refresh()
            #expect(router.link.address == expected, "\(atHome)")
            #expect(router.state == .connected, "\(atHome)")
        }
    }

    @Test("Back at the saved address when the home address stops answering")
    func leavesHomeAddress() async throws {
        let (home, info) = (Self.home, Self.info)
        var profile = Self.profile
        profile.homeAddress = home
        let router = RouterStore(
            profile: profile,
            link: .fake(at: home, connection: try DemoRouter.household()) {
                $0 == home ? .nothing : .internetBox(info)
            })
        defer { router.stop() }
        await router.refresh()
        #expect(router.link.address == .standard)
        #expect(router.state == .connected)
    }

    @Test("The router answers who it is, but not the app's calls: busy, trying again")
    func busy() async throws {
        let info = DeviceInfo(json: ["SerialNumber": .string(Self.profile.serialNumber), "ModelName": "IB4-00"])
        let router = RouterStore(
            profile: Self.profile, link: .fake(probe: .internetBox(info), error: Self.unreachable))
        defer { router.stop() }
        let start = Date.now
        await router.refresh()
        #expect(router.state != .connected)
        for _ in 0..<200 {
            if case .busy = router.state { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let seen = Date.now
        guard case .busy(let retryAt) = router.state else {
            Issue.record("state: \(router.state)")
            return
        }
        // From when it was busy, not from the start: on a busy Mac, getting there can take seconds.
        #expect(retryAt.timeIntervalSince(start) >= 5 && retryAt.timeIntervalSince(seen) <= 5, "first after 5 s")
    }

    @Test("A refused password: Enter password, and the profile asks for it from then on")
    func wrongPassword() async throws {
        let info = DeviceInfo(json: ["SerialNumber": .string(Self.profile.serialNumber), "ModelName": "IB4-00"])
        let router = RouterStore(profile: Self.profile, link: .fake(probe: .internetBox(info), error: .wrongPassword))
        await router.refresh()
        #expect(router.state == .wrongPassword)
        #expect(router.profile.passwordNeeded)
    }

    static let profile = RouterProfile(serialNumber: "SN0000000001", name: "Home", address: .standard)
    static let info = DeviceInfo(json: ["SerialNumber": .string(profile.serialNumber), "ModelName": "IB4-00"])
    /// The demo's address on its home network.
    static let home = try! RouterAddress("192.168.0.254")
    static let unreachable = RouterError.unreachable(underlying: URLError(.cannotConnectToHost))
}

extension Loaded {
    /// The same state without the value's type, to check sections of all kinds in one list.
    var erased: Loaded<Any> {
        var loaded = Loaded<Any>(value: value.map { $0 as Any }, updated: updated)
        loaded.phase = Loaded<Any>.Phase(phase)
        return loaded
    }
}

extension Loaded.Phase {
    init<Other>(_ phase: Loaded<Other>.Phase) {
        switch phase {
        case .idle: self = .idle
        case .loading: self = .loading
        case .failed: self = .failed
        case .hidden: self = .hidden
        }
    }
}

/// A connection whose every call fails with the same error.
private actor FailingConnection: RouterConnection {
    let error: RouterError

    init(_ error: RouterError) {
        self.error = error
    }

    func call(_ call: RouterCall) async throws -> RouterAnswer { throw error }
    func download(path: String) async throws -> Data { throw error }
    func upload(path: String, field: String, filename: String, data: Data) async throws -> String { throw error }
}

extension RouterLink {
    /// A router that answers who it is with `probe`, and fails every call with `error`.
    fileprivate static func fake(probe: Discovery.ProbeResult, error: RouterError) -> RouterLink {
        fake(connection: FailingConnection(error)) { _ in probe }
    }

    /// A router at `address` that answers who it is at each address with `answers`, and takes calls through
    /// `connection` wherever it moves.
    fileprivate static func fake(
        at address: RouterAddress = .standard, connection: any RouterConnection,
        answers: @escaping @Sendable (RouterAddress) -> Discovery.ProbeResult
    ) -> RouterLink {
        RouterLink(
            connection: connection, isDemo: false, address: address, probe: { answers($0) },
            moved: { fake(at: $0, connection: connection, answers: answers) }, logout: {},
            certificateFailure: { nil })
    }
}
