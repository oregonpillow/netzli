import Foundation
import InternetBoxKit
import Synchronization
import Testing

@testable import DemoRouter

/// The end-to-end tests' settings (02 › Testing, 6). The reads need `IB_PASSWORD`; `IB_HOSTNAME` defaults to
/// `https://internetbox.swisscom.ch`, as in pyinternetbox. The changes run on the demos every time, and on the router
/// only with `IB_E2E_WRITES=1`; the disruptive ones also need `IB_E2E_DISRUPTIVE=1`. Only the owner sets them.
enum E2E {
    static let environment = ProcessInfo.processInfo.environment
    static let password = environment["IB_PASSWORD"].flatMap { $0.isEmpty ? nil : $0 }
    static var isEnabled: Bool { password != nil }
    /// Whether the changes run on the router too.
    static var writes: Bool { isEnabled && environment["IB_E2E_WRITES"] == "1" }
    /// Whether the disruptive changes run on the router too.
    static var disruptive: Bool { writes && environment["IB_E2E_DISRUPTIVE"] == "1" }

    /// The recorded Internet Box 4, read once.
    static let recording = Result { try DemoRouter.bundledFixture() }

    static func address() throws -> RouterAddress {
        try RouterAddress(environment["IB_HOSTNAME"] ?? RouterAddress.standard.url)
    }

    /// - Parameter renewsSession: false for a session that ends with HTTP 401 instead of logging in again.
    static func connection(
        password: String? = E2E.password, renewsSession: Bool = true
    ) throws -> HTTPRouterConnection {
        HTTPRouterConnection(
            address: try address(), username: environment["IB_USERNAME"] ?? "admin", password: password,
            renewsSession: renewsSession)
    }

    /// Runs `body` with a session, and logs out after it, also when it fails.
    static func withSession<T>(_ body: (InternetBox) async throws -> T) async throws -> T {
        let connection = try connection()
        do {
            let result = try await body(InternetBox(connection: connection))
            await connection.logout()
            return result
        } catch {
            await connection.logout()
            throw error
        }
    }
}

/// The end-to-end tests: reads on the router, and the changes on the demos and the router (07 › P3.7, P4), as
/// pyinternetbox's tests make them (test_e2e.py). One at a time, as they share the router.
@Suite("End to end", .serialized)
struct E2ETests {
    /// A locally administered MAC address, which no real device has: the changes give it a device, a fixed IP address,
    /// a schedule and a time limit, so they never touch the router's own. pyinternetbox's (test_e2e.py: FAKE_MAC): the
    /// router can keep a lease on a deleted fixed IP address, and then refuses the address to any other device until
    /// the lease ends or the router restarts (03 › Quirks to keep). Both projects' tests take the same addresses, so
    /// they share the made-up device. The recording gives the same address to the router's own interfaces, which
    /// aren't in the home network's device list.
    static let mac = "02:00:00:00:00:01"
    /// The name of what the changes add, e.g. a VPN device. (test_e2e.py: DUMMY_RULE)
    static let name = "netzli-e2e"
    /// Where the test's VPN device would find the router: a name reserved for examples (RFC 2606).
    static let endpoint = "netzli-e2e.example.com"
}

// MARK: - Reads

extension E2ETests {
    @Suite("Against the router", .serialized, .enabled(if: E2E.isEnabled, "Set IB_PASSWORD to run them"))
    struct RouterReadTests {
        @Test("Without the password: an Internet Box, with its certificate checked")
        func withoutPassword() async throws {
            let connection = try E2E.connection(password: nil)
            let info = DeviceInfo(json: try await InternetBox(connection: connection).devices.info().body)
            #expect(info.isInternetBox)
            #expect(connection.certificate?.reason.hasPrefix("Checked for") == true)
            let wan = WANStatus(json: try await InternetBox(connection: connection).nmc.wanStatus().body)
            #expect(wan.linkType?.isEmpty == false)
            #expect(await !connection.isLoggedIn)
        }

        @Test("Every read in the registry answers with its default arguments")
        func reads() async throws {
            let reads = FunctionCatalog.functions.filter { function in
                function.action == .read && !function.secretResult && FunctionRegistry.functions[function.name] != nil
                    && function.parameters.allSatisfy { $0.defaultValue != nil }
            }
            try #require(!reads.isEmpty)
            try await E2E.withSession { box in
                for function in reads {
                    do {
                        let result = try await FunctionRegistry.call(function.name, arguments: [:], on: box)
                        #expect(!result.isNull, "\(function.name) answered nothing")
                    } catch RouterError.rejected(_, let reasons)
                        where function.name == "wifi.activation_timer"
                        && reasons.map(\.code).contains(InternetBox.WiFi.timerRanOut)
                    {
                        // The guest Wi-Fi's timer has run out: no timer (08 › H25).
                        #expect((try? await box.wifi.guestSecondsLeft()) == 0)
                    } catch {
                        Issue.record("\(function.name): \(error)")
                    }
                }
            }
        }

        @Test("Typed answers: the Wi-Fi, the devices and the ports")
        func typed() async throws {
            try await E2E.withSession { box in
                let wifi = try await box.wifi.summary()
                #expect(!wifi.networks.isEmpty)
                #expect(wifi.networks.allSatisfy { $0.band != nil })
                let devices = try await box.devices.summary()
                #expect(devices.contains { $0.isConnected })
                #expect(devices.allSatisfy { $0.mac.map(MACAddress.isValid) ?? false })
                let port = try await box.lan.ethernetPort(0)
                #expect(port.status?["Key"] == "ETH0")
            }
        }

        @Test("Capabilities")
        func capabilities() async throws {
            let found = try await E2E.withSession { box in try await Capabilities.probe(box) }
            #expect(!found.model.isEmpty)
            #expect(!found.firmware.isEmpty)
            #expect(found.line.kind != .unknown)
            #expect(found.line.interface != nil)
            #expect(!found.accessPoints.isEmpty)
            #expect(!found.ethernetPorts.isEmpty)
            #expect(found.missingFunctions.isEmpty, "functions not found: \(found.missingFunctions.sorted())")
        }
    }
}

// MARK: - Changes

extension E2ETests {
    /// Changes that are undone, or made for a device that doesn't exist: on the demos, and on the router with
    /// `IB_E2E_WRITES=1`.
    @Suite("Changes")
    struct ChangeTests {
        @Test(
            "A device: a fixed IP address adds it, then it's renamed, given a type and removed",
            arguments: Target.writes)
        func device(_ target: Target) async throws {
            try await Router.with(target) { router in
                let mac = try await router.fakeMAC()
                let ip = try await router.freeAddress()
                let devices = router.box.devices
                try await run {
                    try await router.box.dhcp.addStaticLease(mac: mac, ip: ip)
                    let added = try await router.waitFor { try await router.lanDevice(mac) != nil }
                    try #require(added, "The device doesn't show up")
                    try await devices.rename(key: mac, name: E2ETests.name)
                    let renamed = try await router.waitFor {
                        try await router.lanDevice(mac)?["Name"]?.stringValue == E2ETests.name
                    }
                    #expect(renamed, "The new name doesn't show")
                    try await devices.setType(key: mac, deviceType: "printer")
                    let typed = try await router.waitFor {
                        try await router.lanDevice(mac)?["DeviceType"]?.stringValue == "printer"
                    }
                    #expect(typed, "The new type doesn't show")
                    try await devices.remove(mac: mac)
                    #expect(try await router.lanDevice(mac) == nil)
                } finally: {
                    try await router.forget(mac)
                }
                #expect(try await router.uses(mac) == [])
            }
        }

        @Test("Wake-on-LAN, for a device that doesn't exist", arguments: Target.writes)
        func wakeOnLAN(_ target: Target) async throws {
            try await Router.with(target) { router in
                try await router.box.devices.wakeOnLAN(mac: try await router.fakeMAC())
            }
        }

        @Test(
            "Blocking a device without a schedule blocks it all week; unblocking turns its schedule and limit off",
            arguments: Target.writes)
        func blockAndUnblock(_ target: Target) async throws {
            try await Router.with(target) { router in
                let mac = try await router.fakeMAC()
                let id = try InternetBox.MST.id(mac: mac)
                let allWeek: JSONValue = [["begin": 0, "end": 604_800, "state": "Disable"]]
                try await run {
                    let blocked = try await router.box.devices.block(mac: mac).body["scheduleInfo"]
                    #expect(blocked?["enable"] == true)
                    #expect(blocked?["value"] == "Disable")
                    #expect(blocked?["schedule"] == allWeek)
                    let limit = try await router.box.mst.config(id: id).body
                    #expect(limit["enable"] == true)
                    let unblocked = try await router.box.devices.unblock(mac: mac).body["scheduleInfo"]
                    #expect(unblocked?["enable"] == false)
                    #expect(unblocked?["value"] == "Enable")
                    let limitAfter = try await router.box.mst.config(id: id).body
                    #expect(limitAfter["enable"] == false)
                } finally: {
                    try await router.forget(mac)
                }
                #expect(try await router.uses(mac) == [])
            }
        }

        @Test("Unblocking a device without parental controls creates none", arguments: Target.writes)
        func unblockWithoutControls(_ target: Target) async throws {
            try await Router.with(target) { router in
                let mac = try await router.fakeMAC()
                let id = try InternetBox.MST.id(mac: mac)
                try await run {
                    let unblocked = try await router.box.devices.unblock(mac: mac)
                    #expect(unblocked.status == false)
                    let ids = try await router.timeLimitIDs()
                    #expect(ids.contains(id) == false)
                } finally: {
                    try await router.forget(mac)
                }
            }
        }

        @Test("A fixed IP address, added and deleted", arguments: Target.writes)
        func fixedAddress(_ target: Target) async throws {
            try await Router.with(target) { router in
                let mac = try await router.fakeMAC()
                let ip = try await router.freeAddress()
                try await run {
                    try await router.box.dhcp.addStaticLease(mac: mac, ip: ip)
                    #expect(try await router.leases()[mac] == ip)
                    try await router.box.dhcp.deleteStaticLease(mac: mac)
                    #expect(try await router.leases()[mac] == nil)
                } finally: {
                    try await router.forget(mac)
                }
                #expect(try await router.uses(mac) == [])
            }
        }

        @Test("A fixed IP address on the guest Wi-Fi, after its DHCP range", arguments: Target.writes)
        func guestFixedAddress(_ target: Target) async throws {
            try await Router.with(target) { router in
                let mac = try await router.fakeMAC()
                let guest = GuestNetwork(json: try await router.box.wifi.guest().body)
                guard let last = guest.dhcpMaxAddress.flatMap({ IPv4Address($0) }) else {
                    try router.skip("This router has no guest address range")
                }
                let ip = IPv4Address(last.value + 1).description
                if try await router.leases(.guest).values.contains(ip) {
                    try router.skip("\(ip) is reserved on the guest Wi-Fi")
                }
                try await run {
                    try await router.box.dhcp.addStaticLease(mac: mac, ip: ip, pool: .guest)
                    #expect(try await router.leases(.guest)[mac] == ip)
                    #expect(try await router.leases()[mac] == nil, "It's on the home network too")
                    try await router.box.dhcp.deleteStaticLease(mac: mac, pool: .guest)
                    #expect(try await router.leases(.guest)[mac] == nil)
                } finally: {
                    try await router.forget(mac)
                }
                #expect(try await router.uses(mac) == [])
            }
        }

        @Test(
            "The router refuses a second fixed IP address for a device, and changes the one it has in place",
            arguments: Target.writes)
        func changeFixedAddress(_ target: Target) async throws {
            try await Router.with(target) { router in
                let mac = try await router.fakeMAC()
                let free = try await router.freeAddresses()
                guard free.count >= 2 else {
                    try router.skip("Fewer than 2 free addresses outside the DHCP range")
                }
                let dhcp = router.box.dhcp
                try await run {
                    let missing = await routerError { try await dhcp.changeStaticLease(mac: mac, ip: free[0]) }
                    #expect(missing?.kind == "invalidInput")
                    #expect(missing?.description.contains("has no fixed IP address") == true)
                    try await dhcp.addStaticLease(mac: mac, ip: free[0])
                    let second = await routerError { try await dhcp.addStaticLease(mac: mac, ip: free[1]) }
                    #expect(second?.kind == "rejected")
                    #expect(second?.description.contains("Lease is already static") == true)
                    #expect(try await router.leases()[mac] == free[0])
                    try await dhcp.changeStaticLease(mac: mac, ip: free[1])
                    #expect(try await router.leases()[mac] == free[1])
                } finally: {
                    try await router.forget(mac)
                }
                #expect(try await router.uses(mac) == [])
            }
        }

        @Test(
            "A device's schedule: a period past Sunday midnight is split, and it's turned on",
            arguments: Target.writes)
        func deviceSchedule(_ target: Target) async throws {
            try await Router.with(target) { router in
                let mac = try await router.fakeMAC()
                let scheduler = router.box.scheduler
                // Sunday 22:00 to Monday 07:00, and Wednesday 12:00 to 13:30.
                let periods = [
                    Schedule.Period(begin: 597_600, end: 25_200), Schedule.Period(begin: 216_000, end: 221_400),
                ]
                try await run {
                    try await scheduler.setDeviceSchedule(mac: mac, blockedPeriods: periods, enable: false)
                    let saved = try await scheduler.deviceSchedule(mac: mac).body["scheduleInfo"]
                    #expect(saved?["enable"] == false)
                    let times = (saved?["schedule"]?.arrayValue ?? []).map { period in
                        [period["begin"]?.intValue, period["end"]?.intValue]
                    }
                    #expect(times == [[0, 25_200], [216_000, 221_400], [597_600, 604_800]])
                    try await scheduler.enableDeviceSchedule(mac: mac)
                    let enabled = try await scheduler.deviceSchedule(mac: mac).body["scheduleInfo"]?["enable"]
                    #expect(enabled == true)
                } finally: {
                    try await router.forget(mac)
                }
                #expect(try await router.uses(mac) == [])
            }
        }

        @Test(
            "Overrides of a schedule that blocks all week, lasting and until it next changes; blocking ends one",
            arguments: Target.writes)
        func overrides(_ target: Target) async throws {
            try await Router.with(target) { router in
                let mac = try await router.fakeMAC()
                let scheduler = router.box.scheduler
                /// The state now, the lasting override, and whether one lasts until the schedule next changes.
                func state() async throws -> [JSONValue?] {
                    let info = try await scheduler.deviceSchedule(mac: mac).body["scheduleInfo"]
                    return [info?["value"], info?["override"], info?["temporaryOverride"]]
                }
                try await run {
                    try await scheduler.setDeviceSchedule(
                        mac: mac, blockedPeriods: [Schedule.Period(begin: 0, end: WeekTime.week)], enable: false)
                    let off = await routerError { try await scheduler.overrideDeviceSchedule(mac: mac, access: .allow) }
                    #expect(off?.kind == "invalidInput")
                    #expect(off?.description.contains("is off") == true)
                    try await scheduler.enableDeviceSchedule(mac: mac)
                    #expect(try await state() == ["Disable", "", false])
                    try await scheduler.overrideDeviceSchedule(mac: mac, access: .allow)
                    #expect(try await state() == ["Enable", "Enable", false])
                    try await scheduler.overrideDeviceSchedule(mac: mac, access: .schedule)
                    #expect(try await state() == ["Disable", "", false])
                    try await scheduler.overrideDeviceSchedule(mac: mac, access: .allow, untilNextChange: true)
                    #expect(try await state() == ["Enable", "", true])
                    // Following the schedule again also ends an override until the next change.
                    try await scheduler.overrideDeviceSchedule(mac: mac, access: .schedule)
                    #expect(try await state() == ["Disable", "", false])
                    try await scheduler.overrideDeviceSchedule(mac: mac, access: .allow)
                    try await router.box.devices.block(mac: mac)
                    #expect(try await state() == ["Disable", "", false])
                } finally: {
                    try await router.forget(mac)
                }
                #expect(try await router.uses(mac) == [])
            }
        }

        @Test("A daily time limit: the same every day, then one day changed", arguments: Target.writes)
        func timeLimit(_ target: Target) async throws {
            try await Router.with(target) { router in
                let mac = try await router.fakeMAC()
                let id = try InternetBox.MST.id(mac: mac)
                let mst = router.box.mst
                try await run {
                    try await mst.set(mac: mac, enable: false, minutesPerDay: 90)
                    try await mst.set(mac: mac, enable: false, allowedTime: [.saturday: 240])
                    let limit = try await mst.config(id: id).body
                    #expect(limit["enable"] == false)
                    #expect(
                        TimeLimit(json: limit).allowedMinutes == [
                            "Mon": 90, "Tue": 90, "Wed": 90, "Thu": 90, "Fri": 90, "Sat": 240, "Sun": 90,
                        ])
                    try await mst.delete(mac: mac)
                } finally: {
                    try await router.forget(mac)
                }
                #expect(try await router.timeLimitIDs().contains(id) == false)
            }
        }

        @Test("The lights: each one's brightness written back", arguments: Target.writes)
        func lights(_ target: Target) async throws {
            try await Router.with(target) { router in
                let led = router.box.led
                for light in InternetBox.LED.Light.allCases {
                    let found = LightStatus(json: try await led.status(light).body).brightness
                    let brightness = try #require(found, "The \(light.rawValue) light has no brightness")
                    try await led.set(light, brightness: brightness)
                    #expect(LightStatus(json: try await led.status(light).body).brightness == brightness)
                }
            }
        }

        @Test(
            "A VPN device: added with its configuration, changed and deleted; the others and the server stay",
            arguments: Target.writes)
        func vpnDevice(_ target: Target) async throws {
            try await Router.with(target) { router in
                guard try await router.hasVPN() else {
                    try router.skip("WireGuard is off on this router")
                }
                let wireguard = router.box.wireguard
                let name = E2ETests.name
                let endpoint = E2ETests.endpoint
                let before = try await router.vpnDevices()
                let server = try await router.vpnServer()
                // Without printing the device that has the name: its settings include its public key.
                let nameTaken = before[name] != nil
                try #require(!nameTaken, "There's a VPN device named \(name) already")
                let lanIP = LANAddress(json: try await router.box.nmc.lanIP().body).address ?? ""
                try await run {
                    let added = try await wireguard.addClient(name: name, endpoint: endpoint, intranetAccess: false)
                    // Checked without printing it: the configuration holds the device's private key.
                    let configuration = added.status?.stringValue ?? ""
                    let hasKeys =
                        configuration.contains("[Interface]") && configuration.contains("PrivateKey = ")
                        && configuration.contains("[Peer]")
                    let hasEndpoint = configuration.contains("Endpoint = \(endpoint):")
                    #expect(hasKeys)
                    #expect(hasEndpoint)
                    let device = try await router.vpnDevices()[name]
                    #expect(device?["Enable"] == true)
                    #expect(device?["IntranetAccess"] == false)
                    #expect(device?["ExtraData"]?.stringValue == "\(endpoint);\(lanIP)")
                    // The app keeps the configuration while the router has its public key (07 › P3.8). Compared
                    // without printing either.
                    let keyMatches =
                        InternetBox.WireGuard.publicKey(ofConfiguration: configuration)
                        == device?["PublicKey"]?.stringValue
                    #expect(keyMatches, "The router's PublicKey isn't the configuration's")
                    try await wireguard.setClient(name: name, enabled: false, intranetAccess: true)
                    let changed = try await router.vpnDevices()[name]
                    #expect(changed?["Enable"] == false)
                    #expect(changed?["IntranetAccess"] == true)
                    try await wireguard.deleteClient(name: name)
                } finally: {
                    if try await router.vpnDevices()[name] != nil {
                        try await wireguard.deleteClient(name: name)
                    }
                }
                let devicesKept = try await router.vpnDevices() == before
                let serverKept = try await router.vpnServer() == server
                #expect(devicesKept, "The other VPN devices changed")
                #expect(serverKept, "The VPN server changed")
            }
        }

        @Test("The speed test: it starts, runs and gives its results", arguments: Target.writes)
        func speedTest(_ target: Target) async throws {
            try await Router.with(target) { router in
                let speedtest = router.box.speedtest
                if SpeedTestStatus(json: try await speedtest.status().body).isRunning {
                    try router.skip("A speed test runs already")
                }
                let started = router.now
                let answer = try await speedtest.start().body
                try #require(answer["status"] == "SUCCESS", "The router didn't start the speed test")
                // As the app's More tab follows it (server.py: run_speed_test).
                var result = SpeedTestResult()
                var seenRunning = false
                while true {
                    let status = SpeedTestStatus(json: try await speedtest.status().body)
                    let waited = router.now.timeIntervalSince(started)
                    if status.isRunning {
                        seenRunning = true
                        result.note(status)
                    } else if seenRunning {
                        break
                    } else if waited > 15 {
                        Issue.record("The speed test didn't start: it stays idle")
                        return
                    }
                    if waited > 180 {
                        Issue.record("The speed test didn't finish within 3 minutes")
                        return
                    }
                    try await router.wait(.seconds(1))
                }
                #expect(result.pingMs != nil)
                #expect(result.downloadMbps != nil)
                #expect(result.uploadMbps != nil)
                #expect(result.hasFinalSpeeds)
            }
        }

        @Test("Turning the guest Wi-Fi off while it's off", arguments: Target.writes)
        func guestOffWhileOff(_ target: Target) async throws {
            try await Router.with(target) { router in
                let wifi = router.box.wifi
                if GuestNetwork(json: try await wifi.guest().body).isEnabled {
                    try router.skip("The guest Wi-Fi is on: not touching it")
                }
                try await wifi.setGuestEnabled(false)
                #expect(GuestNetwork(json: try await wifi.guest().body).isEnabled == false)
            }
        }

        @Test("Nearby networks: a scan with each radio, which changes nothing (08 › H27)", arguments: Target.writes)
        func scan(_ target: Target) async throws {
            try await Router.with(target) { router in
                let before = try await router.wifiSettings()
                var seen: [String] = []
                for (band, name) in try await router.radioNames() {
                    let started = router.now
                    let answer = try await router.box.wifi.scan(name).body
                    let seconds = Int(router.now.timeIntervalSince(started).rounded())
                    #expect(answer.arrayValue != nil, "The \(band.rawValue) scan isn't a list")
                    let networks = NeighbourNetwork.list(in: answer)
                    if target != .router {
                        #expect(networks.count == (band == .fiveGHz ? 19 : 18))
                    }
                    #expect(networks.allSatisfy { MACAddress.isValid($0.bssid) })
                    seen.append("\(band.rawValue): \(networks.count) networks after \(seconds) s")
                }
                let kept = try await router.wifiSettings() == before
                #expect(kept, "The Wi-Fi's settings changed")
                if target == .router {
                    print("08 › H27, a scan: \(seen.joined(separator: "; ")).")
                }
            }
        }

        @Test("The firewall's levels and UPnP written back", arguments: Target.writes)
        func firewall(_ target: Target) async throws {
            try await Router.with(target) { router in
                let firewall = router.box.firewall
                func levels() async throws -> FirewallLevels {
                    FirewallLevels(
                        level: try await firewall.level().body, ipv6Level: try await firewall.ipv6Level().body)
                }
                let before = try await levels()
                let level = try InternetBox.Firewall.Level(checking: try #require(before.level))
                let ipv6Level = try InternetBox.Firewall.IPv6Level(checking: try #require(before.ipv6Level))
                #expect(try await firewall.setLevel(level).status == true)
                #expect(try await firewall.setIPv6Level(ipv6Level).status == true)
                #expect(try await levels() == before)

                func upnp() async throws -> Bool {
                    let status = try await firewall.status().body
                    return try #require(status["UpnpPortForwardingEnable"]?.boolValue as Bool?)
                }
                let enabled = try await upnp()
                #expect(try await firewall.setUPnPEnabled(enabled).status == true)
                #expect(try await upnp() == enabled)
            }
        }

        @Test("Port forwarding: a rule added off, changed and deleted; the others stay", arguments: Target.writes)
        func portForwarding(_ target: Target) async throws {
            try await Router.with(target) { router in
                let firewall = router.box.firewall
                let ip = try await router.freeAddress()
                let id = "webui_\(E2ETests.name)"
                let before = try await router.portForwards()
                try #require(before[id] == nil, "The router has a rule \(id) already")
                try await run {
                    let added = try await firewall.setPortForwarding(
                        name: E2ETests.name, destinationIP: ip, externalPort: "65001", protocol: .tcp, enabled: false)
                    #expect(added.status == .string(id))
                    let rule = try await router.portForwards()[id]
                    #expect(rule == [false, "6", "65001", "65001", .string(ip), .string(E2ETests.name)])
                    try await firewall.setPortForwarding(
                        name: E2ETests.name, destinationIP: ip, externalPort: "65001-65002", internalPort: "65011",
                        enabled: false)
                    let changed = try await router.portForwards()[id].map { Array($0.prefix(4)) }
                    #expect(changed == [false, "6,17", "65001-65002", "65011"])
                    try await firewall.deletePortForwarding(name: E2ETests.name)
                } finally: {
                    if try await router.portForwards()[id] != nil {
                        try await firewall.deletePortForwarding(name: id)
                    }
                }
                let kept = try await router.portForwards() == before
                #expect(kept, "The other rules changed")
            }
        }

        @Test(
            "Port forwarding: a rule turned on and off by its name and its ID, with its settings kept",
            arguments: Target.writes)
        func portForwardingSwitch(_ target: Target) async throws {
            try await Router.with(target) { router in
                let firewall = router.box.firewall
                let ip = try await router.freeAddress()
                let id = "webui_\(E2ETests.name)"
                let before = try await router.portForwards()
                try #require(before[id] == nil, "The router has a rule \(id) already")
                try await run {
                    try await firewall.setPortForwarding(
                        name: E2ETests.name, destinationIP: ip, externalPort: "65001-65002", internalPort: "65011",
                        protocol: .tcp, enabled: false)
                    #expect(try await firewall.enablePortForwarding(name: E2ETests.name).status == .string(id))
                    let on = try await router.portForwards()[id]
                    #expect(on == [true, "6", "65001-65002", "65011", .string(ip), .string(E2ETests.name)])
                    try await firewall.enablePortForwarding(name: id, enable: false)
                    let off = try await router.portForwards()[id]
                    #expect(off == [false, "6", "65001-65002", "65011", .string(ip), .string(E2ETests.name)])
                } finally: {
                    if try await router.portForwards()[id] != nil {
                        try await firewall.deletePortForwarding(name: id)
                    }
                }
                let kept = try await router.portForwards() == before
                #expect(kept, "The other rules changed")
            }
        }

        @Test("Port forwarding: a rule for the VPN's port is refused while the VPN is on", arguments: Target.writes)
        func portForwardingVPNPort(_ target: Target) async throws {
            try await Router.with(target) { router in
                let server = WireGuardServer.first(in: try await router.box.wireguard.serverStatus().body)
                guard try await router.hasVPN(), server?.isEnabled == true else {
                    try router.skip("The VPN is off on this router")
                }
                let ip = try await router.freeAddress()
                let port = try await router.vpnPort()
                let before = try await router.portForwards()
                let refused = await routerError {
                    try await router.box.firewall.setPortForwarding(
                        name: E2ETests.name, destinationIP: ip, externalPort: "\(port - 1)-\(port + 1)", protocol: .both
                    )
                }
                #expect(refused?.kind == "invalidInput")
                #expect(refused?.description.contains("The VPN is on and needs UDP port \(port)") == true)
                let kept = try await router.portForwards() == before
                #expect(kept, "The rules changed")
            }
        }

        @Test("The DMZ: a free address, then none; skipped while a device has it", arguments: Target.writes)
        func dmz(_ target: Target) async throws {
            try await Router.with(target) { router in
                let firewall = router.box.firewall
                if try await firewall.dmz().status?.isTruthy == true {
                    try router.skip("A DMZ host is set: not touching it")
                }
                let ip = try await router.freeAddress()
                try await run {
                    #expect(try await firewall.setDMZ(destinationIP: ip).status == "webui")
                    let host = DMZHost.list(in: try await firewall.dmz().body).first { $0.id == "webui" }
                    #expect(host?.destinationIPAddress == ip)
                } finally: {
                    try await firewall.deleteDMZ()
                }
                #expect(try await firewall.dmz().status == [:])
            }
        }

        @Test("The DNS servers for devices written back, for IPv4 and IPv6", arguments: Target.writes)
        func deviceDNS(_ target: Target) async throws {
            try await Router.with(target) { router in
                let dns = router.box.dns
                let ipv4 = DeviceDNSServers.list(in: try await dns.user().body)
                let ipv6 = DeviceDNSServers.list(in: try await dns.userIPv6().body)
                #expect(try await dns.setDeviceServers(ipv4).status == true)
                #expect(try await dns.setDeviceServersIPv6(ipv6).status == true)
                #expect(DeviceDNSServers.list(in: try await dns.user().body) == ipv4)
                #expect(DeviceDNSServers.list(in: try await dns.userIPv6().body) == ipv6)
            }
        }
    }
}

// MARK: - Disruptive changes

extension E2ETests {
    /// Changes that cut devices off for a moment, or restart the router: on the demos, and on the router with
    /// `IB_E2E_DISRUPTIVE=1` too.
    @Suite("Disruptive changes")
    struct DisruptiveChangeTests {
        @Test(
            "The guest Wi-Fi: on for 1 hour, off while its timer counts down, and no timer again",
            arguments: Target.disruptive)
        func guestOnOff(_ target: Target) async throws {
            try await Router.with(target) { router in
                let wifi = router.box.wifi
                func isOn() async throws -> Bool { GuestNetwork(json: try await wifi.guest().body).isEnabled }
                func timer() async throws -> JSONValue { try await wifi.activationTimer().body }
                if try await isOn() {
                    try router.skip("The guest Wi-Fi is on: not touching it")
                }
                // It goes on counting down once the guest Wi-Fi is off (08 › H25).
                if try await wifi.guestSecondsLeft() > 0 {
                    try router.skip("The guest Wi-Fi's timer still runs, which this test couldn't set again")
                }
                // What the router answers, for 08 › H25.
                var seen: [String] = []
                try await run {
                    let asked = router.now
                    try await wifi.setGuestEnabled(true, hours: 1)
                    #expect(try await isOn())
                    // An Internet Box 5 Pro switches a moment after answering: a change sent before may be undone by it.
                    let up = try await router.waitFor(timeout: 30, every: .seconds(1)) {
                        try await router.accessPointsUp(guest: true).contains(true)
                    }
                    #expect(up, "The guest Wi-Fi's access points didn't come up")
                    let set = try await timer()
                    #expect((3540...3600).contains(GuestNetwork.secondsLeft(in: set)), "The timer isn't set to 1 hour")
                    let guest = try await wifi.guest().body
                    let turnsOffAt = GuestNetwork(json: guest).turnsOffAt
                    let inAnHour = turnsOffAt.map { abs($0.timeIntervalSince(asked) - 3600) < 120 } ?? false
                    #expect(inAnHour, "It doesn't turn off in an hour")
                    let timeout = guest["ActivationTimeout"] ?? .null
                    seen.append("on for 1 hour, getActivationTimer answers \(set) and ActivationTimeout is \(timeout)")
                    // The timer counts down, while it's on and once it's off.
                    try await router.wait(.seconds(5))
                    let later = try await timer()
                    #expect(GuestNetwork.secondsLeft(in: later) < GuestNetwork.secondsLeft(in: set))
                    seen.append("5 s later \(later)")
                    // As the app turns it off: while its timer runs.
                    try await wifi.setGuestEnabled(false)
                    let off = try await isOn() == false
                    #expect(off, "Turned off while its timer runs, it stays on")
                    _ = try await router.waitFor(timeout: 30, every: .seconds(1)) {
                        try await !router.accessPointsUp(guest: true).contains(true)
                    }
                    let afterOff = try await timer()
                    try await router.wait(.seconds(5))
                    let afterOffLater = try await timer()
                    let timeoutAfterOff = try await wifi.guest().body["ActivationTimeout"] ?? .null
                    seen.append(
                        "turned off, it's \(off ? "off" : "on"), getActivationTimer answers \(afterOff) and 5 s later "
                            + "\(afterOffLater), and ActivationTimeout is \(timeoutAfterOff)")
                } finally: {
                    // Setting the timer turns the guest Wi-Fi on, also with 0 (08 › H25), so it goes first.
                    if try await wifi.guestSecondsLeft() > 0 {
                        _ = try await router.box.connection.call(
                            .sysbus("NMC/WlanTimer:setActivationTimer", ["InterfaceName": "guest", "Timeout": 0]))
                        try await router.wait(.seconds(2))
                        let on = try await isOn()
                        seen.append("setting the timer to 0, it's \(on ? "on" : "off")")
                    }
                    if try await isOn() {
                        // Not while it's still switching on.
                        _ = try await router.waitFor(timeout: 30, every: .seconds(1)) {
                            try await router.accessPointsUp(guest: true).contains(true)
                        }
                        try await wifi.setGuestEnabled(false)
                    }
                    if target == .router {
                        print("08 › H25, the guest Wi-Fi's timer: \(seen.joined(separator: "; ")).")
                    }
                }
                let down = try await router.waitFor(timeout: 30, every: .seconds(1)) {
                    try await !router.accessPointsUp(guest: true).contains(true)
                }
                #expect(down, "The guest Wi-Fi's access points stayed up")
                // And it stays off.
                try await router.wait(.seconds(5))
                #expect(try await isOn() == false)
                #expect(try await !router.accessPointsUp(guest: true).contains(true))
                #expect(try await wifi.guestSecondsLeft() == 0)
            }
        }

        @Test("Wi-Fi off, then on, with the guest Wi-Fi as it was", arguments: Target.disruptive)
        func wifiOffOn(_ target: Target) async throws {
            try await Router.with(target) { router in
                let wifi = router.box.wifi
                func isOn() async throws -> Bool { try await wifi.status().body["Enable"]?.isTruthy == true }
                func guestIsOn() async throws -> Bool { GuestNetwork(json: try await wifi.guest().body).isEnabled }
                guard try await router.isWired() else {
                    try router.skip("This Mac isn't wired to the router, so it couldn't turn Wi-Fi back on")
                }
                guard try await isOn() else {
                    try router.skip("Wi-Fi is off: not touching it")
                }
                let guestWasOn = try await guestIsOn()
                if guestWasOn, GuestNetwork.secondsLeft(in: try await wifi.activationTimer().body) > 0 {
                    try router.skip("The guest Wi-Fi is on with a timer, which this test couldn't set again")
                }
                try await run {
                    try await wifi.setEnabled(false)
                    #expect(try await isOn() == false)
                    // An Internet Box 5 Pro turns Wi-Fi off a few seconds after answering: turning it on before may
                    // leave it off.
                    let down = try await router.waitFor(timeout: 30, every: .seconds(1)) {
                        try await !router.accessPointsUp().contains(true)
                    }
                    #expect(down, "The access points stayed up")
                    // The router would turn all of Wi-Fi back on with the guest Wi-Fi.
                    let refused = await routerError { try await wifi.setGuestEnabled(true) }
                    #expect(refused?.kind == "invalidInput")
                    #expect(refused?.description.contains("Wi-Fi is off") == true)
                    #expect(try await isOn() == false)
                } finally: {
                    try await wifi.setEnabled(true)
                    _ = try await router.waitFor(timeout: 90, every: .seconds(2)) {
                        try await router.accessPointsUp().contains(true)
                    }
                    if guestWasOn {
                        try await wifi.setGuestEnabled(true)
                    }
                }
                #expect(try await router.accessPointsUp().contains(true))
                #expect(try await isOn())
                #expect(try await guestIsOn() == guestWasOn)
            }
        }

        @Test("The Wi-Fi's name and visibility written back", arguments: Target.disruptive)
        func wifiNetworkWrittenBack(_ target: Target) async throws {
            try await Router.with(target) { router in
                let wifi = router.box.wifi
                guard try await router.isWired() else {
                    try router.skip("This Mac isn't wired to the router, so it would lose its connection")
                }
                let before = try await router.wifiSettings()
                let main = try await wifi.accessPoints().filter { !$0.isGuest }
                let bandsShareSettings = try await wifi.status().body["ConfigurationMode"]?.isTruthy == true
                // When the bands share their settings, one change, without a band, sets them all.
                let written: [(AccessPoint, WiFiBand?)] =
                    bandsShareSettings ? main.prefix(1).map { ($0, nil) } : main.map { ($0, $0.band) }
                try #require(!written.isEmpty, "No Wi-Fi network to write back")
                let up = try await router.upAccessPoints()
                for (accessPoint, band) in written {
                    try await wifi.setNetwork(
                        ssid: accessPoint.ssid, visible: accessPoint.settings["SSIDAdvertisementEnabled"]?.boolValue,
                        band: band)
                    #expect(try await router.wifiRestarted(up))
                }
                let kept = try await router.wifiSettings() == before
                #expect(kept, "The Wi-Fi's settings changed")
            }
        }

        @Test(
            "A band's network hidden and shown again; the other bands' stay as they are",
            arguments: Target.disruptive, WiFiBand.allCases)
        func hideOneBand(_ target: Target, _ band: WiFiBand) async throws {
            try await Router.with(target) { router in
                let wifi = router.box.wifi
                guard try await router.isWired() else {
                    try router.skip("This Mac isn't wired to the router, so it would lose its connection")
                }
                if try await wifi.status().body["ConfigurationMode"]?.isTruthy == true {
                    try router.skip("The Wi-Fi bands share their settings")
                }
                guard let accessPoint = try await wifi.accessPoints().first(where: { !$0.isGuest && $0.band == band })
                else {
                    try router.skip("This router has no \(band.rawValue) Wi-Fi")
                }
                guard accessPoint.settings["SSIDAdvertisementEnabled"]?.isTruthy == true else {
                    try router.skip("The \(band.rawValue) network is hidden: not touching it")
                }
                func others(_ settings: JSONValue) -> [String: JSONValue] {
                    (settings["accessPoints"]?.objectValue ?? [:]).filter { $0.key != accessPoint.name }
                }
                let before = try await router.wifiSettings()
                let up = try await router.upAccessPoints()
                try await run {
                    try await wifi.setNetwork(visible: false, band: band)
                    #expect(try await router.wifiRestarted(up))
                    let hidden = try await router.wifiSettings()
                    #expect(hidden["accessPoints"]?[accessPoint.name]?[1] == false)
                    #expect(others(hidden) == others(before), "Another band's network changed")
                } finally: {
                    try await wifi.setNetwork(visible: true, band: band)
                }
                #expect(try await router.wifiRestarted(up))
                let kept = try await router.wifiSettings() == before
                #expect(kept, "The Wi-Fi's settings changed")
            }
        }

        @Test("The guest Wi-Fi's name written back, and it stays on or off", arguments: Target.disruptive)
        func guestNetworkWrittenBack(_ target: Target) async throws {
            try await Router.with(target) { router in
                let wifi = router.box.wifi
                let names = Set(try await wifi.accessPoints().filter(\.isGuest).map(\.ssid))
                guard names.count == 1, let name = names.first ?? nil else {
                    try router.skip("No guest Wi-Fi, or one with a different name on each band")
                }
                let before = try await router.wifiSettings()
                let wasOn = GuestNetwork(json: try await wifi.guest().body).isEnabled
                try await wifi.setGuestNetwork(ssid: name)
                let kept = try await router.wifiSettings() == before
                #expect(kept, "The Wi-Fi's settings changed")
                #expect(GuestNetwork(json: try await wifi.guest().body).isEnabled == wasOn)
            }
        }

        @Test(
            "A band's channel and width written back (08 › H27)",
            arguments: Target.disruptive, WiFiBand.allCases)
        func channelWrittenBack(_ target: Target, _ band: WiFiBand) async throws {
            try await Router.with(target) { router in
                guard try await router.isWired() else {
                    try router.skip("This Mac isn't wired to the router, so it could lose its connection")
                }
                let name = try await router.radioName(band)
                let before = try await router.radio(name)
                let channel: WiFiChannel =
                    before.isAutoChannel == true ? .automatic : .number(Int(try #require(before.channel)))
                // A width the web UI doesn't offer stays as it is. (test_e2e.py: test_set_channel_reverts)
                let width = before.channelWidthSetting.flatMap {
                    InternetBox.WiFi.channelWidths(band).contains($0) ? $0 : nil
                }
                let asked = router.now
                try await router.box.wifi.setChannel(band: band, channel: channel, width: width)
                let after = try await router.radio(name)
                #expect(after.isAutoChannel == before.isAutoChannel)
                #expect(after.channelWidthSetting == before.channelWidthSetting)
                if before.isAutoChannel != true {
                    #expect(after.channel == before.channel)
                }
                // The router may look for a channel again, or listen for radar on 5 GHz.
                let seen = try await router.watch(radio: name, from: asked, for: 90)
                if target == .router {
                    print(
                        """
                        08 › H27, the \(band.rawValue) channel written back, from \(Router.describe(before)), in \
                        seconds after asking: \(seen.joined(separator: "; ")).
                        """)
                }
            }
        }

        @Test(
            "Finding a better channel: refused while the channel is set by hand, otherwise the router looks (08 › H27)",
            arguments: Target.disruptive, WiFiBand.allCases)
        func searchChannel(_ target: Target, _ band: WiFiBand) async throws {
            try await Router.with(target) { router in
                let wifi = router.box.wifi
                let name = try await router.radioName(band)
                let before = try await router.radio(name)
                guard before.isAutoChannel == true else {
                    // Refused before anything is sent.
                    let refused = await routerError { try await wifi.searchChannel(band: band) }
                    #expect(refused?.kind == "invalidInput")
                    #expect(refused?.description.contains("set by hand") == true)
                    return
                }
                guard try await router.isWired() else {
                    try router.skip("This Mac isn't wired to the router, so it could lose its connection")
                }
                let asked = router.now
                try await wifi.searchChannel(band: band)
                let seen = try await router.watch(radio: name, from: asked, for: 120)
                #expect(try await router.radio(name).isAutoChannel == true)
                if target == .router {
                    print(
                        """
                        08 › H27, finding a better \(band.rawValue) channel, from \(Router.describe(before)), in \
                        seconds after asking: \(seen.joined(separator: "; ")).
                        """)
                }
            }
        }

        @Test(
            "A band off, then on again: its networks go down, and come back (wifi.py: set_band_enabled)",
            arguments: Target.disruptive, WiFiBand.allCases)
        func bandOffAndOn(_ target: Target, _ band: WiFiBand) async throws {
            try await Router.with(target) { router in
                let wifi = router.box.wifi
                guard try await router.isWired() else {
                    try router.skip("This Mac isn't wired to the router, so it could lose its connection")
                }
                guard try await wifi.status().body["Enable"]?.isTruthy == true else {
                    try router.skip("Wi-Fi is off: not touching it")
                }
                let name = try await router.radioName(band)
                guard try await router.radio(name).status == "Up" else {
                    try router.skip("The \(band.rawValue) Wi-Fi is off: not touching it")
                }
                func bandIsUp() async throws -> Bool {
                    try await wifi.summary().networks.contains { !$0.isGuest && $0.band == band && $0.isUp }
                }
                let asked = router.now
                var down: TimeInterval?
                try await run {
                    try await wifi.setBandEnabled(band, false)
                    #expect(try await router.radio(name).isEnabled == false)
                    let wentDown = try await router.waitFor(timeout: 30, every: .seconds(2)) {
                        try await router.radio(name).status != "Up"
                    }
                    #expect(wentDown, "The radio stayed up")
                    down = router.now.timeIntervalSince(asked)
                    #expect(try await bandIsUp() == false, "its network shows as down")
                } finally: {
                    try await wifi.setBandEnabled(band, true)
                }
                let turnedOn = router.now
                let cameUp = try await router.waitFor(timeout: 60, every: .seconds(2)) {
                    try await router.radio(name).status == "Up"
                }
                #expect(cameUp, "The radio didn't come back up")
                #expect(try await router.radio(name).isEnabled == true)
                #expect(try await router.waitFor(timeout: 30, every: .seconds(2)) { try await bandIsUp() })
                if target == .router {
                    print(
                        """
                        The \(band.rawValue) band off after \(Int(down ?? -1)) s, and up again \
                        \(Int(router.now.timeIntervalSince(turnedOn))) s after it was turned on.
                        """)
                }
            }
        }

        @Test("Band steering written back", arguments: Target.disruptive)
        func steeringWrittenBack(_ target: Target) async throws {
            try await Router.with(target) { router in
                let wifi = router.box.wifi
                let enabled = try #require(BandSteering(json: try await wifi.steering().body).isEnabled as Bool?)
                do {
                    try await wifi.setSteeringEnabled(enabled)
                } catch RouterError.invalidInput(let message) {
                    // On, though the 2.4 and 5 GHz networks differ: the web UI wouldn't turn it on.
                    try router.skip(message)
                }
                #expect(BandSteering(json: try await wifi.steering().body).isEnabled == enabled)
            }
        }

        @Test(
            "A Wi-Fi schedule with one minute off, half a week away: saved off, turned on and off, and deleted",
            arguments: Target.disruptive)
        func wifiSchedule(_ target: Target) async throws {
            try await Router.with(target) { router in
                let scheduler = router.box.scheduler
                if try await scheduler.wifiSchedule().status?.isTruthy == true {
                    try router.skip("There's a Wi-Fi schedule: not touching it")
                }
                let week = WeekTime.week
                let minute = WeekTime.seconds(of: router.now, calendar: router.calendar) / 60 * 60
                let begin = min((minute + week / 2) % week, week - 60)
                func saved() async throws -> JSONValue? { try await scheduler.wifiSchedule().body["scheduleInfo"] }
                try await run {
                    try await scheduler.setWiFiSchedule(
                        offPeriods: [Schedule.Period(begin: begin, end: begin + 60)], enable: false)
                    let off = try await saved()
                    #expect(off?["enable"] == false)
                    let periods = (off?["schedule"]?.arrayValue ?? []).map { period in
                        [period["begin"], period["end"], period["state"]]
                    }
                    #expect(periods == [[JSONValue(begin), JSONValue(begin + 60), "Disable"]])
                    try await scheduler.enableWiFiSchedule()
                    #expect(try await saved()?["enable"] == true)
                    try await scheduler.enableWiFiSchedule(enable: false)
                    let again = try await saved()
                    #expect(again?["enable"] == false)
                    #expect(again?["schedule"]?.arrayValue?.count == 1)
                } finally: {
                    if try await scheduler.wifiSchedule().status?.isTruthy == true {
                        try await scheduler.removeWiFiSchedule()
                    }
                }
                #expect(try await scheduler.wifiSchedule().status == false)
            }
        }

        @Test(
            "The VPN: refused while port forwarding takes its port, otherwise on, then off",
            arguments: Target.disruptive)
        func vpnSwitch(_ target: Target) async throws {
            try await Router.with(target) { router in
                let wireguard = router.box.wireguard
                func isOn() async throws -> Bool {
                    WireGuardServer.first(in: try await wireguard.serverStatus().body)?.isEnabled == true
                }
                guard try await router.hasVPN() else {
                    try router.skip("WireGuard is off on this router")
                }
                if try await isOn() {
                    try router.skip("The VPN is on: turning it off would cut off its devices")
                }
                let port = try await router.vpnPort()
                let rules = PortForwardingRule.list(in: try await router.box.firewall.portForwarding().body)
                let taken = rules.contains { $0.forwards(udpPort: port) }
                try await run {
                    if taken {
                        let refused = await routerError { try await wireguard.setServerEnabled(true) }
                        #expect(refused?.kind == "invalidInput")
                        #expect(refused?.description.contains("port forwarding sends it to a device") == true)
                    } else {
                        try await wireguard.setServerEnabled(true)
                        #expect(try await isOn())
                    }
                } finally: {
                    if try await isOn() {
                        try await wireguard.setServerEnabled(false)
                    }
                }
                #expect(try await isOn() == false)
            }
        }

        @Test(
            "A restart: the router goes away, comes back, and counts the start with Netzli as the reason (08 › H4)",
            arguments: Target.disruptive)
        func restart(_ target: Target) async throws {
            try await Router.with(target) { router in
                let before = try #require(RebootInfo(json: try await router.box.nmc.rebootInfo().body).bootCounter)
                // On the router, a session from before the restart shows whether it outlives it, and a new connection
                // logs in once that works again. Each logs in once: no new connection is tried.
                let old = target == .router ? try E2E.connection(renewsSession: false) : nil
                let fresh = target == .router ? try E2E.connection() : nil
                let box = fresh.map { InternetBox(connection: $0) } ?? router.box
                try await run {
                    if let old {
                        _ = try await InternetBox(connection: old).wireguard.appStatus()
                    }
                    let asked = router.now
                    func seconds() -> Int { Int(router.now.timeIntervalSince(asked).rounded()) }
                    do {
                        try await router.box.nmc.reboot(reason: "Netzli")
                    } catch RouterError.unreachable(_) {
                        // The connection may go before the answer comes.
                    }
                    let gone = try await router.waitFor(timeout: 120, every: .seconds(1)) {
                        await router.deviceInfoError() != nil
                    }
                    try #require(gone, "The router still answers 2 minutes after it was asked to restart")
                    let wentAway = seconds()
                    var whileAway: Set<String> = []
                    let back = try await router.waitFor(timeout: 600, every: .seconds(1)) {
                        guard let error = await router.deviceInfoError() else { return true }
                        whileAway.insert(note(error))
                        return false
                    }
                    try #require(back, "The router didn't answer again within 10 minutes")
                    let answered = seconds()
                    var after: RebootInfo?
                    var whileLoggingIn: Set<String> = []
                    let loggedIn = try await router.waitFor(timeout: 600, every: .seconds(2)) {
                        do {
                            after = RebootInfo(json: try await box.nmc.rebootInfo().body)
                            return true
                        } catch let error as RouterError {
                            switch error {
                            case .wrongPassword, .loginBlocked, .certificate: throw error
                            default: whileLoggingIn.insert(note(error))
                            }
                            return false
                        }
                    }
                    try #require(loggedIn, "Logging in didn't work within 10 minutes of the router answering")
                    let loginWorked = seconds()
                    let online = try await router.waitFor(timeout: 600, every: .seconds(2)) {
                        guard let answer = try? await box.nmc.wanStatus() else { return false }
                        return WANStatus(json: answer.body).isConnected
                    }
                    #expect(online, "The internet wasn't back within 10 minutes of logging in")
                    let internet = seconds()
                    var oldSession = "wasn't checked"
                    if let old {
                        do {
                            _ = try await InternetBox(connection: old).wireguard.appStatus()
                            oldSession = "still works"
                        } catch RouterError.notPermitted(_) {
                            oldSession = "has ended (HTTP 401)"
                        } catch {
                            oldSession = "fails: \(error)"
                        }
                    }
                    #expect(after?.bootCounter == before + 1)
                    let history = BootRecord.history(in: try await box.nmc.rebootHistory().body)
                    let newest = history.last
                    #expect(newest.map { Int64($0.number) } == before + 1)
                    #expect(newest?.bootReason == .restart)
                    #expect(history.dropLast().last?.shutdownReason == "Netzli")
                    if target == .router {
                        func listed(_ notes: Set<String>) -> String {
                            notes.isEmpty ? "nothing failed" : notes.sorted().joined(separator: ", ")
                        }
                        print(
                            """
                            08 › H4, a restart, in seconds after asking for it: gone after \(wentAway), \
                            DeviceInfo:get answered after \(answered), logging in worked after \(loginWorked), \
                            the internet was up after \(internet). The session from before \(oldSession). \
                            While it was gone: \(listed(whileAway)). While logging in: \(listed(whileLoggingIn)).
                            """)
                    }
                } finally: {
                    await old?.logout()
                    await fresh?.logout()
                }
            }
        }

        @Test(
            "A backup, restored: the router restarts with the same settings (08 › H28)", arguments: Target.disruptive)
        func backupAndRestore(_ target: Target) async throws {
            try await Router.with(target) { router in
                let before = try #require(RebootInfo(json: try await router.box.nmc.rebootInfo().body).bootCounter)
                var upTime = DeviceInfo(json: try await router.box.devices.info().body).upTime
                // A minute after it had started, e.g. after the restart's test, the router took a restore without
                // restarting (08 › H28), which the app reports. Here it gets its first 3 minutes.
                if target == .router, let started = upTime, started < 180 {
                    try await router.wait(.seconds(180 - started))
                    upTime = DeviceInfo(json: try await router.box.devices.info().body).upTime
                }
                let rules = try await router.portForwards()
                let dns = DeviceDNSServers.list(in: try await router.box.dns.user().body)
                // The file holds the router's passwords: it's only compared, never printed or written.
                let file = try await router.box.nmc.backup()
                #expect(try InternetBox.NMC.checkedBackup(file) == file, "The router's own backup isn't base 64 text")
                let fresh = target == .router ? try E2E.connection() : nil
                let box = fresh.map { InternetBox(connection: $0) } ?? router.box
                try await run {
                    let asked = router.now
                    func seconds() -> Int { Int(router.now.timeIntervalSince(asked).rounded()) }
                    var upload = "its page said restore-success"
                    do {
                        try await router.box.nmc.restore(file)
                    } catch RouterError.unreachable(_) {
                        // The connection may go before the answer comes.
                        upload = "the connection went before an answer"
                    }
                    let answeredRestore = seconds()
                    let gone = try await router.waitFor(timeout: 300, every: .seconds(1)) {
                        await router.deviceInfoError() != nil
                    }
                    try #require(gone, "The router still answers 5 minutes after the restore")
                    let wentAway = seconds()
                    let back = try await router.waitFor(timeout: 600, every: .seconds(1)) {
                        await router.deviceInfoError() == nil
                    }
                    try #require(back, "The router didn't answer again within 10 minutes")
                    let answered = seconds()
                    var after: RebootInfo?
                    let loggedIn = try await router.waitFor(timeout: 600, every: .seconds(2)) {
                        do {
                            after = RebootInfo(json: try await box.nmc.rebootInfo().body)
                            return true
                        } catch let error as RouterError {
                            switch error {
                            case .wrongPassword, .loginBlocked, .certificate: throw error
                            default: return false
                            }
                        }
                    }
                    try #require(loggedIn, "Logging in didn't work within 10 minutes of the router answering")
                    let loginWorked = seconds()
                    #expect(after?.bootCounter == before + 1)
                    let history = BootRecord.history(in: try await box.nmc.rebootHistory().body)
                    let reason = history.dropLast().last?.shutdownReason
                    if target != .router { #expect(reason == "Netzli") }
                    #expect(DeviceDNSServers.list(in: try await box.dns.user().body) == dns)
                    let kept = try await router.portForwards() == rules
                    #expect(kept, "The rules changed")
                    if target == .router {
                        print(
                            """
                            08 › H28, a restore, sent \(upTime.map(String.init) ?? "?") s after the router started, \
                            in seconds after sending the file: the upload ended after \(answeredRestore) (\(upload)), \
                            was gone after \(wentAway), DeviceInfo:get answered after \(answered), \
                            logging in worked after \(loginWorked). The shutdown's reason: \(reason ?? "none"). \
                            The backup was \(file.count) bytes.
                            """)
                    }
                } finally: {
                    await fresh?.logout()
                }
            }
        }
    }
}

// MARK: - Targets

/// Where a change runs. Each test case gets its own: a new demo, or a new session with the router.
enum Target: String, Sendable, CustomTestStringConvertible {
    /// The recorded Internet Box 4: its guest Wi-Fi is on, and port forwarding takes the VPN's port.
    case recording
    /// The demo's household, whose time runs: its guest Wi-Fi is on with a timer, and its VPN is on.
    case household
    /// The recording with the guest Wi-Fi off and the VPN's port free, so the changes the others skip run on a demo
    /// too.
    case quiet
    /// The router at `IB_HOSTNAME`.
    case router

    /// Where the changes run: the demos, and the router with `IB_E2E_WRITES=1`.
    static var writes: [Target] { [.recording, .household, .quiet] + (E2E.writes ? [.router] : []) }
    /// Where the disruptive changes run: the demos, and the router with `IB_E2E_DISRUPTIVE=1` too.
    static var disruptive: [Target] { [.recording, .household, .quiet] + (E2E.disruptive ? [.router] : []) }

    var testDescription: String {
        switch self {
        case .recording: "the recording (demo)"
        case .household: "the household (demo)"
        case .quiet: "the recording, guest Wi-Fi and VPN port off (demo)"
        case .router: "the router"
        }
    }
}

/// The demos' time: `Router.wait` moves it on instead of sleeping, so their runs take no time.
final class DemoClock: Sendable {
    private let date: Mutex<Date>

    init(_ date: Date) {
        self.date = Mutex(date)
    }

    var now: Date { date.withLock { $0 } }

    func advance(_ duration: Duration) {
        let (seconds, attoseconds) = duration.components
        date.withLock { $0 = $0.addingTimeInterval(Double(seconds) + Double(attoseconds) / 1e18) }
    }
}

/// A target for one test case, with the helpers of pyinternetbox's tests (test_e2e.py).
struct Router: Sendable {
    /// The demos' router is in Zurich, and their time starts on a Tuesday at noon, as in the household's tests.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar
    }()
    static let start = calendar.date(from: DateComponents(year: 2027, month: 3, day: 9, hour: 12))!

    let target: Target
    let box: InternetBox
    /// The session with the router; nil on the demos.
    let session: HTTPRouterConnection?
    /// The demo's time; nil on the router.
    let time: DemoClock?
    /// The router's calendar: schedules go by its days.
    let calendar: Calendar

    var now: Date { time?.now ?? .now }

    /// Runs `body` with a new target, and logs out of the router after it, also when it fails.
    @discardableResult
    static func with<T>(_ target: Target, _ body: (Router) async throws -> T) async throws -> T {
        let router = try await make(target)
        return try await run {
            try await body(router)
        } finally: {
            await router.close()
        }
    }

    static func make(_ target: Target) async throws -> Router {
        switch target {
        case .recording, .quiet:
            let time = DemoClock(start)
            let demo = DemoRouter(
                fixture: try E2E.recording.get(), traffic: nil, clock: { time.now }, calendar: calendar)
            let router = Router(
                target: target, box: InternetBox(connection: demo), session: nil, time: time, calendar: calendar)
            if target == .quiet {
                try await router.quieten()
            }
            return router
        case .household:
            let time = DemoClock(start)
            let demo = try DemoRouter.household(now: time.now, calendar: calendar, clock: { time.now })
            return Router(
                target: target, box: InternetBox(connection: demo), session: nil, time: time, calendar: calendar)
        case .router:
            let session = try E2E.connection()
            return Router(
                target: target, box: InternetBox(connection: session), session: session, time: nil, calendar: .current)
        }
    }

    /// Logs out of the router.
    func close() async {
        await session?.logout()
    }

    /// Skips this test case, as pyinternetbox's tests skip. Swift Testing's console shows a skipped case as passed,
    /// without the reason, so on the router the reason is printed too.
    func skip(_ reason: String) throws -> Never {
        if target == .router {
            print("Skipped on the router: “\(Test.current?.displayName ?? "a test")”: \(reason)")
        }
        try Test.cancel(Comment(rawValue: reason))
    }

    /// Waits: on the demos, their time moves on.
    func wait(_ duration: Duration) async throws {
        if let time {
            time.advance(duration)
        } else {
            try await Task.sleep(for: duration)
        }
    }

    /// Checks `condition` until it holds, or `timeout` seconds have passed: some changes take a moment to show on the
    /// router. (test_e2e.py: _wait_for)
    func waitFor(
        timeout: TimeInterval = 10, every interval: Duration = .milliseconds(250),
        _ condition: () async throws -> Bool
    ) async throws -> Bool {
        let deadline = now.addingTimeInterval(timeout)
        while !(try await condition()) {
            if now > deadline { return false }
            try await wait(interval)
        }
        return true
    }

    /// Turns the guest Wi-Fi off, and every port forwarding rule that sends the VPN's port to a device.
    func quieten() async throws {
        try await box.wifi.setGuestEnabled(false)
        let port = try await vpnPort()
        for rule in PortForwardingRule.list(in: try await box.firewall.portForwarding().body) {
            if rule.forwards(udpPort: port) {
                try await box.firewall.enablePortForwarding(name: rule.id, enable: false)
            }
        }
    }

    // MARK: - Devices

    /// The devices on the home network. (test_e2e.py: _lan_devices)
    func lanDevices() async throws -> [JSONValue] {
        try await box.devices.get(expression: "lan and not self").status?.arrayValue ?? []
    }

    func lanDevice(_ mac: String) async throws -> JSONValue? {
        try await lanDevices().first { $0["Key"]?.stringValue == mac }
    }

    /// The fixed IP addresses of a network, by MAC address in upper case.
    func leases(_ pool: InternetBox.DHCP.Pool = .default) async throws -> [String: String] {
        let leases = StaticLease.list(in: try await box.dhcp.staticLeases(pool: pool).body)
        return Dictionary(leases.map { ($0.mac, $0.ipAddress) }, uniquingKeysWith: { first, _ in first })
    }

    /// The IDs of the time limits. (test_e2e.py: _mst_ids)
    func timeLimitIDs() async throws -> [String] {
        TimeLimit.ids(in: try await box.mst.get().body)
    }

    /// What the router has for `mac`. Unlike pyinternetbox, it looks at both networks' fixed IP addresses.
    /// (test_e2e.py: _uses)
    func uses(_ mac: String) async throws -> [String] {
        var found: [String] = []
        if try await lanDevice(mac) != nil {
            found.append("a device")
        }
        for pool in InternetBox.DHCP.Pool.allCases {
            if try await leases(pool)[mac] != nil {
                found.append("a fixed IP address (\(pool.rawValue))")
            }
        }
        if try await box.scheduler.deviceSchedule(mac: mac).status?.isTruthy == true {
            found.append("a schedule")
        }
        if try await timeLimitIDs().contains(InternetBox.MST.id(mac: mac)) {
            found.append("a time limit")
        }
        return found
    }

    /// Deletes everything the router has for `mac`, in an order that doesn't bring the device back: the fixed IP
    /// addresses first, as deleting one adds the device again. (test_e2e.py: _forget)
    func forget(_ mac: String) async throws {
        for pool in InternetBox.DHCP.Pool.allCases {
            if try await leases(pool)[mac] != nil {
                try await box.dhcp.deleteStaticLease(mac: mac, pool: pool)
            }
        }
        if try await lanDevice(mac) != nil {
            // Also deletes its schedule and time limit.
            try await box.devices.remove(mac: mac)
        } else {
            if try await box.scheduler.deviceSchedule(mac: mac).status?.isTruthy == true {
                try await box.scheduler.removeDeviceSchedule(mac: mac)
            }
            if try await timeLimitIDs().contains(InternetBox.MST.id(mac: mac)) {
                try await box.mst.delete(mac: mac)
            }
        }
    }

    /// The made-up device's MAC address, once the router is found to have nothing for it. (test_e2e.py: fake_mac)
    func fakeMAC() async throws -> String {
        let found = try await uses(E2ETests.mac)
        if !found.isEmpty {
            try skip("\(E2ETests.mac) is in use on this router: \(found.joined(separator: ", "))")
        }
        return E2ETests.mac
    }

    /// The home network's addresses outside the DHCP range that no device, fixed IP address, port forwarding rule or
    /// DMZ uses, the highest first. (test_e2e.py: _free_addresses)
    func freeAddresses() async throws -> [String] {
        let lan = LANAddress(json: try await box.nmc.lanIP().body)
        guard let network = lan.network, let first = lan.dhcpMinAddress.flatMap({ IPv4Address($0) }),
            let last = lan.dhcpMaxAddress.flatMap({ IPv4Address($0) }),
            network.broadcastAddress.value > network.networkAddress.value + 1
        else { return [] }
        var used: Set<String> = [network.address.description]
        for device in try await lanDevices() {
            let addresses = device["IPv4Address"]?.arrayValue ?? []
            used.formUnion(([device["IPAddress"]] + addresses.map { $0["Address"] }).compactMap { $0?.stringValue })
        }
        used.formUnion(try await leases().values)
        let rules = try await box.firewall.portForwarding().body.objectValue ?? [:]
        let dmz = try await box.firewall.dmz().body.objectValue ?? [:]
        used.formUnion((Array(rules.values) + Array(dmz.values)).compactMap { $0["DestinationIPAddress"]?.stringValue })
        let hosts = (network.networkAddress.value + 1)..<network.broadcastAddress.value
        return hosts.reversed().map { IPv4Address($0) }
            .filter { !(first...last).contains($0) && !used.contains($0.description) }.map(\.description)
    }

    /// The highest free address. (test_e2e.py: free_ip)
    func freeAddress() async throws -> String {
        guard let free = try await freeAddresses().first else {
            try skip("No free address outside the DHCP range")
        }
        return free
    }

    /// The port forwarding rules by ID, with the settings the tests compare: not their status, which can change on its
    /// own. (test_e2e.py: _port_forwards)
    func portForwards() async throws -> [String: [JSONValue]] {
        let fields = ["Enable", "Protocol", "ExternalPort", "InternalPort", "DestinationIPAddress", "Description"]
        let rules = try await box.firewall.portForwarding().status?.objectValue ?? [:]
        return rules.mapValues { rule in fields.map { rule[$0] ?? .null } }
    }

    /// Whether this Mac reaches the router through an Ethernet port, not Wi-Fi, so it can turn Wi-Fi back on. The demos
    /// count as wired. (test_e2e.py: _runner_is_wired)
    func isWired() async throws -> Bool {
        guard session != nil else { return true }
        guard let address = Self.localAddress(towards: try E2E.address().host),
            let me = try await lanDevices().first(where: { $0["IPAddress"]?.stringValue == address.description })
        else { return false }
        let tags = (me["Tags"]?.stringValue ?? "").split(separator: " ")
        return (me["InterfaceName"]?.stringValue ?? "").lowercased().hasPrefix("eth") && !tags.contains("wifi")
    }

    /// This Mac's address towards `host`: the one a UDP socket connected to it gets, which sends nothing.
    static func localAddress(towards host: String) -> IPv4Address? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var found: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &found) == 0, let first = found else { return nil }
        defer { freeaddrinfo(found) }
        let probe = socket(AF_INET, SOCK_DGRAM, 0)
        guard probe >= 0 else { return nil }
        defer { Darwin.close(probe) }
        guard connect(probe, first.pointee.ai_addr, first.pointee.ai_addrlen) == 0 else { return nil }
        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(probe, $0, &length) }
        }
        guard named == 0 else { return nil }
        return IPv4Address(UInt32(bigEndian: local.sin_addr.s_addr))
    }

    /// What keeps `DeviceInfo:get` from answering, which works without the password, with a short timeout; nil when it
    /// answers.
    func deviceInfoError() async -> (any Error)? {
        var call = RouterCall.sysbus("DeviceInfo:get").withoutLogin()
        call.timeout = .seconds(3)
        do {
            _ = try await box.connection.call(call)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Wi-Fi and VPN

    /// What `setNetwork` and `setGuestNetwork` can change: each access point's and network entry's name, visibility,
    /// password, and encryption or switch. Only to compare: it holds the passwords. (test_e2e.py: _wifi_networks)
    func wifiSettings() async throws -> JSONValue {
        var accessPoints: [String: JSONValue] = [:]
        for accessPoint in try await box.wifi.accessPoints() {
            let settings = accessPoint.settings
            accessPoints[accessPoint.name] = [
                settings["SSID"] ?? .null, settings["SSIDAdvertisementEnabled"] ?? .null,
                settings["Security"]?["KeyPassPhrase"] ?? .null, settings["Security"]?["ModeEnabled"] ?? .null,
            ]
        }
        var entries: [String: JSONValue] = [:]
        for (name, entry) in try await box.wifi.ssid().status?.objectValue ?? [:] {
            entries[name] = [
                entry["SSID"] ?? .null, entry["SSIDAdvertisementEnabled"] ?? .null, entry["PassPhrase"] ?? .null,
                entry["PersistentEnable"] ?? .null,
            ]
        }
        return ["accessPoints": .object(accessPoints), "entries": .object(entries)]
    }

    /// Whether each access point of the Wi-Fi, or of the guest Wi-Fi, is up: switching takes a few seconds.
    /// (test_e2e.py: _access_points_up)
    func accessPointsUp(guest: Bool = false) async throws -> [Bool] {
        try await box.wifi.accessPoints().filter { $0.isGuest == guest }.map { $0.settings["VAPStatus"] == "Up" }
    }

    /// The Wi-Fi's access points that are up, by name. (test_e2e.py: _up_access_points)
    func upAccessPoints() async throws -> Set<String> {
        let accessPoints = try await box.wifi.accessPoints()
        return Set(accessPoints.filter { !$0.isGuest && $0.settings["VAPStatus"] == "Up" }.map(\.name))
    }

    /// Waits for the access points in `up` to restart after a change, if they do: an Internet Box 5 Pro restarts them a
    /// few seconds after it answered, and another change sent meanwhile could race it. False if they don't come back
    /// up. (test_e2e.py: _wifi_restarted)
    func wifiRestarted(_ up: Set<String>) async throws -> Bool {
        _ = try await waitFor(timeout: 15, every: .seconds(1)) { !up.isSubset(of: try await upAccessPoints()) }
        return try await waitFor(timeout: 60, every: .seconds(2)) { up.isSubset(of: try await upAccessPoints()) }
    }

    /// The name of the main Wi-Fi's radio on a band, e.g. "wifi0_bcm" or "rad6g0", for `wifi.radio(_:)` and
    /// `wifi.scan(_:)`. It skips the test on a router without the band.
    func radioName(_ band: WiFiBand) async throws -> String {
        guard let name = try await radioNames().first(where: { $0.band == band })?.name else {
            try skip("This router has no \(band.rawValue) Wi-Fi")
        }
        return name
    }

    /// The main Wi-Fi's radios, by band, e.g. 2.4, 5 and 6 GHz on an Internet Box 5 Pro.
    func radioNames() async throws -> [(band: WiFiBand, name: String)] {
        let accessPoints = try await box.wifi.accessPoints().filter { !$0.isGuest }
        return WiFiBand.allCases.compactMap { band in
            accessPoints.first { $0.band == band }?.radio.map { (band, $0) }
        }
    }

    func radio(_ name: String) async throws -> RadioStatus {
        RadioStatus(json: try await box.wifi.radio(name).body)
    }

    /// What a radio shows until `seconds` after `start`, read every 2 s: each new state, with the seconds since `start`
    /// (08 › H27).
    func watch(radio name: String, from start: Date, for seconds: TimeInterval) async throws -> [String] {
        var seen: [String] = []
        var last: String?
        while true {
            let state: String
            do {
                state = Self.describe(try await radio(name))
            } catch {
                state = "the read failed: \(note(error))"
            }
            if state != last {
                seen.append("\(Int(now.timeIntervalSince(start).rounded())): \(state)")
                last = state
            }
            if now.timeIntervalSince(start) >= seconds { return seen }
            try await wait(.seconds(2))
        }
    }

    /// A radio's channel, width and state in a few words, e.g. "channel 52, 160MHz, automatic, searching".
    static func describe(_ radio: RadioStatus) -> String {
        var parts = ["channel \(radio.channel.map(String.init) ?? "unknown")", radio.channelWidth ?? "no width"]
        if radio.isAutoChannel == true { parts.append("automatic") }
        if radio.isSearchingChannel == true { parts.append("searching") }
        if let status = radio.status, status != "Up" { parts.append(status) }
        return parts.joined(separator: ", ")
    }

    /// Whether WireGuard is on: the VPN works only then. False on a router without it.
    func hasVPN() async throws -> Bool {
        do {
            let apps = try await box.wireguard.appStatus().status?.objectValue ?? [:]
            return apps.values.contains { $0["Enable"]?.isTruthy == true }
        } catch RouterError.notAvailable(_) {
            return false
        }
    }

    /// The VPN's UDP port: the server's, or the Internet Box 4's for a server the router hasn't made yet.
    func vpnPort() async throws -> Int {
        WireGuardServer.first(in: try await box.wireguard.serverStatus().body)?.listenPort ?? 51_820
    }

    /// The VPN devices by name, with the settings the tests compare. (test_e2e.py: _wireguard_clients)
    func vpnDevices() async throws -> [String: JSONValue] {
        let fields = ["Enable", "IntranetAccess", "PublicKey", "PrivateIPAddress", "ExtraData"]
        var devices: [String: JSONValue] = [:]
        for client in (try await box.wireguard.clients().status?.objectValue ?? [:]).values {
            guard let name = client["Alias"]?.stringValue, !name.isEmpty else { continue }
            devices[name] = .object(Dictionary(uniqueKeysWithValues: fields.map { ($0, client[$0] ?? .null) }))
        }
        return devices
    }

    /// The VPN server, without its status: that can change on its own. (test_e2e.py: _wireguard_server)
    func vpnServer() async throws -> JSONValue {
        let servers = try await box.wireguard.serverStatus().status?.objectValue ?? [:]
        return .object(
            servers.mapValues { server in .object((server.objectValue ?? [:]).filter { $0.key != "Status" }) })
    }
}

// MARK: - Helpers

/// Runs `body`, then `cleanup`, also when `body` fails, like Python's try/finally. When both fail, the body's error is
/// thrown, and the cleanup's recorded.
@discardableResult
func run<T>(_ body: () async throws -> T, finally cleanup: () async throws -> Void) async throws -> T {
    let result: T
    do {
        result = try await body()
    } catch {
        do {
            try await cleanup()
        } catch let cleanupError {
            Issue.record(cleanupError, "While cleaning up after another error")
        }
        throw error
    }
    try await cleanup()
    return result
}

extension RouterError {
    /// The case's name, to compare errors in tests.
    var kind: String {
        switch self {
        case .unreachable: "unreachable"
        case .certificate: "certificate"
        case .wrongPassword: "wrongPassword"
        case .loginBlocked: "loginBlocked"
        case .notPermitted: "notPermitted"
        case .notAvailable: "notAvailable"
        case .rejected: "rejected"
        case .invalidInput: "invalidInput"
        case .unexpectedAnswer: "unexpectedAnswer"
        }
    }
}

/// The `RouterError` that `body` throws, or nil.
func routerError(_ body: () async throws -> some Any) async -> RouterError? {
    do {
        _ = try await body()
        return nil
    } catch {
        return error as? RouterError
    }
}

/// An error in a few words, for the restart's notes, e.g. "unreachable" or "rejected (HTTP 503)".
func note(_ error: any Error) -> String {
    guard let error = error as? RouterError else { return "\(type(of: error))" }
    if case .rejected(let status, _) = error {
        return "rejected (HTTP \(status))"
    }
    return error.kind
}
