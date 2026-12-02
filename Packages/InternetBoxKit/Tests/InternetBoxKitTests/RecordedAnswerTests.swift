import DemoRouter
import Foundation
import Testing

@testable import InternetBoxKit

/// The answers recorded from the Internet Box 4 (07 › P0.5: DemoRouter's `IB4-00.json`, personal data replaced). The
/// decoders read them, and DemoRouter answers the app's requests with them, so these tests also check that the app
/// sends the calls the capture recorded from pyinternetbox.
@Suite("Recorded answers")
struct RecordedAnswerTests {
    static func box() throws -> InternetBox {
        InternetBox(connection: DemoRouter(fixture: try DemoRouter.bundledFixture()))
    }

    /// Reads the capture doesn't record: the event channel's (07 › P0.5).
    static let notRecorded: Set<String> = [
        "events.device_network", "events.ethernet_ports", "events.open_channel", "events.poll", "events.subscribe",
        "events.unsubscribe",
    ]

    @Test("Every registered read finds the answers recorded for its calls, with each recorded argument")
    func registeredReads() async throws {
        let fixture = try DemoRouter.bundledFixture()
        let router = DemoRouter(fixture: fixture)
        let box = InternetBox(connection: router)
        let reads = FunctionRegistry.names.filter { FunctionCatalog.function(named: $0)?.action == .read }
            .subtracting(Self.notRecorded)
        // With the defaults, if every parameter has one, and with each recorded set of arguments.
        let withDefaults = reads.filter { function in
            FunctionCatalog.function(named: function)?.parameters.allSatisfy { $0.defaultValue != nil } ?? true
        }
        var calls: [(function: String, arguments: [String: JSONValue])] = withDefaults.sorted().map { ($0, [:]) }
        for entry in fixture.entries where reads.contains(entry.function) && !entry.arguments.isEmpty {
            if !calls.contains(where: { $0.function == entry.function && $0.arguments == entry.arguments }) {
                calls.append((entry.function, entry.arguments))
            }
        }
        #expect(calls.count > withDefaults.count, "some reads are recorded with arguments")
        #expect(Set(calls.map(\.function)) == reads, "every read is called")
        for (function, arguments) in calls {
            let recorded = fixture.entries.filter { $0.function == function && $0.arguments == arguments }
            do {
                _ = try await FunctionRegistry.call(function, arguments: arguments, on: box)
                #expect(recorded.allSatisfy { $0.error == nil }, "\(function)(\(arguments)): the router refused")
            } catch let error as RouterError {
                let refusals = recorded.compactMap { $0.error?.routerError.kind }
                #expect(refusals.contains(error.kind), "\(function)(\(arguments)): \(error)")
            }
        }
        #expect(await router.changes.isEmpty)
    }

    @Test("The router's identity and internet line")
    func identity() async throws {
        let box = try Self.box()
        let info = DeviceInfo(json: try await box.devices.info().body)
        #expect(info.isInternetBox)
        #expect(info.modelName == "IB4-00")
        #expect(info.softwareVersion == "15.21.36")
        #expect(info.serialNumber == "SN0000000001")
        #expect(info.baseMAC == "02:00:00:00:00:01")
        #expect((info.upTime ?? 0) > 0)

        let status = NMCStatus(json: try await box.nmc.status().body)
        #expect(status.activeWANInterface == "XGS-PON")

        let short = WANStatus(json: try await box.nmc.wanStatus().body)
        #expect(short.linkType == "gpon")
        #expect(short.connectionState == "Bound")
        #expect(short.ipAddress == nil, "without the session, the router leaves out the addresses")
        let details = WANStatus(json: try await box.nmc.wanStatus(details: true).body)
        #expect(details.linkType == "gpon")
        #expect(details.ipAddress?.hasPrefix("203.0.113.") == true)
        #expect(details.ipv6DelegatedPrefix?.hasPrefix("2001:db8:") == true)
        #expect(details.macAddress == "02:00:00:00:00:01")
    }

    @Test("The devices on the home network")
    func devices() async throws {
        let devices = try await Self.box().devices.summary()
        #expect(devices.count == 25)
        #expect(devices.filter(\.isConnected).count == 13)
        #expect(devices.allSatisfy { $0.mac?.hasPrefix("02:00:00:00:") == true })
        #expect(devices.allSatisfy { $0.name?.isEmpty == false })
        #expect(devices.contains { device in if case .ethernet = device.connection { true } else { false } })
        #expect(devices.contains { device in if case .wifi = device.connection { true } else { false } })
        #expect(devices.contains { $0.signalDBm != nil }, "connected Wi-Fi devices have a signal")
        #expect(devices.allSatisfy { $0.signalDBm == nil || $0.isConnected })
    }

    @Test("The Wi-Fi networks, with their passwords hidden")
    func wifi() async throws {
        let box = try Self.box()
        let summary = try await box.wifi.summary()
        #expect(summary.enabled == true)
        #expect(summary.networks.map(\.accessPoint) == ["wl0", "wl1", "wlguest2"])
        #expect(summary.networks.map(\.isGuest) == [false, false, true])
        #expect(summary.networks.map(\.band) == [.fiveGHz, .twoPointFourGHz, .twoPointFourGHz])
        #expect(summary.networks.map(\.ssid) == ["Network 1", "Network 1", "Network 2"])
        #expect(summary.networks.allSatisfy { $0.password == Secrets.hidden })

        let ssids = try await box.wifi.ssid().status?.objectValue ?? [:]
        #expect(Set(ssids.keys) == ["priv2g", "priv5g", "priv6g", "guest2g", "guest5g", "guest6g"])
        #expect(ssids.values.allSatisfy { ["", Secrets.hidden].contains($0["PassPhrase"]?.stringValue ?? "none") })
    }

    @Test("Probing the recorded Internet Box 4")
    func capabilities() async throws {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let found = try await Capabilities.probe(try Self.box(), now: now)
        #expect(found.model == "IB4-00")
        #expect(found.firmware == "15.21.36")
        #expect(found.serialNumber == "SN0000000001")
        #expect(
            found.line
                == InternetLine(kind: .fibre, linkType: "gpon", activeWANInterface: "XGS-PON", interface: "veip0"))
        #expect(
            found.accessPoints == [
                WiFiAccessPointInfo(name: "wl0", isGuest: false, radio: "wifi0_bcm", band: .fiveGHz),
                WiFiAccessPointInfo(name: "wl1", isGuest: false, radio: "wifi1_bcm", band: .twoPointFourGHz),
                WiFiAccessPointInfo(name: "wlguest2", isGuest: true, radio: "wifi1_bcm", band: .twoPointFourGHz),
            ])
        #expect(found.networkBands == [.twoPointFourGHz, .fiveGHz, .sixGHz])
        #expect(!found.hasSixGHz, "its 6 GHz networks have no access point of the router's")
        #expect(found.ethernetPorts == ["ETH0", "ETH1", "ETH2", "ETH3", "ETH4"])
        #expect(found.hasWireGuard)
        #expect(found.wlanBoxes == 0)
        #expect(found.missingFunctions.isEmpty)
    }

    @Test("Schedules and time limits, recorded and hand-written")
    func schedules() throws {
        let fixture = try DemoRouter.bundledFixture()
        let schedules = fixture.entries.filter { $0.function == "scheduler.device_schedule" }
        let infos = schedules.compactMap { $0.answer?["data"]?["scheduleInfo"] }
        #expect(schedules.contains { $0.answer?["status"] == false }, "a device without a schedule")
        #expect(infos.contains { $0["enable"] == true && $0["value"] == "Enable" && $0["override"] == "" })
        let handWritten = schedules.filter { $0.source == "hand-written" }.compactMap {
            $0.answer?["data"]?["scheduleInfo"]
        }
        #expect(handWritten.contains { $0["value"] == "Disable" && $0["override"] == "" }, "blocked by the schedule")
        #expect(
            handWritten.contains { $0["value"] == "Enable" && $0["override"] == "Enable" }, "an override that lasts")

        let limits = fixture.entries.filter { $0.function == "mst.config" }.compactMap { $0.answer?["data"] }
        #expect(limits.contains { $0["enable"] == true && $0["allowedTime"]?["Mon"] == 15 })
    }

    @Test("Nearby networks from the recorded scans: the strongest first, hidden ones without a name")
    func scans() async throws {
        let box = try Self.box()
        let fiveGHz = NeighbourNetwork.list(in: try await box.wifi.scan(id: 0).body)
        #expect(fiveGHz.count == 19)
        #expect(zip(fiveGHz, fiveGHz.dropFirst()).allSatisfy { ($0.signalDBm ?? 0) >= ($1.signalDBm ?? 0) })
        let strongest = try #require(fiveGHz.first)
        #expect(strongest.ssid == "Network 12" && strongest.bssid == "02:00:00:00:00:0F")
        #expect(strongest.signalDBm == -58 && strongest.signalQuality == .good)
        #expect(strongest.channel == 116 && strongest.centreChannel == 122 && strongest.widthMHz == 80)
        #expect(strongest.security == "WPA2-Personal" && strongest.wifiGeneration == 5)
        #expect(fiveGHz.filter(\.isHidden).count == 2)

        let twoGHz = NeighbourNetwork.list(in: try await box.wifi.scan(id: 1).body)
        #expect(twoGHz.count == 18)
        #expect(twoGHz.first?.signalDBm == -47 && twoGHz.first?.wifiGeneration == 4)
        #expect(twoGHz.filter(\.isHidden).count == 4)
        #expect(twoGHz.allSatisfy { ($0.channel ?? 0) <= 13 })

        #expect(BandSteering(json: try await box.wifi.steering().body).isEnabled == true)
    }

    @Test("The devices' Wi-Fi details and addresses")
    func deviceDetails() async throws {
        let devices = try await Self.box().devices.summary()
        let phone = try #require(devices.first { $0.ip == "192.168.0.12" })
        #expect(phone.type == "iPhone")
        #expect(phone.connection == .wifi(band: .fiveGHz, guest: false))
        #expect(phone.signalDBm == -60)
        #expect(phone.signalQuality == .good)
        #expect(phone.wifiStandard == "ax")
        #expect(phone.wifiGeneration == 6)
        #expect(phone.channelWidth == "80MHz")
        #expect(phone.signalNoiseRatio == 27)
        #expect(phone.ipv6Addresses == ["2001:db8::1", "fe80::2"], "global addresses first")
        #expect(phone.firstSeenDate != nil)
        #expect(phone.lastConnectionDate != nil)
        let wired = try #require(devices.first { $0.connection == .ethernet(port: "ETH3") })
        #expect(wired.wifiStandard == nil)
        #expect(wired.signalQuality == nil)
        #expect(devices.allSatisfy { $0.wifiStandard == nil || $0.isConnected })
    }

    @Test("Router health: memory, temperatures, thermal mitigation, starts")
    func health() async throws {
        let box = try Self.box()
        let memory = MemoryStatus(json: try await box.devices.memoryStatus().body)
        #expect(memory.totalKB == 1_001_700)
        let used = try #require(memory.usedFraction)
        #expect(abs(used - 350_484.0 / 1_001_700.0) < 0.0001)

        let sensors = TemperatureSensor.list(in: try await box.temperature.sensor().body)
        #expect(sensors.map(\.name) == ["cpu", "eth10g", "orientationSensor", "wl0", "wl1"])
        #expect(sensors.hottest?.name == "eth10g")
        #expect(sensors.hottest?.celsius == 58)
        #expect(sensors.allSatisfy { $0.isEnabled && $0.lastUpdate != nil })
        let mitigation = ThermalMitigation(json: try await box.mitigation.status().body)
        #expect(!mitigation.isOn)
        #expect(TemperatureLevel(sensors: sensors, mitigation: mitigation) == .normal)

        let info = RebootInfo(json: try await box.nmc.rebootInfo().body)
        #expect(info.bootCounter == 33)
        let history = BootRecord.history(in: try await box.nmc.rebootHistory().body)
        #expect(history.map(\.number) == Array(24...33))
        let current = try #require(history.last)
        #expect(current.cause(in: history) == .watchdog)
        #expect(current.shutdownDate == nil, "still running")
        #expect(history[8].cause(in: history) == .restart(by: "pyinternetbox"))
        #expect(history[7].cause(in: history) == .firmwareUpdate)
        #expect(history[1].cause(in: history) == .powerCut)
    }

    @Test("The internet line, the home network and conflicts")
    func network() async throws {
        let box = try Self.box()
        let fibre = FibreLine(json: try await box.sysbus.veip().body)
        #expect(fibre.ponMode == "XGS-PON")
        #expect(fibre.receivedPowerDBm == -17.471)
        #expect(fibre.transmittedPowerDBm == 6.835)
        #expect(fibre.signal == .good)
        #expect(fibre.downstreamMaxKbps == 9_953_280)

        let internet = NetDevStats(json: try await box.sysbus.netDevStats().body)
        #expect(internet.rxBytes == 458_435_616_244)
        #expect(internet.txBytes == 510_054_424_889)
        #expect(internet.rxDropped == 2)
        let bridge = NetDevStats(json: try await box.sysbus.netDevStats(interface: "bridge").body)
        #expect(bridge.txBytes == 415_472_602_261)

        let wan = WANStatus(json: try await box.nmc.wanStatus(details: true).body)
        #expect(wan.isConnected)

        let lan = LANAddress(json: try await box.nmc.lanIP().body)
        #expect(lan.address == "192.168.0.254")
        #expect(lan.dhcpMinAddress == "192.168.0.10")
        #expect(lan.dhcpMaxAddress == "192.168.0.200")
        #expect(lan.dhcpEnabled == true)
        let home = try #require(lan.network)
        #expect(home.contains(IPv4Address("192.168.0.12")!))
        #expect(!home.contains(IPv4Address("10.128.0.12")!))

        #expect(IPConflict.list(in: try await box.nmc.ipConflicts().body).isEmpty)
        #expect(NMCStatus(json: try await box.nmc.status().body).ipv4ConflictDetection == false)

        let leases = StaticLease.list(in: try await box.dhcp.staticLeases().body)
        #expect(!leases.isEmpty)
        #expect(leases.allSatisfy { $0.mac == $0.mac.uppercased() && home.contains(IPv4Address($0.ipAddress)!) })
        #expect(StaticLease.list(in: try await box.dhcp.staticLeases(pool: .guest).body).isEmpty)
    }

    @Test("The guest Wi-Fi, its timer and the Wi-Fi schedule")
    func guest() async throws {
        let box = try Self.box()
        let guest = GuestNetwork(json: try await box.wifi.guest().body)
        #expect(guest.isEnabled)
        #expect(guest.turnsOffAt == nil)
        #expect(guest.network.contains(IPv4Address("10.128.0.12")!))
        #expect(!guest.network.contains(IPv4Address("192.168.0.12")!))
        #expect(GuestNetwork.secondsLeft(in: try await box.wifi.activationTimer().body) == 0)
        #expect(Schedule.single(in: try await box.scheduler.wifiSchedule().body) == nil, "no Wi-Fi schedule")
    }

    @Test("Remote access: the VPN and DynDNS, without their secrets")
    func remoteAccess() async throws {
        let box = try Self.box()
        let server = try #require(WireGuardServer.first(in: try await box.wireguard.serverStatus().body))
        #expect(!server.isEnabled)
        #expect(server.listenPort == 51820)
        #expect(server.subnet == "10.0.1.0/24")
        let clients = WireGuardClient.list(in: try await box.wireguard.clients().body)
        #expect(clients.map(\.alias) == ["Device 43", "Device 44"])
        #expect(clients.allSatisfy { $0.isEnabled && $0.intranetAccess })
        #expect(clients.map(\.privateIPAddress) == ["10.0.1.2", "10.0.1.3"])
        #expect(clients.allSatisfy { $0.publicKey != nil })
        let status = try #require(
            WireGuardClientStatus.first(in: try await box.wireguard.clientStatus(alias: "Device 43").body))
        #expect(!status.isConnected)
        #expect(status.lastConnected == nil)

        let hosts = DynDNSHost.list(in: try await box.dyndns.hosts().body)
        #expect(hosts.map(\.hostname) == ["host1.example.net"])
        #expect(hosts.first?.service == "Swisscom")
        #expect(hosts.first?.isEnabled == true)
        let encoded = String(decoding: try JSONEncoder().encode(hosts), as: UTF8.self)
        #expect(!encoded.contains("password"), "the model doesn't keep the password")
    }

    @Test("DNS servers for devices: the router over IPv4, a server over IPv6")
    func deviceDNS() async throws {
        let box = try Self.box()
        #expect(DeviceDNSServers.list(in: try await box.dns.user().body) == [])
        #expect(DeviceDNSServers.list(in: try await box.dns.userIPv6().body) == ["2001:db8::f"])
    }

    @Test("Port forwarding rules")
    func portForwarding() async throws {
        let box = try Self.box()
        let rules = PortForwardingRule.list(in: try await box.firewall.portForwarding().body)
        #expect(rules.count == 7)
        #expect(rules.first?.id == "internal_toolkit", "sorted by ID")

        let routers = try #require(rules.first)
        #expect(routers.origin == .internal)
        #expect(!routers.isShownOnWebPage)
        #expect(!routers.isEnabled)
        #expect(routers.destinationIPAddress == nil)

        let vpn = try #require(rules.first { $0.id == "webui_wireguard" })
        #expect(vpn.name == "wireguard")
        #expect(vpn.origin == .webUI)
        #expect(vpn.isShownOnWebPage)
        #expect(vpn.isEnabled)
        #expect(vpn.forwardsUDP && !vpn.forwardsTCP)
        #expect(vpn.externalPort == "51820")
        #expect(vpn.internalPort == "51820")
        #expect(vpn.externalPorts == 51820...51820)
        #expect(vpn.destinationIPAddress == "192.168.0.233")
        #expect(vpn.sourcePrefix == nil, "from anywhere")

        let both = try #require(rules.first { $0.id == "webui_syncthing" })
        #expect(both.forwardsTCP && both.forwardsUDP)
        // Only this rule takes the VPN's port.
        #expect(rules.filter { $0.forwards(udpPort: 51820) }.map(\.id) == ["webui_wireguard"])
        #expect(rules.filter { $0.forwards(udpPort: 22000) }.map(\.id) == ["webui_syncthing"])
        #expect(rules.filter { $0.forwards(udpPort: 443) }.isEmpty, "TCP only")
    }

    @Test("The firewall: its levels, UPnP and no DMZ")
    func firewall() async throws {
        let box = try Self.box()
        let firewall = box.firewall
        let levels = FirewallLevels(
            level: try await firewall.level().body, ipv6Level: try await firewall.ipv6Level().body)
        #expect(levels == FirewallLevels(level: "High", ipv6Level: "High"))
        #expect(levels.mode == .strict)
        #expect(levels.otherIPv4Mode == nil)
        #expect(FirewallStatus(json: try await firewall.status().body).isUPnPEnabled == false)
        #expect(DMZHost.list(in: try await firewall.dmz().body).isEmpty)
    }

    @Test("Schedules and time limits, typed")
    func typedSchedules() async throws {
        let box = try Self.box()
        let schedules = Schedule.list(in: try await box.scheduler.completeSchedules(type: "ToD").body)
        let byID = Dictionary(
            uniqueKeysWithValues: schedules.compactMap { schedule in schedule.id.map { ($0, schedule) } })
        #expect(byID.count == 4)
        #expect(byID["02:00:00:00:00:06"]?.isEnabled == false)
        #expect(byID["02:00:00:00:00:06"]?.blocksAllWeek == true)
        #expect(byID["02:00:00:00:00:0C"]?.isBlockingNow == false)
        #expect(byID["02:00:00:00:00:0C"]?.spans.count == 7)
        #expect(byID["02:00:00:00:00:02"]?.isBlockingNow == true)
        #expect(byID["02:00:00:00:00:04"]?.override == .allow)
        #expect(Schedule.list(in: try await box.scheduler.completeSchedules().body).isEmpty, "no Wi-Fi schedules")

        let device = try #require(
            Schedule.single(in: try await box.scheduler.deviceSchedule(mac: "02:00:00:00:00:0C").body))
        #expect(device == byID["02:00:00:00:00:0C"])
        #expect(Schedule.single(in: try await box.scheduler.deviceSchedule(mac: "02:00:00:00:00:14").body) == nil)

        let ids = TimeLimit.ids(in: try await box.mst.get().body)
        #expect(ids.count == 25)
        #expect(ids.contains(try InternetBox.MST.id(mac: "02:00:00:00:00:0C")))
        let limit = TimeLimit(json: try await box.mst.config(id: "02000000000c").body)
        #expect(limit.isEnabled)
        #expect(limit.summary == .everyDay(minutes: 15))
        #expect(limit.mac == "02:00:00:00:00:0C")
        #expect(TimeLimit(json: try await box.mst.config(id: "020000000002").body).summary == .noLimit)
        let use = TimeLimitUse(json: try await box.mst.stats(id: "02000000000c").body)
        #expect(use.leftMinutes == 15)
        #expect(use.consumedMinutes == 0)
        #expect(!use.isUsedUp)
    }

    @Test("The session's user and the lights")
    func userAndLights() async throws {
        let box = try Self.box()
        let user = CurrentUser(json: try await box.httpService.currentUser().body)
        #expect(user.user == "admin")
        #expect(user.groups == ["http", "admin"])
        for light in InternetBox.LED.Light.allCases {
            let status = LightStatus(json: try await box.led.status(light).body)
            #expect(status.brightness == 100)
            #expect(status.color == "PlainWhite")
        }
    }

    @Test("The speed test, idle")
    func speedTest() async throws {
        let status = SpeedTestStatus(json: try await Self.box().speedtest.status().body)
        #expect(status.event == "IDLE")
        #expect(!status.isRunning)
        #expect(status.phase == nil)
    }
}
