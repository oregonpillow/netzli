import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// 07 › P7.2: what the alerts' notifications say, and where tapping them leads (06 › Alerts).
@MainActor
@Suite("Alerts' notifications")
struct AlertNotificationTests {
    static let home = profile("SN0000000001", "Home")
    static let office = profile("SN0000000002", "Office")
    static let now = TestDates.tuesday(at: 15)

    @Test("A new device: its name and network; more than 3 at once are one notification")
    func newDevices() {
        let galaxy = AlertNotifications.message(
            for: .newDevice(mac: "AA:BB:CC:00:00:02", name: "Galaxy-S24", link: "Wi-Fi 5 GHz"), router: Self.home,
            naming: true, now: Self.now)
        #expect(galaxy.kind == .newDevice && galaxy.title == "New device" && galaxy.subtitle == nil)
        #expect(galaxy.body == "New on Home: Galaxy-S24, on Wi-Fi 5 GHz.")
        #expect(galaxy.info == ["router": "SN0000000001", "mac": "AA:BB:CC:00:00:02", "name": "Galaxy-S24"])
        let printer = AlertNotifications.message(
            for: .newDevice(mac: "AA:BB:CC:00:00:03", name: "Printer", link: nil), router: Self.home, naming: false)
        #expect(printer.body == "New on Home: Printer.")

        let devices = (1...4).map { AlertEvent.newDevice(mac: "AA:BB:CC:00:00:0\($0)", name: "Phone \($0)", link: nil) }
        let many = AlertNotifications.messages(
            for: devices + [.publicAddressChanged(vpnOn: false)], router: Self.home, naming: false)
        #expect(many.map(\.kind) == [.newDevices, .publicAddress])
        #expect(many.first?.body == "4 new devices on Home.")
        let three = AlertNotifications.messages(for: Array(devices.prefix(3)), router: Self.home, naming: false)
        #expect(three.map(\.kind) == [.newDevice, .newDevice, .newDevice])
        #expect(Set(three.map(\.id)).count == 3)
    }

    @Test("A restart, with when and why, in 06's words")
    func restarts() {
        let at = TestDates.tuesday(at: 3, minute: 12)
        let time = Words.dayAndTime(at, now: Self.now, calendar: TestDates.calendar)
        func body(_ cause: BootRecord.Cause, firmware: String? = nil, at: Date? = at) -> String {
            AlertNotifications.message(
                for: .restarted(at: at, cause: cause, firmware: firmware), router: Self.home, naming: false,
                now: Self.now, calendar: TestDates.calendar
            ).body
        }
        #expect(
            body(.firmwareUpdate, firmware: "15.21.40")
                == "Your router restarted at \(time) for a firmware update, to 15.21.40.")
        #expect(body(.firmwareUpdate) == "Your router restarted at \(time) for a firmware update.")
        #expect(body(.powerCut) == "Your router restarted at \(time), after a power cut.")
        #expect(body(.watchdog) == "Your router restarted itself at \(time), after a problem.")
        #expect(body(.restart(by: "WebUI")) == "Your router was restarted at \(time).")
        #expect(body(.unknown) == "Your router restarted at \(time).")
        #expect(body(.powerCut, at: nil) == "Your router restarted.")
    }

    @Test("An IP address conflict, a new public address with the VPN's warning, and the router's name with several")
    func others() {
        let conflict = AlertNotifications.message(
            for: .ipConflict(address: "192.168.1.10", devices: ["Anna's iPad", "AA:BB:CC:00:00:09"]), router: Self.home,
            naming: true)
        #expect(conflict.title == "IP address conflict" && conflict.subtitle == "Home")
        #expect(conflict.body == "Anna's iPad and AA:BB:CC:00:00:09 use 192.168.1.10.")
        #expect(conflict.info["address"] == "192.168.1.10")
        let unknown = AlertNotifications.message(
            for: .ipConflict(address: "192.168.1.11", devices: []), router: Self.home, naming: false)
        #expect(unknown.body == "192.168.1.11" && unknown.subtitle == nil)

        let changed = AlertNotifications.message(
            for: .publicAddressChanged(vpnOn: false), router: Self.home, naming: false)
        #expect(changed.title == "Public IP address changed" && changed.body == "Your public IP address changed.")
        let vpn = AlertNotifications.message(for: .publicAddressChanged(vpnOn: true), router: Self.home, naming: false)
        #expect(
            vpn.body
                == "Your public IP address changed. VPN devices set up with the old one can't connect until they get a new configuration. DynDNS avoids this."
        )
    }

    @Test("Block internet from a new device's notification: as the action does, and a notification says how it went")
    func block() async throws {
        let demo = try ActionTests.household()
        let host = FakeActionHost(demo: demo)
        let serial = AppModel.demoProfile().serialNumber
        let mac = ActionTests.annasIPhone
        let blocked = await AlertNotifications.block(mac: mac, name: "Anna's iPhone", on: serial, host: host)
        #expect(blocked.kind == .blocked && blocked.title == "Anna's iPhone")
        #expect(blocked.body == "Anna's iPhone can't use the internet now.")
        #expect(blocked.info == ["router": serial, "mac": mac])
        #expect(await ActionTests.endpoints(demo).contains("Scheduler:addSchedule"))

        let gone = await AlertNotifications.block(mac: ActionTests.gone, name: "Galaxy-S24", on: serial, host: host)
        #expect(gone.body == "Galaxy-S24 isn't on your router's list any more.")
        // A notification from the user's own router, sent before the demo started.
        let own = await AlertNotifications.block(mac: mac, name: "Anna's iPhone", on: "SN0000000009", host: host)
        #expect(own.kind == .blocked && own.body == "Leave the demo first: the alert is about your own router.")
        let removed = await AlertNotifications.block(
            mac: mac, name: "Anna's iPhone", on: "SN0000000009", host: FakeActionHost(profiles: [Self.home]))
        #expect(removed.body == "Set up your router in the app first.")
    }

    @Test("Tapping an alert opens its screen, as Home's alert does, on its router; nothing for a removed router")
    func opening() async {
        let test = TestStorage()
        defer { test.remove() }
        test.storage.saveProfiles(
            ProfilesFile(activeSerial: Self.home.serialNumber, profiles: [Self.home, Self.office]))
        let app = AppModel(storage: test.storage)
        app.notifications.app = app
        let office = ["router": Self.office.serialNumber]
        await app.notifications.respond(to: nil, kind: .restarted, info: office)
        #expect(app.activeSerial == Self.office.serialNumber)
        #expect(app.navigator.tab == .more && app.navigator.morePath == [.router])
        await app.notifications.respond(to: .show, kind: .publicAddress, info: office)
        #expect(app.navigator.morePath == [.internet])
        await app.notifications.respond(
            to: nil, kind: .ipConflict, info: office.merging(["address": "192.168.1.10"]) { a, _ in a })
        #expect(app.navigator.tab == .devices && app.navigator.devicesSearch == "192.168.1.10")

        let mac = "AA:BB:CC:00:00:02"
        await app.notifications.respond(
            to: .show, kind: .newDevice, info: ["router": Self.home.serialNumber, "mac": mac, "name": "Galaxy-S24"])
        #expect(app.activeSerial == Self.home.serialNumber)
        #expect(app.navigator.tab == .devices && app.navigator.devicesPath == [.device(mac)])

        await app.notifications.respond(to: nil, kind: .restarted, info: ["router": "SN0000000009"])
        #expect(app.activeSerial == Self.home.serialNumber && app.navigator.tab == .devices)
        app.router?.stop()
    }

    static func profile(_ serial: String, _ name: String) -> RouterProfile {
        RouterProfile(serialNumber: serial, name: name, address: try! RouterAddress("127.0.0.1:1"))
    }
}
