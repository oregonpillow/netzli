import DemoRouter
import Foundation
import Testing

@testable import InternetBoxKit

/// The Müllers' household (01 › Demo mode), made from the recorded Internet Box 4.
@Suite("Demo household")
struct DemoHouseholdTests {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar
    }()

    /// A Tuesday, at `hour` in Zurich.
    static func tuesday(at hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 3, day: 9, hour: hour, minute: minute))!
    }

    static func box(now: Date) throws -> (InternetBox, DemoRouter) {
        let router = try DemoRouter.household(now: now, calendar: calendar)
        return (InternetBox(connection: router), router)
    }

    @Test("About 18 devices with names, types and a few new ones")
    func devices() async throws {
        let now = Self.tuesday(at: 12)
        let (box, router) = try Self.box(now: now)
        let devices = try await box.devices.summary()
        #expect(devices.count == 18)
        #expect(Set(devices.compactMap(\.mac)) == Set(DemoHousehold.devices))
        #expect(devices.filter(\.isConnected).count == 15)
        #expect(devices.allSatisfy { !($0.name ?? "").hasPrefix("Device") })
        let byMAC = Dictionary(uniqueKeysWithValues: devices.map { ($0.mac ?? "", $0) })

        let iPhone = try #require(byMAC[DemoHousehold.thisDevice])
        #expect(iPhone.name == "Anna's iPhone")
        #expect(iPhone.ip == "192.168.0.12")
        #expect(iPhone.connection == .wifi(band: .fiveGHz, guest: false))

        let iPad = try #require(byMAC["02:00:00:00:00:0C"])
        #expect(iPad.connection == .wifi(band: .fiveGHz, guest: false), "Noah's iPad is on Wi-Fi")
        #expect(iPad.signalQuality == .good)
        let visitor = try #require(byMAC["02:00:00:00:00:0F"])
        #expect(visitor.isConnected)
        #expect(visitor.connection == .wifi(band: .twoPointFourGHz, guest: true))
        #expect(visitor.ip == "10.128.0.12")

        for device in devices {
            let seen = try #require(device.lastConnectionDate, "\(device.name ?? "?")")
            #expect(seen <= now && now.timeIntervalSince(seen) < 40 * 86_400, "\(device.name ?? "?"): \(seen)")
        }
        for mac in DemoHousehold.newDevices {
            let firstSeen = try #require(byMAC[mac]?.firstSeenDate)
            #expect(now.timeIntervalSince(firstSeen) < 86_400)
        }
        // Noah's iPad isn't behind ETH4 any more.
        let port = try await box.lan.ethernetPort(4)
        #expect(!port.body.jsonString().contains("02:00:00:00:00:0C"))
        #expect(await router.changes.isEmpty)
    }

    @Test("The Wi-Fi: the Müllers' names and made-up passwords, the guest Wi-Fi on for 4 hours")
    func wifi() async throws {
        let (box, _) = try Self.box(now: Self.tuesday(at: 12))
        let summary = try await box.wifi.summary()
        #expect(summary.networks.map(\.ssid) == ["Müller", "Müller", "Müller Gäste"])
        #expect(summary.networks.allSatisfy { ($0.password ?? "").count >= 12 && $0.password != Secrets.hidden })
        #expect(summary.networks.map(\.connectedDevices) == [2, 3, 1])
        let ssids = try await box.wifi.ssid().body.jsonString()
        #expect(!ssids.contains(Secrets.hidden))
        #expect(!ssids.contains("Network 1"))
        let guest = GuestNetwork(json: try await box.wifi.guest().body)
        #expect(guest.isEnabled)
        #expect(guest.turnsOffAt == Self.tuesday(at: 15), "on for 4 hours since 11:00")
        let left = GuestNetwork.secondsLeft(in: try await box.wifi.activationTimer().body)
        #expect((10_790...10_800).contains(left), "3 hours left, counting down")
    }

    @Test("Nearby networks: the neighbours' names, not the Müllers', and hidden ones without a name")
    func neighbours() async throws {
        let (box, _) = try Self.box(now: Self.tuesday(at: 12))
        for id in [0, 1] {
            let networks = NeighbourNetwork.list(in: try await box.wifi.scan(id: id).body)
            #expect(networks.count > 10)
            #expect(networks.allSatisfy { $0.isHidden || DemoHousehold.neighbours.contains($0.ssid) })
            #expect(networks.contains { $0.isHidden })
        }
    }

    @Test("Schedules block at the right times", arguments: [(12, false, false), (21, true, false), (22, true, true)])
    func schedules(hour: Int, lenaBlocked: Bool, noahBlocked: Bool) async throws {
        let (box, _) = try Self.box(now: Self.tuesday(at: hour, minute: 30))
        let schedules = Schedule.list(in: try await box.scheduler.completeSchedules(type: "ToD").body)
        let byID = Dictionary(uniqueKeysWithValues: schedules.compactMap { s in s.id.map { ($0, s) } })
        #expect(byID.count == 5)
        #expect(byID["02:00:00:00:00:02"]?.isBlockingNow == true, "the Switch is blocked all week")
        #expect(byID["02:00:00:00:00:04"]?.override == .allow)
        #expect(byID["02:00:00:00:00:04"]?.isBlockingNow == false)
        let laptop = byID["02:00:00:00:00:05"]
        #expect(laptop?.isEnabled == false && laptop?.isBlockingNow == false, "Lena's laptop: school nights, off")
        #expect(laptop?.periods == WeekGrid(.schoolNights).periods)
        #expect(byID["02:00:00:00:00:06"]?.isBlockingNow == lenaBlocked)
        #expect(
            byID["02:00:00:00:00:06"]?.summary
                == .parts([
                    .init(days: Weekday.allCases, start: 21 * 60, end: 7 * 60, endsNextDay: true, endDay: nil)
                ]))
        #expect(byID["02:00:00:00:00:0C"]?.isBlockingNow == noahBlocked)
        let single = Schedule.single(in: try await box.scheduler.deviceSchedule(mac: "02:00:00:00:00:06").body)
        #expect(single == byID["02:00:00:00:00:06"])
    }

    @Test("The kids' time limits: Lena's hour is used up, Noah has some left")
    func timeLimits() async throws {
        let (box, _) = try Self.box(now: Self.tuesday(at: 16))
        let ids = TimeLimit.ids(in: try await box.mst.get().body)
        #expect(ids.count == 18)
        let lena = TimeLimit(json: try await box.mst.config(id: "020000000006").body)
        #expect(lena.isEnabled && lena.summary == .everyDay(minutes: 60))
        #expect(TimeLimitUse(json: try await box.mst.stats(id: "020000000006").body).isUsedUp)
        let noah = TimeLimit(json: try await box.mst.config(id: "02000000000c").body)
        #expect(noah.summary == .weekdaysAndWeekend(weekdays: 120, weekend: 240))
        let use = TimeLimitUse(json: try await box.mst.stats(id: "02000000000c").body)
        #expect(use.consumedMinutes == 45 && use.leftMinutes == 75)
        #expect(TimeLimit(json: try await box.mst.config(id: "020000000002").body).summary == .noLimit)
    }

    @Test("Remote access: two VPN devices with valid names, one connected; no rule takes the VPN's port")
    func remoteAccess() async throws {
        let (box, _) = try Self.box(now: Self.tuesday(at: 12))
        let server = try #require(WireGuardServer.first(in: try await box.wireguard.serverStatus().body))
        #expect(server.isEnabled)
        let rules = PortForwardingRule.list(in: try await box.firewall.portForwarding().body)
        #expect(!rules.contains { $0.forwards(udpPort: server.listenPort ?? 51_820) }, "08 › H23")
        #expect(rules.contains { $0.id == "webui_wireguard" && !$0.isEnabled })
        let clients = WireGuardClient.list(in: try await box.wireguard.clients().body)
        #expect(clients.map(\.alias) == ["Anna-iPhone", "Thomas-Laptop"])
        #expect(clients.allSatisfy { $0.alias.wholeMatch(of: /[a-zA-Z][a-zA-Z0-9_-]{2,15}/) != nil })
        let thomas = WireGuardClientStatus.first(in: try await box.wireguard.clientStatus(alias: "Thomas-Laptop").body)
        #expect(thomas?.isConnected == true)
        #expect((thomas?.sentBytes ?? 0) > 1_000_000_000)
        let anna = WireGuardClientStatus.first(in: try await box.wireguard.clientStatus(alias: "Anna-iPhone").body)
        #expect(anna?.isConnected == false)
        #expect(anna?.lastConnected != nil)
        let hosts = DynDNSHost.list(in: try await box.dyndns.hosts().body)
        #expect(hosts.map(\.hostname) == ["muellers.example.net"])
    }

    @Test("The firewall: strict, with UPnP on, which Plex on the Raspberry Pi used; no DMZ")
    func firewall() async throws {
        let (box, _) = try Self.box(now: Self.tuesday(at: 12))
        let firewall = box.firewall
        let levels = FirewallLevels(
            level: try await firewall.level().body, ipv6Level: try await firewall.ipv6Level().body)
        #expect(levels.mode == .strict)
        #expect(FirewallStatus(json: try await firewall.status().body).isUPnPEnabled)
        let rules = PortForwardingRule.list(in: try await firewall.portForwarding().body)
        let plex = try #require(rules.first { $0.origin == .upnp })
        #expect(plex.name == "Plex Media Server" && plex.isEnabled && plex.portProtocol == .tcp)
        #expect(plex.externalPort == "32400" && plex.destinationIPAddress == "192.168.0.53", "the Raspberry Pi")
        #expect(rules.filter { $0.origin == .webUI }.count == 6)
        #expect(DMZHost.list(in: try await firewall.dmz().body).isEmpty)
    }

    @Test("The VPN configurations the app keeps: Thomas's laptop was added on this iPhone, Anna's iPhone wasn't")
    func keptVPNConfiguration() async throws {
        let (box, router) = try Self.box(now: Self.tuesday(at: 12))
        let clients = WireGuardClient.list(in: try await box.wireguard.clients().body)
        let thomas = try #require(clients.first { $0.alias == DemoHousehold.vpnDeviceAddedHere })
        let configuration = try #require(await router.vpnConfiguration(of: "Thomas-Laptop"))
        #expect(thomas.publicKey != nil)
        #expect(InternetBox.WireGuard.publicKey(ofConfiguration: configuration) == thomas.publicKey)
        #expect(configuration.contains("Address = 10.0.1.3/32\nDNS = 192.168.0.254\n"))
        #expect(configuration.contains("Endpoint = muellers.example.net:51820\n"), "where it was told the router is")
        #expect(await router.vpnConfiguration(of: "Anna-iPhone") == nil)
        #expect(await router.vpnConfiguration(of: "Lena-iPad") == nil)

        // One added since: what the add gave.
        let added = try #require(
            try await box.wireguard.addClient(name: "Lena-iPad", endpoint: "muellers.example.net").status?.stringValue)
        #expect(await router.vpnConfiguration(of: "Lena-iPad") == added)
        let fromPublicAddress = try #require(try await box.wireguard.addClient(name: "Max-iPad").status?.stringValue)
        #expect(await router.vpnConfiguration(of: "Max-iPad") == fromPublicAddress)
        try await box.wireguard.deleteClient(name: "Thomas-Laptop")
        #expect(await router.vpnConfiguration(of: "Thomas-Laptop") == nil)
    }

    @Test("The router's dates move with the demo's now")
    func dates() async throws {
        let now = Self.tuesday(at: 12)
        let (box, _) = try Self.box(now: now)
        let info = DeviceInfo(json: try await box.devices.info().body)
        let history = BootRecord.history(in: try await box.nmc.rebootHistory().body)
        let lastStart = try #require(history.last?.bootDate)
        let uptime = TimeInterval(try #require(info.upTime))
        #expect(abs(lastStart.timeIntervalSince(now.addingTimeInterval(-uptime))) < 3600)
        let leases = StaticLease.list(in: try await box.dhcp.staticLeases().body)
        #expect(leases.allSatisfy { DemoHousehold.devices.contains($0.mac) })
    }
}
