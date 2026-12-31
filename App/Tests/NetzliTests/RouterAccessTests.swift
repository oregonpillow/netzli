import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// 07 › P6.1: `RouterAccess` finds a saved router, logs in, runs one job and logs out, and says what went wrong in the
/// app's words (06 › RouterAccess, *Errors*).
@MainActor
@Suite("Router access")
struct RouterAccessTests {
    static let home = profile("SN0000000001", "192.168.1.1")
    static let office = profile("SN0000000002", "192.168.2.1")
    nonisolated static let answer = #"{"status": {"SerialNumber": "SN0000000001"}}"#

    @Test("The active router does the job, and its session ends")
    func activeRouter() async throws {
        let host = FakeHost(profiles: [Self.office, Self.home], active: Self.home.serialNumber)
        let routers = FakeRouters(answering: [Self.home, Self.office])
        let info = try await routers.access(host).run { DeviceInfo(json: try await $0.devices.info().body) }
        #expect(info.serialNumber == "SN0000000001")
        #expect(await routers.used == [Self.home.serialNumber])
        #expect(await routers.loggedOut == [Self.home.serialNumber])
    }

    @Test("Another saved router does it when the active one doesn't answer; one asked for is the only one")
    func otherRouter() async throws {
        let host = FakeHost(profiles: [Self.home, Self.office], active: Self.home.serialNumber)
        let routers = FakeRouters(answering: [Self.office])
        _ = try await routers.access(host).run { try await $0.devices.info() }
        #expect(await routers.used == [Self.office.serialNumber])

        let error = await #expect(throws: RouterAccessError.self) {
            try await routers.access(host).run(on: Self.home.serialNumber) { try await $0.devices.info() }
        }
        #expect(error == .unreachable)
        await #expect(throws: RouterAccessError.noRouter) {
            try await routers.access(host).run(on: "SN0000000009") { try await $0.devices.info() }
        }
        await #expect(throws: RouterAccessError.noRouter) {
            try await routers.access(FakeHost(profiles: [])).run { try await $0.devices.info() }
        }
    }

    @Test("At its home address, when it answers there")
    func homeAddress() async throws {
        var profile = Self.profile("SN0000000001", "internetbox.swisscom.ch")
        profile.homeAddress = try RouterAddress("192.168.1.1")
        let routers = FakeRouters(answering: [profile], at: ["192.168.1.1"])
        _ = try await routers.access(FakeHost(profiles: [profile])).run { try await $0.devices.info() }
        #expect(await routers.addresses == ["192.168.1.1"])
    }

    @Test("Nothing answers, or only a certificate that fails the check")
    func notFound() async throws {
        let host = FakeHost(profiles: [Self.home])
        await #expect(throws: RouterAccessError.unreachable) {
            try await FakeRouters(answering: []).access(host).run { try await $0.devices.info() }
        }
        let other = Self.profile("SN0000000009", "192.168.1.1")
        await #expect(throws: RouterAccessError.unreachable, "another Internet Box answers") {
            try await FakeRouters(answering: [], others: [other]).access(host).run { try await $0.devices.info() }
        }
        await #expect(throws: RouterAccessError.certificate) {
            try await FakeRouters(answering: [], certificate: true).access(host).run { try await $0.devices.info() }
        }
    }

    @Test("A refused password isn't tried again; a blocked login isn't a wrong password")
    func password() async throws {
        let host = FakeHost(profiles: [Self.home])
        let refusing = FakeRouters(answering: [Self.home], failure: .wrongPassword)
        await #expect(throws: RouterAccessError.wrongPassword) {
            try await refusing.access(host).run { try await $0.devices.info() }
        }
        #expect(host.refused == [Self.home.serialNumber])
        #expect(await refusing.loggedOut == [Self.home.serialNumber])

        var needed = Self.home
        needed.passwordNeeded = true
        let routers = FakeRouters(answering: [needed])
        await #expect(throws: RouterAccessError.wrongPassword) {
            try await routers.access(FakeHost(profiles: [needed])).run { try await $0.devices.info() }
        }
        await #expect(throws: RouterAccessError.wrongPassword, "no password in the Keychain") {
            try await routers.access(FakeHost(profiles: [Self.home], passwords: [:])).run {
                try await $0.devices.info()
            }
        }
        #expect(await routers.used.isEmpty, "nothing was sent")

        let blockedHost = FakeHost(profiles: [Self.home])
        await #expect(throws: RouterAccessError.loginBlocked(seconds: 15)) {
            try await FakeRouters(answering: [Self.home], failure: .loginBlocked(seconds: 15)).access(blockedHost)
                .run { try await $0.devices.info() }
        }
        #expect(blockedHost.refused.isEmpty)
    }

    @Test("A router that doesn't answer the job, or not in time")
    func notAnswering() async throws {
        let host = FakeHost(profiles: [Self.home])
        let lost = FakeRouters(answering: [Self.home], failure: .unreachable(underlying: URLError(.timedOut)))
        await #expect(throws: RouterAccessError.notAnswering) {
            try await lost.access(host).run { try await $0.devices.info() }
        }
        let slow = FakeRouters(answering: [Self.home], delay: .seconds(10))
        await #expect(throws: RouterAccessError.notAnswering) {
            try await slow.access(host).run(within: .milliseconds(300)) { try await $0.devices.info() }
        }
        #expect(await slow.loggedOut == [Self.home.serialNumber], "the session ends all the same")
    }

    @Test("The router's refusals, in the app's words")
    func refusals() async throws {
        let host = FakeHost(profiles: [Self.home])
        let cases: [(RouterError, RouterAccessError)] = [
            (.notAvailable("Object or parameter not found"), .notAvailable),
            (.notPermitted("Permission denied"), .notAvailable),
            (.rejected(httpStatus: 500, reasons: []), .rejected("HTTP 500")),
            (.invalidInput("A name has 3 to 16 characters."), .invalidInput("A name has 3 to 16 characters.")),
            (.unexpectedAnswer("no status"), .unexpectedAnswer),
        ]
        for (failure, expected) in cases {
            await #expect(throws: expected) {
                try await FakeRouters(answering: [Self.home], failure: failure).access(host).run {
                    try await $0.devices.info()
                }
            }
        }
    }

    @Test("What a job read or changed goes into the snapshot cache, only when it worked")
    func cache() async throws {
        let host = FakeHost(profiles: [Self.home])
        let routers = FakeRouters(answering: [Self.home])
        _ = try await routers.access(host).run {
            try await $0.devices.info()
        } cache: { _, snapshot in
            snapshot.guestTimerSeconds = Cached(value: 3600, updated: .now)
        }
        #expect(host.snapshots[Self.home.serialNumber]?.guestTimerSeconds?.value == 3600)

        let failing = FakeRouters(answering: [Self.home], failure: .notAvailable("not found"))
        _ = try? await failing.access(host).run {
            try await $0.devices.info()
        } cache: { _, snapshot in
            snapshot.guestTimerSeconds = Cached(value: 0, updated: .now)
        }
        #expect(host.snapshots[Self.home.serialNumber]?.guestTimerSeconds?.value == 3600)
    }

    @Test("In demo mode, the demo's router does the job")
    func demo() async throws {
        let demo = try DemoRouter.household()
        let host = FakeHost(profiles: [], demo: demo)
        let routers = FakeRouters(answering: [])
        let info = try await routers.access(host).run {
            DeviceInfo(json: try await $0.devices.info().body)
        } cache: {
            _, _ in
        }
        #expect(info.isInternetBox)
        #expect(host.demoUpdates == 1)
        #expect(await routers.addresses.isEmpty, "nothing was asked")
    }

    @Test("The messages")
    func messages() {
        let messages: [(RouterAccessError, String)] = [
            (.noRouter, "Set up your router in the app first."),
            (.unreachable, "Can't reach your router. Connect to your home Wi-Fi, or turn on your VPN."),
            (.wrongPassword, "The router didn't accept the password. Open the app to enter it again."),
            (.loginBlocked(seconds: 15), "Too many wrong passwords. Try again in 15 seconds."),
            (.notAnswering, "The router isn't answering. Try again in a moment."),
            (.certificate, "This router's certificate can't be checked. Open the app to see why."),
            (.notAvailable, "Your router doesn't have this."),
            (.rejected("Invalid value."), "The router didn't accept this: Invalid value."),
            (.invalidInput("A name has 3 to 16 characters."), "A name has 3 to 16 characters."),
            (.unexpectedAnswer, "Netzli doesn't understand the router's answer."),
            (.deviceGone("Anna's iPad"), "Anna's iPad isn't on your router's list any more."),
        ]
        for (error, message) in messages {
            #expect(String(localized: error.localizedStringResource) == message)
        }
    }

    @Test("The app's model: a refused password, the snapshot and the demo")
    func appModel() async throws {
        let test = TestStorage()
        defer { test.remove() }
        test.storage.saveProfiles(
            ProfilesFile(activeSerial: Self.home.serialNumber, profiles: [Self.home, Self.office]))
        try test.storage.setPassword("not-a-real-password", serialNumber: Self.home.serialNumber)
        let app = AppModel(storage: test.storage)
        defer { app.router?.stop() }
        #expect(await app.demo() == nil)

        app.passwordRefused(serialNumber: Self.office.serialNumber)
        app.passwordRefused(serialNumber: Self.home.serialNumber)
        #expect(app.router?.state == .wrongPassword)
        let saved = test.storage.loadProfiles().profiles
        #expect(saved.map(\.passwordNeeded) == [true, true], "the active router's and the other's")

        app.updateSnapshot(of: Self.office.serialNumber) { $0.guestTimerSeconds = Cached(value: 60, updated: .now) }
        app.updateSnapshot(of: "SN0000000009") { $0.guestTimerSeconds = Cached(value: 60, updated: .now) }
        #expect(test.storage.loadSnapshot(serialNumber: Self.office.serialNumber)?.guestTimerSeconds?.value == 60)
        #expect(test.storage.loadSnapshot(serialNumber: "SN0000000009") == nil, "not a saved router")

        await app.enterDemo()
        #expect(await app.demo()?.profile.serialNumber == AppModel.demoProfile().serialNumber)
        app.leaveDemo()
    }

    static func profile(_ serial: String, _ address: String) -> RouterProfile {
        RouterProfile(serialNumber: serial, name: serial, address: try! RouterAddress(address))
    }
}

/// The app, as `RouterAccess` sees it.
@MainActor
private final class FakeHost: RouterAccessHost {
    var profiles: [RouterProfile]
    var activeSerial: String?
    var passwords: [String: String]
    let demoRouter: (any RouterConnection)?
    private(set) var refused: [String] = []
    private(set) var snapshots: [String: Snapshot] = [:]
    private(set) var demoUpdates = 0

    init(
        profiles: [RouterProfile], active: String? = nil, passwords: [String: String]? = nil,
        demo: (any RouterConnection)? = nil
    ) {
        self.profiles = profiles
        activeSerial = active
        self.passwords = passwords ?? Dictionary(uniqueKeysWithValues: profiles.map { ($0.serialNumber, "secret") })
        demoRouter = demo
    }

    func password(serialNumber: String) -> String? { passwords[serialNumber] }
    func passwordRefused(serialNumber: String) { refused.append(serialNumber) }
    func demo() async -> (profile: RouterProfile, connection: any RouterConnection)? {
        demoRouter.map { (AppModel.demoProfile(), $0) }
    }

    func updateSnapshot(of serialNumber: String?, _ update: (inout Snapshot) -> Void) {
        guard let serialNumber else {
            demoUpdates += 1
            return
        }
        var snapshot = snapshots[serialNumber] ?? Snapshot(serialNumber: serialNumber)
        update(&snapshot)
        snapshots[serialNumber] = snapshot
    }
}

/// Routers that answer who they are at their addresses, and take calls: each call answers, fails with `failure`, or
/// waits `delay` first. Notes which router took a call, at which address, and which session ended.
private actor FakeRouters {
    private let answering: [RouterProfile]
    private let others: [RouterProfile]
    private let reachable: Set<String>?
    private let certificate: Bool
    private let failure: RouterError?
    private let delay: Duration?
    private(set) var used: [String] = []
    private(set) var addresses: [String] = []
    private(set) var loggedOut: [String] = []

    init(
        answering: [RouterProfile], others: [RouterProfile] = [], at reachable: Set<String>? = nil,
        certificate: Bool = false, failure: RouterError? = nil, delay: Duration? = nil
    ) {
        self.answering = answering
        self.others = others
        self.reachable = reachable
        self.certificate = certificate
        self.failure = failure
        self.delay = delay
    }

    @MainActor
    func access(_ host: FakeHost) -> RouterAccess {
        var access = RouterAccess(host: host)
        access.link = { profile, _ in self.link(profile, at: profile.address) }
        return access
    }

    nonisolated func link(_ profile: RouterProfile, at address: RouterAddress) -> RouterLink {
        RouterLink(
            connection: Connection(routers: self, serial: profile.serialNumber, address: address), isDemo: false,
            address: address, probe: { await self.probe(profile, at: $0) },
            moved: { self.link(profile, at: $0) },
            logout: { await self.logout(profile.serialNumber) }, certificateFailure: { nil })
    }

    private func probe(_ profile: RouterProfile, at address: RouterAddress) -> Discovery.ProbeResult {
        if certificate,
            let details = try? JSONDecoder().decode(
                CertificateDetails.self, from: Data(#"{"host": "192.168.1.1", "reason": "Not trusted"}"#.utf8))
        {
            return .untrustedCertificate(details)
        }
        guard reachable?.contains(address.host) ?? (address == profile.address) else { return .nothing }
        if let other = others.first(where: { $0.address == address }) {
            return .internetBox(DeviceInfo(json: ["SerialNumber": .string(other.serialNumber)]))
        }
        guard answering.contains(where: { $0.serialNumber == profile.serialNumber }) else { return .nothing }
        return .internetBox(DeviceInfo(json: ["SerialNumber": .string(profile.serialNumber), "ModelName": "IB4-00"]))
    }

    fileprivate func call(serial: String, address: RouterAddress) async throws -> RouterAnswer {
        used.append(serial)
        addresses.append(address.host)
        if let delay { try await Task.sleep(for: delay) }
        if let failure { throw failure }
        return try RouterAnswer(data: Data(RouterAccessTests.answer.utf8))
    }

    private func logout(_ serial: String) {
        loggedOut.append(serial)
    }

    private struct Connection: RouterConnection {
        let routers: FakeRouters
        let serial: String
        let address: RouterAddress

        func call(_ call: RouterCall) async throws -> RouterAnswer {
            try await routers.call(serial: serial, address: address)
        }

        func download(path: String) async throws -> Data { throw RouterError.notAvailable(path) }
        func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
            throw RouterError.notAvailable(path)
        }
    }
}
