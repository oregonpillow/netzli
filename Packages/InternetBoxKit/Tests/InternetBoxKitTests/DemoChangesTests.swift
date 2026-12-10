import Foundation
import Synchronization
import Testing

@testable import DemoRouter
@testable import InternetBoxKit

/// The demo's changes (07 › P3.6): what a change does shows when it's read again, as on the router. The expectations
/// follow pyinternetbox's tests on the router where they have one.
@Suite("Demo changes")
struct DemoChangesTests {
    /// The demo's time, which a test sets.
    final class DemoTime: Sendable {
        private let date: Mutex<Date>

        init(_ date: Date) {
            self.date = Mutex(date)
        }

        var now: Date { date.withLock { $0 } }

        func set(_ new: Date) {
            date.withLock { $0 = new }
        }

        func advance(_ seconds: TimeInterval) {
            date.withLock { $0 = $0.addingTimeInterval(seconds) }
        }
    }

    static func tuesday(at hour: Int, minute: Int = 0) -> Date {
        DemoHouseholdTests.tuesday(at: hour, minute: minute)
    }

    /// The days after: the clocks don't change in between.
    static func wednesday(at hour: Int, minute: Int = 0) -> Date {
        tuesday(at: hour, minute: minute).addingTimeInterval(86_400)
    }

    static func thursday(at hour: Int, minute: Int = 0) -> Date {
        tuesday(at: hour, minute: minute).addingTimeInterval(2 * 86_400)
    }

    /// The household's router on a Tuesday at `hour`, with a clock the test sets.
    static func household(at hour: Int) throws -> (InternetBox, DemoRouter, DemoTime) {
        let time = DemoTime(tuesday(at: hour))
        let router = try DemoRouter.household(
            now: time.now, calendar: DemoHouseholdTests.calendar, clock: { time.now })
        return (InternetBox(connection: router), router, time)
    }

    static func schedule(_ box: InternetBox, mac: String) async throws -> Schedule {
        try #require(Schedule.single(in: try await box.scheduler.deviceSchedule(mac: mac).body))
    }

    @Test("The demo makes every change of the app's functions")
    func everyChange() async throws {
        let household = DemoHousehold.apply(
            to: try DemoRouter.bundledFixture(), now: Self.tuesday(at: 12), calendar: DemoHouseholdTests.calendar)
        var changes = 0
        for golden in GoldenRequests.registered
        where FunctionCatalog.function(named: golden.function)?.action != .read {
            let router = DemoRouter(fixture: household)
            for request in golden.calls.map(DemoRouterTests.request(golden:)) {
                guard case .call(let call) = request, !DemoRouter.isRead(call) else { continue }
                changes += 1
                do {
                    _ = try await router.call(call)
                } catch RouterError.notAvailable(let text) where text.hasPrefix("The demo can't change") {
                    Issue.record("\(golden.name): \(text)")
                } catch {
                    // The golden cases' devices and names aren't the household's: the router refuses them.
                }
            }
        }
        #expect(changes > 40)
    }

    // MARK: - Internet access

    @Test("Blocking a device without a schedule blocks it all week, and unblocking turns that off, as on the router")
    func blockAndUnblock() async throws {
        let (box, _, _) = try Self.household(at: 12)
        let mac = "02:00:00:00:00:99"
        let id = "020000000099"
        let blocked = try await box.devices.block(mac: mac).data?["scheduleInfo"]
        #expect(blocked?["enable"] == true)
        #expect(blocked?["value"] == "Disable")
        #expect(blocked?["schedule"] == [["state": "Disable", "begin": 0, "end": 604_800]])
        #expect(TimeLimit(json: try await box.mst.config(id: id).body).isEnabled)

        let unblocked = try await box.devices.unblock(mac: mac).data?["scheduleInfo"]
        #expect(unblocked?["enable"] == false)
        #expect(unblocked?["value"] == "Enable")
        #expect(!TimeLimit(json: try await box.mst.config(id: id).body).isEnabled)

        try await box.scheduler.removeDeviceSchedule(mac: mac)
        try await box.mst.delete(mac: mac)
        #expect(try await box.scheduler.deviceSchedule(mac: mac).status == false)
        #expect(!TimeLimit.ids(in: try await box.mst.get().body).contains(id))

        // Unblocking a device without parental controls creates nothing.
        #expect(try await box.devices.unblock(mac: "02:00:00:00:00:98").status == false)
        #expect(!TimeLimit.ids(in: try await box.mst.get().body).contains("020000000098"))
    }

    @Test("Blocking a device with a schedule turns the schedule on, and ends an override that allows access")
    func blockWithSchedule() async throws {
        let (box, _, time) = try Self.household(at: 12)
        // The Kids' TV is allowed whatever its all-week schedule says, until it's blocked.
        let tv = try #require(Schedule.single(in: try await box.devices.block(mac: "02:00:00:00:00:04").body))
        #expect(tv.override == .none && tv.isBlockingNow)

        // Lena's iPad is blocked from 21:00 to 07:00: blocked again, it's blocked at night only.
        let lena = "02:00:00:00:00:06"
        try await box.devices.unblock(mac: lena)
        #expect(try await Self.schedule(box, mac: lena).isEnabled == false)
        let blocked = try #require(Schedule.single(in: try await box.devices.block(mac: lena).body))
        #expect(blocked.isEnabled && !blocked.isBlockingNow)
        #expect(
            blocked.summary
                == .parts([.init(days: Weekday.allCases, start: 21 * 60, end: 7 * 60, endsNextDay: true, endDay: nil)]))
        time.set(Self.tuesday(at: 21, minute: 30))
        #expect(try await Self.schedule(box, mac: lena).isBlockingNow)
    }

    @Test("An override until the next change lasts until the schedule next switches the other way")
    func overrideUntilNextChange() async throws {
        let (box, _, time) = try Self.household(at: 12)
        let lena = "02:00:00:00:00:06"  // blocked from 21:00 to 07:00

        // Blocked from noon until the schedule next allows: Wednesday 07:00, after the night.
        try await box.scheduler.overrideDeviceSchedule(mac: lena, access: .block, untilNextChange: true)
        for date in [Self.tuesday(at: 12), Self.tuesday(at: 23), Self.wednesday(at: 6, minute: 59)] {
            time.set(date)
            let schedule = try await Self.schedule(box, mac: lena)
            #expect(schedule.override == .blockUntilNextChange && schedule.isBlockingNow, "\(date)")
        }
        time.set(Self.wednesday(at: 7).addingTimeInterval(1))
        var schedule = try await Self.schedule(box, mac: lena)
        #expect(schedule.override == .none && !schedule.isBlockingNow)

        // Allowed at night until the schedule next blocks: Thursday 21:00, after a day it allows anyway.
        time.set(Self.wednesday(at: 22))
        try await box.scheduler.overrideDeviceSchedule(mac: lena, access: .allow, untilNextChange: true)
        for date in [Self.wednesday(at: 22), Self.thursday(at: 6, minute: 59), Self.thursday(at: 20, minute: 59)] {
            time.set(date)
            let schedule = try await Self.schedule(box, mac: lena)
            #expect(schedule.override == .allowUntilNextChange && !schedule.isBlockingNow, "\(date)")
        }
        time.set(Self.thursday(at: 21).addingTimeInterval(1))
        schedule = try await Self.schedule(box, mac: lena)
        #expect(schedule.override == .none && schedule.isBlockingNow)

        // A new schedule ends an override.
        try await box.scheduler.overrideDeviceSchedule(mac: lena, access: .allow, untilNextChange: true)
        let evenings = (0..<7).map { Schedule.Period(begin: $0 * 86_400 + 72_000, end: $0 * 86_400 + 79_200) }
        try await box.scheduler.setDeviceSchedule(mac: lena, blockedPeriods: evenings)
        schedule = try await Self.schedule(box, mac: lena)
        #expect(schedule.override == .none && schedule.isBlockingNow)
    }

    @Test("A lasting override stays until it's set back, also while the schedule is off")
    func lastingOverride() async throws {
        let (box, _, time) = try Self.household(at: 12)
        let noah = "02:00:00:00:00:0C"  // blocked from 22:00 to midnight
        try await box.scheduler.overrideDeviceSchedule(mac: noah, access: .block)
        time.set(Self.wednesday(at: 12))
        var schedule = try await Self.schedule(box, mac: noah)
        #expect(schedule.override == .block && schedule.isBlockingNow)
        try await box.scheduler.enableDeviceSchedule(mac: noah, enable: false)
        schedule = try await Self.schedule(box, mac: noah)
        #expect(schedule.override == .block && !schedule.isBlockingNow)
        try await box.scheduler.enableDeviceSchedule(mac: noah, enable: true)
        #expect(try await Self.schedule(box, mac: noah).isBlockingNow)

        try await box.scheduler.overrideDeviceSchedule(mac: noah, access: .schedule)
        schedule = try await Self.schedule(box, mac: noah)
        #expect(schedule.override == .none && !schedule.isBlockingNow)
        time.set(Self.wednesday(at: 22, minute: 30))
        #expect(try await Self.schedule(box, mac: noah).isBlockingNow)

        // An override needs a schedule that's on.
        try await box.scheduler.enableDeviceSchedule(mac: noah, enable: false)
        let off = await routerError { try await box.scheduler.overrideDeviceSchedule(mac: noah, access: .allow) }
        #expect(off?.kind == "invalidInput")
        let none = await routerError {
            try await box.scheduler.overrideDeviceSchedule(mac: "02:00:00:00:00:0E", access: .allow)
        }
        #expect(none?.kind == "invalidInput")
    }

    @Test("The Wi-Fi schedule turns Wi-Fi off at night while it's on")
    func wifiSchedule() async throws {
        let (box, _, time) = try Self.household(at: 12)
        #expect(try await box.scheduler.wifiSchedule().status == false)
        func current() async throws -> Schedule {
            try #require(Schedule.single(in: try await box.scheduler.wifiSchedule().body))
        }
        let nights = (0..<7).map { Schedule.Period(begin: $0 * 86_400 + 3_600, end: $0 * 86_400 + 21_600) }
        try await box.scheduler.setWiFiSchedule(offPeriods: nights)
        var schedule = try await current()
        #expect(schedule.isEnabled && !schedule.isBlockingNow)
        time.set(Self.wednesday(at: 2))
        #expect(try await current().isBlockingNow)
        try await box.scheduler.enableWiFiSchedule(enable: false)
        schedule = try await current()
        #expect(!schedule.isEnabled && !schedule.isBlockingNow && schedule.periods.count == 7)
        try await box.scheduler.removeWiFiSchedule()
        #expect(try await box.scheduler.wifiSchedule().status == false)
    }

    @Test("Time limits: a new one has no limit on the days not given; today's use follows the limit")
    func timeLimits() async throws {
        let (box, _, _) = try Self.household(at: 16)
        // Lena's hour is used up: half an hour more leaves her 30 minutes.
        #expect(TimeLimitUse(json: try await box.mst.stats(id: "020000000006").body).isUsedUp)
        try await box.mst.set(mac: "02:00:00:00:00:06", minutesPerDay: 90)
        let use = TimeLimitUse(json: try await box.mst.stats(id: "020000000006").body)
        #expect(use.consumedMinutes == 60 && use.leftMinutes == 30)

        let mac = "02:00:00:00:00:99"
        let id = "020000000099"
        try await box.mst.set(mac: mac, allowedTime: [.saturday: 240, .sunday: 240])
        var limit = TimeLimit(json: try await box.mst.config(id: id).body)
        #expect(limit.isEnabled && limit.status == "Active" && limit.mac == mac)
        #expect(limit.summary == .weekdaysAndWeekend(weekdays: 1440, weekend: 240))
        #expect(TimeLimit.ids(in: try await box.mst.get().body).last == id)
        let fresh = TimeLimitUse(json: try await box.mst.stats(id: id).body)
        #expect(fresh.consumedMinutes == 0 && fresh.leftMinutes == 1440)

        try await box.mst.set(mac: mac, minutesPerDay: 120)
        try await box.mst.set(mac: mac, allowedTime: [.sunday: 300])
        try await box.mst.set(mac: mac, enable: false)
        limit = TimeLimit(json: try await box.mst.config(id: id).body)
        #expect(!limit.isEnabled && limit.status == "Disabled")
        #expect(limit.summary == .perDay([120, 120, 120, 120, 120, 120, 300]))

        try await box.mst.delete(mac: mac)
        #expect(!TimeLimit.ids(in: try await box.mst.get().body).contains(id))
        #expect(await routerError { try await box.mst.config(id: id) }?.kind == "notAvailable")
        #expect(await routerError { try await box.mst.stats(id: id) }?.kind == "notAvailable")
    }

    // MARK: - Devices

    @Test("A new name or type shows in every list, as the web UI's")
    func renameAndType() async throws {
        let (box, router, _) = try Self.household(at: 12)
        let pi = "02:00:00:00:00:0E"
        try await box.devices.rename(key: pi, name: "Home server")
        try await box.devices.setType(key: pi, deviceType: "miscellaneous")
        let summary = try #require(try await box.devices.summary().first { $0.mac == pi })
        #expect(summary.name == "Home server" && summary.type == "miscellaneous")
        let full = try await box.devices.get().status?.arrayValue?.first { $0["Key"] == .string(pi) }
        #expect(full?["Name"] == "Home server")

        let device = try #require(try await router.call(.ws("Devices.Device.\(pi)", "get")).status)
        #expect(device["Name"] == "Home server" && device["DeviceType"] == "miscellaneous")
        let names = (device["Names"]?.arrayValue ?? []).filter { $0["Source"] == "webui" }
        #expect(names.compactMap { $0["Name"]?.stringValue } == ["Home server"])
        let types = (device["DeviceTypes"]?.arrayValue ?? []).filter { $0["Source"] == "webui" }
        #expect(types.compactMap { $0["Type"]?.stringValue } == ["miscellaneous"])

        let unknown = await routerError { try await box.devices.rename(key: "02:00:00:00:00:98", name: "Nobody") }
        #expect(unknown?.kind == "notAvailable")
        #expect(try await box.devices.wakeOnLAN(mac: pi).status == true)
    }

    @Test("Removing a device that isn't connected also removes its fixed IP addresses, schedule and time limit")
    func remove() async throws {
        let (box, router, _) = try Self.household(at: 12)
        let laptop = "02:00:00:00:00:05"  // Lena's laptop, offline for 3 days
        #expect(StaticLease.list(in: try await box.dhcp.staticLeases().body).contains { $0.mac == laptop })
        try await box.dhcp.addStaticLease(mac: laptop, ip: "10.128.0.40", pool: .guest)
        try await box.scheduler.setDeviceSchedule(mac: laptop, blockedPeriods: [.init(begin: 0, end: 3_600)])
        try await box.mst.set(mac: laptop, minutesPerDay: 120)

        let connected = await routerError { try await box.devices.remove(mac: DemoHousehold.thisDevice) }
        #expect(connected?.kind == "invalidInput")
        try await box.devices.remove(mac: laptop)
        #expect(!(try await box.devices.summary()).contains { $0.mac == laptop })
        let all = try await box.devices.get().status?.arrayValue ?? []
        #expect(!all.isEmpty && !all.contains { $0["Key"] == .string(laptop) })
        let gone = await routerError { try await router.call(.ws("Devices.Device.\(laptop)", "get")) }
        #expect(gone?.kind == "notAvailable")
        #expect(!StaticLease.list(in: try await box.dhcp.staticLeases().body).contains { $0.mac == laptop })
        #expect(StaticLease.list(in: try await box.dhcp.staticLeases(pool: .guest).body).isEmpty)
        #expect(try await box.scheduler.deviceSchedule(mac: laptop).status == false)
        #expect(!TimeLimit.ids(in: try await box.mst.get().body).contains("020000000005"))
    }

    @Test("A fixed IP address for a device the router doesn't know adds the device, offline, as on the router")
    func fixedAddressAddsDevice() async throws {
        let (box, router, _) = try Self.household(at: 12)
        let mac = "02:00:00:00:E2:E0"
        let indices = try await box.devices.get().status?.arrayValue?.compactMap { $0["Index"]?.intValue } ?? []
        let name = "Device-\(try #require(indices.max()) + 1)"
        try await box.dhcp.addStaticLease(mac: mac, ip: "192.168.0.240")
        let added = try #require(try await box.devices.summary().first { $0.mac == mac })
        #expect(added.name == name && !added.isConnected && added.ip == nil && added.connection == nil)
        #expect(added.firstSeenDate == Self.tuesday(at: 12) && added.lastConnectionDate == nil)
        let device = try #require(try await router.call(.ws("Devices.Device.\(mac)", "get")).status)
        let address = device["IPv4Address"]?.arrayValue?.first
        #expect(address?["Address"] == "192.168.0.240" && address?["Reserved"] == true)

        try await box.devices.rename(key: mac, name: "Printer")
        #expect(try await box.devices.summary().first { $0.mac == mac }?.name == "Printer")
        try await box.dhcp.deleteStaticLease(mac: mac)
        #expect(try await box.devices.summary().contains { $0.mac == mac }, "the device stays")
        try await box.dhcp.addStaticLease(mac: mac, ip: "10.128.0.240", pool: .guest)
        #expect(try await box.devices.get().status?.arrayValue?.filter { $0["Key"] == .string(mac) }.count == 1)

        try await box.devices.remove(mac: mac)
        #expect(!(try await box.devices.summary()).contains { $0.mac == mac })
        let gone = await routerError { try await router.call(.ws("Devices.Device.\(mac)", "get")) }
        #expect(gone?.kind == "notAvailable")
        #expect(StaticLease.list(in: try await box.dhcp.staticLeases(pool: .guest).body).isEmpty)
    }

    // MARK: - Wi-Fi

    @Test("Wi-Fi off takes every network down and turns the guest Wi-Fi off; it stays off when Wi-Fi comes back")
    func wifiOnOff() async throws {
        let (box, router, time) = try Self.household(at: 12)
        try await box.wifi.setEnabled(false)
        var summary = try await box.wifi.summary()
        #expect(summary.enabled == false)
        #expect(summary.networks.allSatisfy { !$0.isUp })
        #expect(!GuestNetwork(json: try await box.wifi.guest().body).isEnabled)

        #expect(await routerError { try await box.wifi.setGuestEnabled(true) }?.kind == "invalidInput")
        #expect(try await box.wifi.summary().networks.allSatisfy { !$0.isUp }, "the guest Wi-Fi needs Wi-Fi")
        // The router itself turns Wi-Fi on with the guest Wi-Fi (wifi.py: set_guest_enabled).
        _ = try await router.call(.sysbus("NMC/Guest:set", ["Enable": true]))
        #expect(try await box.wifi.summary().networks.allSatisfy(\.isUp))
        try await box.wifi.setGuestEnabled(false)
        try await box.wifi.setEnabled(false)

        try await box.wifi.setEnabled(true)
        summary = try await box.wifi.summary()
        #expect(summary.enabled == true)
        #expect(summary.networks.map(\.isUp) == [true, true, false])
        #expect(!GuestNetwork(json: try await box.wifi.guest().body).isEnabled)

        try await box.wifi.setGuestEnabled(true, hours: 2)
        #expect(try await box.wifi.summary().networks.allSatisfy(\.isUp))
        let guest = GuestNetwork(json: try await box.wifi.guest().body)
        #expect(guest.isEnabled && guest.status == "Enabled")
        #expect(guest.turnsOffAt == time.now.addingTimeInterval(7200))
        #expect(GuestNetwork.secondsLeft(in: try await box.wifi.activationTimer().body) == 7200)
        time.advance(1800)
        #expect(GuestNetwork.secondsLeft(in: try await box.wifi.activationTimer().body) == 5400, "it counts down")
    }

    @Test("Names and passwords go to the access points and the network list, the 5 GHz one also to 6 GHz")
    func wifiSettings() async throws {
        let (box, _, _) = try Self.household(at: 12)
        try await box.wifi.setNetwork(ssid: "Mueller Home", password: "Neues-Passwort-7")
        var networks = try await box.wifi.summary().networks
        #expect(networks.map(\.ssid) == ["Mueller Home", "Mueller Home", "Müller Gäste"])
        #expect(networks.map(\.password) == ["Neues-Passwort-7", "Neues-Passwort-7", "Willkommen bei Müllers"])
        var entries = try await box.wifi.ssid().status?.objectValue ?? [:]
        for name in ["priv2g", "priv5g", "priv6g"] {
            #expect(entries[name]?["SSID"] == "Mueller Home", "\(name)")
            #expect(entries[name]?["PassPhrase"] == "Neues-Passwort-7", "\(name)")
        }
        #expect(entries["guest2g"]?["SSID"] == "Müller Gäste")

        try await box.wifi.setNetwork(ssid: "Mueller 5G", visible: false, band: .fiveGHz)
        networks = try await box.wifi.summary().networks
        #expect(networks.map(\.ssid) == ["Mueller 5G", "Mueller Home", "Müller Gäste"])
        #expect(networks.map(\.isVisible) == [false, true, true])
        entries = try await box.wifi.ssid().status?.objectValue ?? [:]
        #expect(entries["priv5g"]?["SSID"] == "Mueller 5G" && entries["priv6g"]?["SSID"] == "Mueller 5G")
        #expect(entries["priv5g"]?["SSIDAdvertisementEnabled"] == false)
        #expect(entries["priv2g"]?["SSID"] == "Mueller Home")

        try await box.wifi.setGuestNetwork(ssid: "Mueller Besuch", password: "Herzlich-Willkommen-1")
        networks = try await box.wifi.summary().networks
        #expect(networks.map(\.ssid) == ["Mueller 5G", "Mueller Home", "Mueller Besuch"])
        #expect(networks.last?.password == "Herzlich-Willkommen-1")
        entries = try await box.wifi.ssid().status?.objectValue ?? [:]
        #expect(entries["guest2g"]?["SSID"] == "Mueller Besuch")
        #expect(entries["guest2g"]?["PassPhrase"] == "Herzlich-Willkommen-1")
    }

    @Test(
        "A band turned off takes its networks down, the guest Wi-Fi's too, and stays off when Wi-Fi is turned off and on"
    )
    func bandOffAndOn() async throws {
        let (box, _, _) = try Self.household(at: 12)
        try await box.wifi.setGuestEnabled(true)
        try await box.wifi.setBandEnabled(.twoPointFourGHz, false)
        var radio = RadioStatus(json: try await box.wifi.radio(id: 1).body)
        #expect(radio.isEnabled == false && radio.status == "Down")
        // 5 GHz, then 2.4 GHz and the guest Wi-Fi, which is on 2.4 GHz.
        #expect(try await box.wifi.summary().networks.map(\.isUp) == [true, false, false])
        #expect(RadioStatus(json: try await box.wifi.radio(id: 0).body).isEnabled == true)

        try await box.wifi.setEnabled(false)
        try await box.wifi.setEnabled(true)
        try await box.wifi.setGuestEnabled(true)
        #expect(try await box.wifi.summary().networks.map(\.isUp) == [true, false, false], "the band stays off")

        try await box.wifi.setBandEnabled(.twoPointFourGHz, true)
        radio = RadioStatus(json: try await box.wifi.radio(id: 1).body)
        #expect(radio.isEnabled == true && radio.status == "Up")
        #expect(try await box.wifi.summary().networks.allSatisfy(\.isUp))

        try await box.wifi.setGuestEnabled(false)
        try await box.wifi.setBandEnabled(.twoPointFourGHz, false)
        try await box.wifi.setBandEnabled(.twoPointFourGHz, true)
        #expect(try await box.wifi.summary().networks.map(\.isUp) == [true, true, false], "the guest Wi-Fi stays off")
        #expect(await routerError { try await box.wifi.setBandEnabled(.sixGHz, false) }?.kind == "invalidInput")
    }

    @Test("A channel and width go to the radio and its networks; a radio that chooses its channel keeps the one it has")
    func channels() async throws {
        let (box, _, _) = try Self.household(at: 12)
        try await box.wifi.setChannel(band: .fiveGHz, channel: .number(36), width: "80MHz")
        var radio = RadioStatus(json: try await box.wifi.radio(id: 0).body)
        #expect(radio.channel == 36 && radio.isAutoChannel == false)
        #expect(radio.channelWidthSetting == "80MHz" && radio.channelWidth == "80MHz")
        let networks = try await box.wifi.summary().networks
        #expect(networks.filter { $0.band == .fiveGHz }.map(\.channel) == [36])

        try await box.wifi.setChannel(band: .fiveGHz, channel: .automatic, width: "Auto")
        radio = RadioStatus(json: try await box.wifi.radio(id: 0).body)
        #expect(radio.channel == 36 && radio.isAutoChannel == true)
        #expect(radio.channelWidthSetting == "Auto" && radio.channelWidth == "160MHz", "its widest")
        try await box.wifi.searchChannel(band: .fiveGHz)

        // The recording's 2.4 GHz channel is set by hand.
        await #expect(throws: RouterError.self) { try await box.wifi.searchChannel(band: .twoPointFourGHz) }
        try await box.wifi.setChannel(band: .twoPointFourGHz, channel: .number(6))
        radio = RadioStatus(json: try await box.wifi.radio(id: 1).body)
        #expect(radio.channel == 6 && radio.channelWidth == "20MHz", "the width stays")
    }

    @Test("Band steering's switch; a scan changes nothing")
    func steeringAndScans() async throws {
        let (box, router, _) = try Self.household(at: 12)
        try await box.wifi.setSteeringEnabled(false)
        #expect(BandSteering(json: try await box.wifi.steering().body).isEnabled == false)
        try await box.wifi.setSteeringEnabled(true)
        #expect(BandSteering(json: try await box.wifi.steering().body).isEnabled == true)

        let before = await router.fixture
        #expect(NeighbourNetwork.list(in: try await box.wifi.scan(id: 1).body).count == 18)
        #expect(await router.fixture == before)
        await #expect(throws: RouterError.self) { try await box.wifi.scan(id: 2) }
    }

    // MARK: - More

    @Test("A light's brightness")
    func lights() async throws {
        let (box, _, _) = try Self.household(at: 12)
        try await box.led.set(.status, brightness: 20)
        #expect(LightStatus(json: try await box.led.status(.status).body).brightness == 20)
        #expect(LightStatus(json: try await box.led.status(.wireless).body).brightness == 100)
    }

    @Test("Fixed IP addresses: one per device, changed in place, in the pool's network, not the router's or another's")
    func fixedAddresses() async throws {
        let (box, _, _) = try Self.household(at: 12)
        let printer = "02:00:00:00:00:0D"
        let taken = try #require(
            StaticLease.list(in: try await box.dhcp.staticLeases().body).first { $0.mac != printer }?.ipAddress)
        let nothingToChange = await routerError {
            try await box.dhcp.changeStaticLease(mac: printer, ip: "192.168.0.61")
        }
        #expect(nothingToChange?.kind == "invalidInput")
        try await box.dhcp.addStaticLease(mac: printer, ip: "192.168.0.60")
        let second = await routerError { try await box.dhcp.addStaticLease(mac: printer, ip: "192.168.0.61") }
        guard case .rejected(500, let reasons)? = second else {
            Issue.record("Not the router's refusal: \(String(describing: second))")
            return
        }
        #expect(reasons.map(\.description) == ["Lease is already static"])
        try await box.dhcp.changeStaticLease(mac: printer, ip: "192.168.0.61")
        var leases = StaticLease.list(in: try await box.dhcp.staticLeases().body)
        #expect(leases.filter { $0.mac == printer } == [StaticLease(mac: printer, ipAddress: "192.168.0.61")])
        for ip in ["192.168.1.60", "192.168.0.254", "192.168.0.0", "192.168.0.255", "printer", taken] {
            let error = await routerError { try await box.dhcp.changeStaticLease(mac: printer, ip: ip) }
            #expect(error?.kind == "rejected", "\(ip)")
        }
        try await box.dhcp.deleteStaticLease(mac: printer)
        leases = StaticLease.list(in: try await box.dhcp.staticLeases().body)
        #expect(!leases.contains { $0.mac == printer } && leases.contains { $0.ipAddress == taken })
        for ip in ["192.168.1.60", "192.168.0.254", "192.168.0.0", "192.168.0.255", "printer", taken] {
            let error = await routerError { try await box.dhcp.addStaticLease(mac: printer, ip: ip) }
            #expect(error?.kind == "rejected", "\(ip)")
        }

        let visitor = "02:00:00:00:00:0F"
        try await box.dhcp.addStaticLease(mac: visitor, ip: "10.128.0.20", pool: .guest)
        let guest = StaticLease.list(in: try await box.dhcp.staticLeases(pool: .guest).body)
        #expect(guest == [StaticLease(mac: visitor, ipAddress: "10.128.0.20")])
        let outside = await routerError {
            try await box.dhcp.changeStaticLease(mac: visitor, ip: "192.168.0.70", pool: .guest)
        }
        #expect(outside?.kind == "rejected")
        try await box.dhcp.changeStaticLease(mac: visitor, ip: "10.128.0.21", pool: .guest)
        #expect(
            StaticLease.list(in: try await box.dhcp.staticLeases(pool: .guest).body) == [
                StaticLease(mac: visitor, ipAddress: "10.128.0.21")
            ])
    }

    @Test("VPN: the server's switch, and a VPN device added, changed and deleted")
    func vpn() async throws {
        let (box, _, _) = try Self.household(at: 12)
        try await box.wireguard.setServerEnabled(false)
        #expect(WireGuardServer.first(in: try await box.wireguard.serverStatus().body)?.isEnabled == false)
        try await box.wireguard.setServerEnabled(true)
        #expect(WireGuardServer.first(in: try await box.wireguard.serverStatus().body)?.isEnabled == true)

        let publicIP = try #require(try await box.nmc.wanStatus(details: true).data?["IPAddress"]?.stringValue)
        let configuration = try #require(try await box.wireguard.addClient(name: "Lena-iPad").status?.stringValue)
        #expect(configuration.hasPrefix("[Interface]\nPrivateKey = "))
        #expect(configuration.contains("Address = 10.0.1.4/32\nDNS = 192.168.0.254\n"))
        #expect(configuration.contains("Endpoint = \(publicIP):51820\n"))
        var clients = WireGuardClient.list(in: try await box.wireguard.clients().body)
        #expect(clients.map(\.alias) == ["Anna-iPhone", "Thomas-Laptop", "Lena-iPad"])
        let lena = try #require(clients.last)
        #expect(lena.isEnabled && lena.intranetAccess && lena.privateIPAddress == "10.0.1.4")
        #expect(lena.publicKey != nil)
        #expect(lena.publicKey == InternetBox.WireGuard.publicKey(ofConfiguration: configuration))
        let status = WireGuardClientStatus.first(in: try await box.wireguard.clientStatus(alias: "Lena-iPad").body)
        #expect(status?.isConnected == false)
        #expect(await routerError { try await box.wireguard.addClient(name: "Lena-iPad") }?.kind == "invalidInput")

        try await box.wireguard.setClient(name: "Lena-iPad", enabled: false, intranetAccess: false)
        clients = WireGuardClient.list(in: try await box.wireguard.clients().body)
        #expect(clients.last?.isEnabled == false && clients.last?.intranetAccess == false)
        try await box.wireguard.deleteClient(name: "Lena-iPad")
        clients = WireGuardClient.list(in: try await box.wireguard.clients().body)
        #expect(clients.map(\.alias) == ["Anna-iPhone", "Thomas-Laptop"])
        #expect(await routerError { try await box.wireguard.clientStatus(alias: "Lena-iPad") }?.kind == "notAvailable")
    }

    @Test("Turning the VPN on creates its server if the router has none; the router refuses a second one")
    func vpnServer() async throws {
        var fixture = try DemoRouter.bundledFixture()
        for index in fixture.entries.indices where fixture.entries[index].function == "wireguard.server_status" {
            fixture.entries[index].answer = ["status": ["WireGuard.Server.": [:]]]
        }
        let router = DemoRouter(fixture: fixture)
        let box = InternetBox(connection: router)
        #expect(WireGuardServer.first(in: try await box.wireguard.serverStatus().body) == nil)

        // As recorded, a rule sends the VPN's port to a device: it's turned off first (08 › H23).
        #expect(await routerError { try await box.wireguard.setServerEnabled(true) }?.kind == "invalidInput")
        #expect(WireGuardServer.first(in: try await box.wireguard.serverStatus().body) == nil, "nothing changed")
        try await box.firewall.enablePortForwarding(name: "wireguard", enable: false)
        var rules = PortForwardingRule.list(in: try await box.firewall.portForwarding().body)
        #expect(rules.first { $0.id == "webui_wireguard" }?.isEnabled == false)

        try await box.wireguard.setServerEnabled(true)
        let server = try #require(WireGuardServer.first(in: try await box.wireguard.serverStatus().body))
        #expect(server.alias == "default" && server.isEnabled && server.listenPort == 51_820)
        #expect(server.subnet == "10.0.1.0/24")
        #expect(await routerError { try await router.call(.sysbus("WireGuard/Server:_add")) }?.kind == "rejected")

        // While the VPN is on, the rule stays off; with the VPN off, it comes back on.
        #expect(
            await routerError { try await box.firewall.enablePortForwarding(name: "wireguard") }?.kind == "invalidInput"
        )
        try await box.wireguard.setServerEnabled(false)
        try await box.firewall.enablePortForwarding(name: "wireguard")
        rules = PortForwardingRule.list(in: try await box.firewall.portForwarding().body)
        let rule = try #require(rules.first { $0.id == "webui_wireguard" })
        #expect(rule.isEnabled && rule.name == "wireguard" && rule.forwardsUDP && rule.externalPort == "51820")
        #expect(rule.destinationIPAddress == "192.168.0.233")
    }

    @Test("Port forwarding: a rule added, changed by its name or its ID, turned off and deleted, as on the router")
    func portForwarding() async throws {
        let (box, router, _) = try Self.household(at: 12)
        let firewall = box.firewall
        let added = try await firewall.setPortForwarding(
            name: "minecraft", destinationIP: "192.168.0.53", externalPort: "25565", protocol: .tcp)
        #expect(added.status == "webui_minecraft")
        func rule() async throws -> PortForwardingRule? {
            PortForwardingRule.list(in: try await firewall.portForwarding().body).first { $0.id == "webui_minecraft" }
        }
        var minecraft = try #require(try await rule())
        #expect(minecraft.name == "minecraft" && minecraft.origin == .webUI && minecraft.isEnabled)
        #expect(
            minecraft.portProtocol == .tcp && minecraft.externalPort == "25565" && minecraft.internalPort == "25565")
        #expect(minecraft.destinationIPAddress == "192.168.0.53")

        // By its name, the same rule changes: the router puts "webui_" before it.
        try await firewall.setPortForwarding(
            name: "minecraft", destinationIP: "192.168.0.53", externalPort: "25566", internalPort: "25565",
            protocol: .both)
        minecraft = try #require(try await rule())
        #expect(
            minecraft.externalPort == "25566" && minecraft.internalPort == "25565" && minecraft.portProtocol == .both)
        try await firewall.enablePortForwarding(name: "webui_minecraft", enable: false)
        #expect(try await rule()?.isEnabled == false)
        #expect(try await rule()?.externalPort == "25566", "the rest stays")

        try await firewall.deletePortForwarding(name: "minecraft")
        #expect(try await rule() == nil)
        let gone = await routerError { try await firewall.deletePortForwarding(name: "webui_minecraft") }
        #expect(gone?.kind == "rejected")
        #expect(await router.changes.count == 9, "each with its commit, but not the refused one's")
    }

    @Test("Firewall levels, UPnP and the DMZ")
    func firewall() async throws {
        let (box, router, _) = try Self.household(at: 12)
        let firewall = box.firewall
        func levels() async throws -> FirewallLevels {
            FirewallLevels(level: try await firewall.level().body, ipv6Level: try await firewall.ipv6Level().body)
        }
        #expect(try await levels().mode == .strict)
        try await firewall.setLevel(.low)
        #expect(try await levels() == FirewallLevels(level: "Low", ipv6Level: "High"))
        #expect(try await levels().otherIPv4Mode == .off)
        try await firewall.setIPv6Level(.off)
        #expect(try await levels().mode == .off)
        #expect(try await firewall.status().body["AdvancedLevel"] == "Low")
        #expect(try await firewall.status().body["AdvancedIPv6Level"] == "Off")
        try await firewall.setIPv6Level(.custom)
        #expect(try await levels().mode == nil)
        let refused = await routerError {
            try await router.call(.sysbus("Firewall:setFirewallLevel", ["level": "Lowest"]))
        }
        #expect(refused?.kind == "rejected")

        let upnp = FirewallStatus(json: try await firewall.status().body).isUPnPEnabled
        try await firewall.setUPnPEnabled(!upnp)
        #expect(FirewallStatus(json: try await firewall.status().body).isUPnPEnabled == !upnp)

        #expect(DMZHost.list(in: try await firewall.dmz().body).isEmpty)
        #expect(try await firewall.setDMZ(destinationIP: "192.168.0.53").status == "webui")
        let host = try #require(DMZHost.list(in: try await firewall.dmz().body).first)
        #expect(host.id == "webui" && host.destinationIPAddress == "192.168.0.53" && host.isEnabled)
        try await firewall.deleteDMZ()
        #expect(DMZHost.list(in: try await firewall.dmz().body).isEmpty)
    }

    @Test("DNS servers for devices: set, read back, and the router again")
    func deviceDNS() async throws {
        let (box, router, _) = try Self.household(at: 12)
        let dns = box.dns
        #expect(DeviceDNSServers.list(in: try await dns.user().body) == ["192.168.0.53"], "the Pi-hole")
        #expect(DeviceDNSServers.list(in: try await dns.userIPv6().body) == [])
        try await dns.setDeviceServers(["1.1.1.1", "9.9.9.9"])
        #expect(DeviceDNSServers.list(in: try await dns.user().body) == ["1.1.1.1", "9.9.9.9"])
        try await dns.setDeviceServersIPv6(["2606:4700:4700:0:0:0:0:1111"])
        #expect(DeviceDNSServers.list(in: try await dns.userIPv6().body) == ["2606:4700:4700::1111"])
        try await dns.setDeviceServers([])
        #expect(DeviceDNSServers.list(in: try await dns.user().body) == [])
        let refused = await routerError {
            try await router.call(.sysbus("NMC/DHCPv4/DNSServers/User:set", ["DNSServers": "01.1.1.1"]))
        }
        #expect(refused?.kind == "rejected")
        #expect(DeviceDNSServers.list(in: try await dns.userIPv6().body) == ["2606:4700:4700::1111"])
    }

    @Test("A backup, restored: the demo's router restarts; another file isn't confirmed by its page")
    func backupAndRestore() async throws {
        let (box, router, time) = try Self.household(at: 12)
        let file = try await box.nmc.backup()
        #expect(file == DemoRouter.backup)
        let before = RebootInfo(json: try await box.nmc.rebootInfo().body).bootCounter
        try await box.nmc.restore(file)
        #expect(await routerError { try await box.devices.info() }?.kind == "unreachable")
        time.advance(31)
        #expect(RebootInfo(json: try await box.nmc.rebootInfo().body).bootCounter == before.map { $0 + 1 })

        let page = try await router.upload(
            path: "/restore", field: "restore", filename: "internetbox.cfg", data: Data("Not a backup!".utf8))
        #expect(!page.contains("restore-success"))
        #expect(await routerError { try await box.nmc.restore(Data("Not a backup!".utf8)) }?.kind == "invalidInput")
    }

    @Test("A restart: no answer for 30 s, then the router counts the start and keeps the reason")
    func restart() async throws {
        let (box, _, time) = try Self.household(at: 12)
        let before = RebootInfo(json: try await box.nmc.rebootInfo().body)
        let opened = try await box.events.openChannel(events: [["service": "Devices.Device.HGW", "event": "sysinfo"]])
        let channel = try #require(EventBatch(answer: opened).channelID)
        try await box.speedtest.start()

        try await box.nmc.reboot()
        #expect(await routerError { try await box.devices.info() }?.kind == "unreachable")
        time.advance(29)
        #expect(await routerError { try await box.nmc.rebootInfo() }?.kind == "unreachable")
        time.advance(2)
        #expect(DeviceInfo(json: try await box.devices.info().body).upTime == 1)
        let after = RebootInfo(json: try await box.nmc.rebootInfo().body)
        #expect(after.bootCounter == before.bootCounter.map { $0 + 1 })
        #expect(after.rebootSinceLastUpgrade == before.rebootSinceLastUpgrade.map { $0 + 1 })

        let history = BootRecord.history(in: try await box.nmc.rebootHistory().body)
        #expect(history.count == 10)
        let current = try #require(history.last)
        #expect(current.number == after.bootCounter.map { Int($0) })
        #expect(current.bootReason == .restart && current.shutdownDate == nil)
        #expect(current.bootDate == Self.tuesday(at: 12).addingTimeInterval(30))
        let previous = history[history.count - 2]
        #expect(previous.shutdownReason == "Netzli" && previous.shutdownDate == Self.tuesday(at: 12))
        #expect(current.cause(in: history) == .restart(by: "Netzli"))

        // Event channels and the speed test end.
        #expect(await routerError { try await box.events.poll(id: channel) }?.kind == "rejected")
        #expect(try await box.speedtest.status().status?["event"] == "IDLE")
    }

    @Test("The speed test: the ping, the download and the upload, then idle again")
    func speedTest() async throws {
        let (box, router, time) = try Self.household(at: 12)
        func status(at seconds: TimeInterval) async throws -> JSONValue {
            time.set(Self.tuesday(at: 12).addingTimeInterval(seconds))
            return try #require(try await box.speedtest.status().status)
        }
        #expect(try await status(at: 0)["event"] == "IDLE")
        #expect(try await box.speedtest.start().status == ["status": "SUCCESS", "downloadDuration": 10_000])

        let ping = try await status(at: 1)
        #expect(ping["event"] == "PROGRESS_PING" && ping["origin"] == "webui")
        #expect(ping["progress"] == 1 && ping["time_remaining"] == 20)
        #expect((1.4...1.8).contains(ping["current_value"]?.doubleValue ?? 0))
        let text = try await router.call(.ws(InternetBox.SpeedTest.service, "TestStatus")).status?.stringValue
        #expect(text?.hasPrefix("{\n\t\"event\":\t\"PROGRESS_PING\",\n\t\"origin\":\t\"webui\",\n") == true)

        let download = try await status(at: 7)
        #expect(download["event"] == "PROGRESS_DOWNLOAD" && download["progress"] == 25)
        #expect(download["time_remaining"] == 15)
        #expect((7_700...8_500).contains(download["current_value"]?.doubleValue ?? 0))
        let downloaded = try await status(at: 13)
        #expect(downloaded["event"] == "DOWNLOAD_DONE" && downloaded["progress"] == 50)
        #expect(downloaded["average"] == downloaded["max"])
        #expect((8_000...8_250).contains(downloaded["average"]?.doubleValue ?? 0))

        let upload = try await status(at: 19)
        #expect(upload["event"] == "PROGRESS_UPLOAD" && upload["progress"] == 75 && upload["time_remaining"] == 5)
        let uploaded = try await status(at: 25)
        #expect(uploaded["event"] == "UPLOAD_DONE" && uploaded["progress"] == 100 && uploaded["time_remaining"] == 0)
        #expect((7_580...7_780).contains(uploaded["average"]?.doubleValue ?? 0))
        #expect(try await status(at: 27)["event"] == "IDLE")

        // Polled every second, as the app does, a test gives its final averages.
        time.set(Self.tuesday(at: 13))
        #expect(try await box.speedtest.start().status?["status"] == "SUCCESS")
        var result = SpeedTestResult()
        for second in 1...30 {
            let status = SpeedTestStatus(json: try await status(at: 3600 + TimeInterval(second)))
            result.note(status)
        }
        #expect(result.hasFinalSpeeds)
        #expect((1.4...1.8).contains(result.pingMs ?? 0))
        #expect((8_000...8_250).contains(result.downloadMbps ?? 0))
        #expect((7_580...7_780).contains(result.uploadMbps ?? 0))
    }
}
