import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// 07 › P7.1: the comparison behind the alerts, and what background refresh reads (06 › Alerts, *Testing*).
@MainActor
@Suite("Alerts' comparison")
struct AlertCheckTests {
    static let all = Set(AlertKind.allCases)
    static let now = TestDates.tuesday(at: 15)
    /// When the starts in `start` happened.
    static let bootDate = Date(timeIntervalSince1970: 1_804_216_320)

    @Test("New devices: not a router's first list; each once, with its name and network; noted while the alert is off")
    func newDevices() {
        var profile = Self.profile()
        let annasIPad = DeviceSummary.sample("AA:BB:CC:00:00:01", name: "Anna's iPad")
        let galaxy = DeviceSummary.sample("AA:BB:CC:00:00:02", name: "Galaxy-S24")
        var reading = AlertReading(date: Self.now)
        reading.devices = [annasIPad]
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all).isEmpty)
        reading.devices = [annasIPad, galaxy, galaxy]
        #expect(
            AlertCheck.compare(reading, with: &profile, kinds: Self.all) == [
                .newDevice(mac: "AA:BB:CC:00:00:02", name: "Galaxy-S24", link: Words.link(of: galaxy))
            ])
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all).isEmpty)
        reading.devices?.append(.sample("AA:BB:CC:00:00:03", name: "Printer"))
        #expect(AlertCheck.compare(reading, with: &profile, kinds: [.restarted]).isEmpty)
        #expect(profile.seenDevices["AA:BB:CC:00:00:03"] == Self.now)
    }

    @Test("A restart, with why: a power cut, the router itself, the web interface, a firmware update; not Netzli's")
    func restarts() {
        var profile = Self.profile()
        var first = AlertReading(date: Self.now)
        first.bootCounter = 7
        first.firmware = "15.21.34"
        #expect(AlertCheck.compare(first, with: &profile, kinds: Self.all).isEmpty)
        #expect(profile.bootCounter == 7 && profile.firmware == "15.21.34")
        let known = profile

        func restart(
            _ reason: String, after shutdown: String? = nil, firmware: String = "15.21.34",
            kinds: Set<AlertKind> = Self.all
        ) -> [AlertEvent] {
            var profile = known
            var reading = AlertReading(date: Self.now)
            reading.bootCounter = 8
            reading.firmware = firmware
            reading.bootHistory = [Self.start(7, "POR", shutdown: shutdown), Self.start(8, reason)]
            let events = AlertCheck.compare(reading, with: &profile, kinds: kinds)
            #expect(profile.bootCounter == 8 && profile.firmware == firmware)
            return events
        }
        let at = Self.bootDate
        #expect(restart("POR") == [.restarted(at: at, cause: .powerCut, firmware: nil)])
        #expect(restart("Watchdog") == [.restarted(at: at, cause: .watchdog, firmware: nil)])
        #expect(restart("NMC", after: "WebUI") == [.restarted(at: at, cause: .restart(by: "WebUI"), firmware: nil)])
        #expect(
            restart("Watchdog", after: "Upgrade", firmware: "15.21.40") == [
                .restarted(at: at, cause: .firmwareUpdate, firmware: "15.21.40")
            ])
        // Another version is an update, also when the history doesn't say so.
        #expect(
            restart("NMC", firmware: "15.21.40") == [.restarted(at: at, cause: .firmwareUpdate, firmware: "15.21.40")])
        #expect(restart("NMC", after: "Netzli").isEmpty)
        #expect(restart("POR", kinds: [.newDevice, .ipConflict, .publicAddress]).isEmpty)
    }

    @Test("IP address conflicts: each new one, with the devices' names; again after it ended")
    func conflicts() {
        var profile = Self.profile()
        var reading = AlertReading(date: Self.now)
        reading.devices = [.sample("AA:BB:CC:00:00:01", name: "Anna's iPad")]
        reading.conflicts = [IPConflict(address: "192.168.1.10", devices: ["aa:bb:cc:00:00:01", "AA:BB:CC:00:00:09"])]
        let conflict = AlertEvent.ipConflict(address: "192.168.1.10", devices: ["Anna's iPad", "AA:BB:CC:00:00:09"])
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all) == [conflict])
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all).isEmpty)
        var ended = reading
        ended.conflicts = []
        #expect(AlertCheck.compare(ended, with: &profile, kinds: Self.all).isEmpty)
        #expect(profile.conflicts == [])
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all) == [conflict])
        ended.conflicts = [IPConflict(address: "192.168.1.11", devices: [])]
        #expect(AlertCheck.compare(ended, with: &profile, kinds: [.newDevice]).isEmpty)
        #expect(profile.conflicts == ["192.168.1.11"])
    }

    @Test("A new public IPv4 address, with the VPN's state; no address, e.g. while the line is down, isn't a change")
    func publicAddress() {
        var profile = Self.profile()
        var reading = AlertReading(date: Self.now)
        reading.wan = Self.wan("198.51.100.7")
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all).isEmpty)
        #expect(profile.publicIPv4 == "198.51.100.7")
        reading.wan = Self.wan("198.51.100.7", up: false)
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all).isEmpty)
        reading.wan = Self.wan("0.0.0.0")
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all).isEmpty)
        #expect(profile.publicIPv4 == "198.51.100.7")
        reading.wan = Self.wan("198.51.100.8")
        reading.vpnOn = true
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all) == [.publicAddressChanged(vpnOn: true)])
        reading.wan = Self.wan("198.51.100.9")
        reading.vpnOn = nil
        #expect(AlertCheck.compare(reading, with: &profile, kinds: Self.all) == [.publicAddressChanged(vpnOn: false)])
        reading.wan = Self.wan("198.51.100.10")
        #expect(AlertCheck.compare(reading, with: &profile, kinds: [.restarted]).isEmpty)
        #expect(profile.publicIPv4 == "198.51.100.10")
    }

    @Test("Reads only what the alerts that are on need, and the boot history or the VPN only after a change")
    func reads() async throws {
        let demo = try DemoRouter.household(now: Self.now, calendar: TestDates.calendar)
        let box = InternetBox(connection: demo)
        var known = Self.profile()
        func read(_ kinds: Set<AlertKind>) async throws -> (AlertReading, Set<String>) {
            let before = await demo.requests.count
            let reading = try await AlertReading.read(box, known: known, kinds: kinds, now: Self.now)
            let requests = await demo.requests
            let endpoints = requests.dropFirst(before).compactMap { request -> String? in
                guard case .call(let call) = request else { return nil }
                return call.endpoint
            }
            return (reading, Set(endpoints))
        }
        #expect(try await read([]).1.isEmpty)
        #expect(try await read([.newDevice]).1 == ["Devices:get"])
        let (first, endpoints) = try await read(Self.all)
        #expect(
            endpoints == ["Devices:get", "DeviceInfo:get", "NMC/Reboot:get", "NMC:getIPConflicts", "NMC:getWANStatus"])
        let counter = try #require(first.bootCounter)
        let address = try #require(first.wan?.publicIPv4)
        #expect(first.firmware != nil && first.bootHistory == nil && first.vpnOn == nil)

        known.bootCounter = counter
        known.publicIPv4 = address
        #expect(try await read([.restarted, .publicAddress]).1.count == 3)
        known.bootCounter = counter - 1
        known.publicIPv4 = "192.0.2.1"
        let (changed, more) = try await read([.restarted, .publicAddress])
        #expect(
            more == [
                "DeviceInfo:get", "NMC/Reboot:get", "NMC/Reboot/Reboot:get", "NMC:getWANStatus",
                "WireGuard/Server:_get",
            ])
        #expect(changed.bootHistory?.isEmpty == false && changed.vpnOn != nil)
    }

    @Test("What the app noted after a refresh isn't announced by the next background refresh")
    func notedByTheApp() {
        var profile = Self.profile()
        profile.bootCounter = 7
        profile.publicIPv4 = "198.51.100.6"
        profile.conflicts = []
        var seen = AlertReading(date: Self.now)
        seen.bootCounter = 8
        seen.bootHistory = [Self.start(7, "POR"), Self.start(8, "Watchdog")]
        seen.wan = Self.wan("198.51.100.7")
        seen.conflicts = [IPConflict(address: "192.168.1.10", devices: [])]
        #expect(AlertCheck.compare(seen, with: &profile, kinds: []).isEmpty)
        #expect(
            profile.bootCounter == 8 && profile.publicIPv4 == "198.51.100.7" && profile.conflicts == ["192.168.1.10"])
        #expect(AlertCheck.compare(seen, with: &profile, kinds: Self.all).isEmpty)
    }

    @Test("The app notes what it read after a refresh; background refresh does nothing in demo mode")
    func appNotes() async throws {
        let test = TestStorage()
        defer { test.remove() }
        test.storage.alerts = Self.all
        let app = AppModel(storage: test.storage, launch: LaunchOptions(arguments: ["Netzli", "-demo"]))
        try await LiveStoreTests.wait("demo", within: 30, until: { app.router != nil })
        let router = try #require(app.router)
        defer { router.stop() }
        await router.refresh()
        #expect(router.profile.bootCounter != nil && router.profile.publicIPv4 != nil)
        #expect(!app.wantsBackgroundRefresh)
        #expect(await app.refreshInBackground().isEmpty)
    }

    @Test("The background checks of the last 7 days are kept, with the settings")
    func checksKept() {
        let now = TestDates.tuesday(at: 15)
        let old = BackgroundRefresh.Check(date: now.addingTimeInterval(-7 * 24 * 3600 - 60), reached: true)
        let recent = BackgroundRefresh.Check(date: now.addingTimeInterval(-3600), reached: false)
        let new = BackgroundRefresh.Check(date: now, reached: true)
        #expect(BackgroundRefresh.noting(new, in: [old, recent]) == [recent, new])

        let test = TestStorage()
        defer { test.remove() }
        #expect(test.storage.backgroundChecks.isEmpty)
        test.storage.backgroundChecks = [recent, new]
        #expect(test.storage.backgroundChecks == [recent, new])
        test.storage.reset()
        #expect(test.storage.backgroundChecks.isEmpty)
    }

    static func profile() -> RouterProfile {
        RouterProfile(serialNumber: "SN0000000001", name: "Home", address: try! RouterAddress("127.0.0.1:1"))
    }

    /// A start of the router, at `bootDate`, and why it shut down after.
    static func start(_ number: Int, _ reason: String, shutdown: String? = nil) -> BootRecord {
        let date = bootDate.formatted(.iso8601)
        return BootRecord(
            number: number,
            json: .object([
                "BootDate": .string(date), "BootReason": .string(reason), "ShutdownReason": .string(shutdown ?? ""),
            ]))
    }

    /// The internet connection, with `address` while it's up.
    static func wan(_ address: String, up: Bool = true) -> WANStatus {
        WANStatus(
            json: .object([
                "LinkState": .string(up ? "up" : "down"), "ConnectionState": "Bound", "Protocol": "dhcp",
                "IPAddress": .string(address),
            ]))
    }
}
