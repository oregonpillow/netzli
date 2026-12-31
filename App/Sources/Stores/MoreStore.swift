import Foundation
import InternetBoxKit

/// The screens in More (01 › More): read when they open, except the VPN, which the snapshot keeps.
@MainActor
@Observable
final class MoreStore {
    @ObservationIgnored weak var router: RouterStore?

    /// The internet interface's counters since the router started.
    var traffic = Loaded<NetDevStats>()
    var lan = Loaded<LANAddress>()
    var rebootInfo = Loaded<RebootInfo>()
    var statusLight = Loaded<LightStatus>()
    var wifiLight = Loaded<LightStatus>()
    var vpnServer: Loaded<WireGuardServer>
    var vpnClients: Loaded<[WireGuardClient]>
    /// Each VPN device's connection, by its name.
    var vpnStatus: [String: WireGuardClientStatus] = [:]
    var dynDNS = Loaded<[DynDNSHost]>()
    /// The configurations of the VPN devices that this iPhone added (07 › P3.8).
    let vpnConfigurations: VPNConfigurations
    /// (A) Security (01 › Security (A)): the firewall's levels, which make its mode, and UPnP.
    var firewallLevels = Loaded<FirewallLevels>()
    var firewallStatus = Loaded<FirewallStatus>()
    /// Every port forwarding rule, the router's own too. Remote access reads them for the VPN's port, also without
    /// Advanced mode (01 › Remote access); Security shows those of the router's web page (`shownRules`).
    var portForwarding = Loaded<[PortForwardingRule]>()
    /// The DMZ hosts: the router's web page sets one at most.
    var dmz = Loaded<[DMZHost]>()
    /// (A) The DNS servers the router gives devices (01 › Network): none for the router itself.
    var deviceDNS = Loaded<[String]>()
    var deviceDNSIPv6 = Loaded<[String]>()

    init(snapshot: Snapshot?, vpnConfigurations: VPNConfigurations) {
        vpnServer = Loaded(snapshot?.vpnServer)
        vpnClients = Loaded(snapshot?.vpnClients)
        self.vpnConfigurations = vpnConfigurations
    }

    /// More › Internet: the connection, the fibre line and the traffic since the router started.
    func loadInternet() async {
        guard let router else { return }
        traffic.start()
        let interface = router.capabilities?.line.interface ?? "veip0"
        async let traffic = router.read("sysbus.net_dev_stats") {
            NetDevStats(json: try await $0.sysbus.netDevStats(interface: interface).body)
        }
        async let wan = router.read("nmc.wan_status") {
            WANStatus(json: try await $0.nmc.wanStatus(details: true).body)
        }
        async let status = router.read("nmc.status") { NMCStatus(json: try await $0.nmc.status().body) }
        async let fibre = router.read("sysbus.veip") { FibreLine(json: try await $0.sysbus.veip().body) }
        let results = await (traffic, wan, status, fibre)
        self.traffic.apply(results.0)
        router.wan.apply(results.1)
        router.nmcStatus.apply(results.2)
        if router.capabilities?.line.kind ?? .fibre == .fibre { router.fibre.apply(results.3) }
    }

    /// The DynDNS host names, e.g. again when the app comes back from My Swisscom, where they're set up.
    func loadDynDNS() async {
        guard let router else { return }
        dynDNS.apply(await router.read("dyndns.hosts") { DynDNSHost.list(in: try await $0.dyndns.hosts().body) })
    }

    /// More › Remote access: the VPN server, its devices and their connections, the DynDNS names, and the port
    /// forwarding rules, which mustn't take the VPN's port (01 › Remote access). The VPN devices' configurations that
    /// no longer work are deleted then (`VPNConfigurations.prune`).
    func loadRemoteAccess() async {
        guard let router else { return }
        vpnServer.start()
        vpnClients.start()
        vpnConfigurations.reload()
        let keptCount = vpnConfigurations.keptCount
        async let server = Self.readVPNServer(router)
        async let clients = router.read("wireguard.clients") {
            WireGuardClient.list(in: try await $0.wireguard.clients().body)
        }
        async let hosts: Void = loadDynDNS()
        async let rules: Void = loadPortForwarding()
        let results = await (server, clients, hosts, rules)
        vpnServer.apply(results.0)
        vpnClients.apply(results.1)
        if let clients = results.1.value { vpnConfigurations.prune(keeping: clients, keptBefore: keptCount) }
        let names = (results.1.value ?? []).map(\.alias)
        var status: [String: WireGuardClientStatus] = [:]
        await withTaskGroup(of: (String, WireGuardClientStatus?).self) { group in
            for name in names {
                group.addTask {
                    let outcome = await router.read("wireguard.client_status") {
                        WireGuardClientStatus.first(in: try await $0.wireguard.clientStatus(alias: name).body)
                    }
                    return (name, outcome.value ?? nil)
                }
            }
            for await (name, found) in group { status[name] = found }
        }
        vpnStatus = status
    }

    /// The VPN server alone, e.g. for whether a port forwarding rule may take its port.
    func loadVPNServer() async {
        guard let router else { return }
        vpnServer.start()
        vpnServer.apply(await Self.readVPNServer(router))
    }

    private static func readVPNServer(_ router: RouterStore) async -> ReadOutcome<WireGuardServer> {
        await router.read("wireguard.server_status") {
            guard let server = WireGuardServer.first(in: try await $0.wireguard.serverStatus().body) else {
                throw RouterError.notAvailable("No VPN server.")
            }
            return server
        }
    }

    /// The VPN's UDP port, 51820 on an Internet Box 4.
    var vpnPort: Int { vpnServer.value?.listenPort ?? 51_820 }

    /// The rules the router's web page shows, which may take the VPN's port while they're on (08 › H23): the
    /// switches turn them off first (01 › Remote access).
    var rulesTakingVPNPort: [PortForwardingRule] {
        shownRules.filter { $0.forwards(udpPort: vpnPort) }
    }

    /// Whether a rule that's on would take the VPN's port while the VPN is on: it's turned off first then.
    func takesVPNPort(_ ports: ClosedRange<Int>?, protocol portProtocol: InternetBox.Firewall.PortProtocol) -> Bool {
        vpnServer.value?.isEnabled == true && portProtocol != .tcp && ports?.contains(vpnPort) == true
    }

    // MARK: - Security (A)

    /// (A) More › Security: the firewall's mode, UPnP, the port forwarding rules and the DMZ; the VPN, whose port a
    /// rule mustn't take while it's on; and the fixed IP addresses, which tell the rules' devices.
    func loadSecurity() async {
        guard let router else { return }
        async let levels: Void = loadFirewallLevels()
        async let status: Void = loadFirewallStatus()
        async let rules: Void = loadPortForwarding()
        async let dmz: Void = loadDMZ()
        async let server: Void = loadVPNServer()
        async let leases: Void = router.devices.loadFixedAddresses()
        _ = await (levels, status, rules, dmz, server, leases)
    }

    /// The IPv4 and the IPv6 level, which make the firewall's mode, as one read.
    func loadFirewallLevels() async {
        guard let router else { return }
        firewallLevels.start()
        firewallLevels.apply(
            await router.read("firewall.level") { box in
                async let level = box.firewall.level()
                async let ipv6Level = box.firewall.ipv6Level()
                return FirewallLevels(level: try await level.body, ipv6Level: try await ipv6Level.body)
            })
    }

    /// The firewall's state, with UPnP.
    func loadFirewallStatus() async {
        guard let router else { return }
        firewallStatus.start()
        firewallStatus.apply(
            await router.read("firewall.status") { FirewallStatus(json: try await $0.firewall.status().body) })
    }

    func loadPortForwarding() async {
        guard let router else { return }
        portForwarding.start()
        portForwarding.apply(
            await router.read("firewall.port_forwarding") {
                PortForwardingRule.list(in: try await $0.firewall.portForwarding().body)
            })
    }

    func loadDMZ() async {
        guard let router else { return }
        dmz.start()
        dmz.apply(await router.read("firewall.dmz") { DMZHost.list(in: try await $0.firewall.dmz().body) })
    }

    /// Home's alerts for Advanced mode: the DMZ and UPnP (01 › Home).
    func loadHomeAlerts() async {
        async let dmz: Void = loadDMZ()
        async let status: Void = loadFirewallStatus()
        _ = await (dmz, status)
    }

    /// The rules that Security shows, as the router's web page does: made there or by an app, or opened by a device
    /// itself with UPnP; by their first external port, as there.
    var shownRules: [PortForwardingRule] { Self.shown(portForwarding.value ?? []) }

    nonisolated static func shown(_ rules: [PortForwardingRule]) -> [PortForwardingRule] {
        rules.filter(\.isShownOnWebPage).sorted { a, b in
            (a.externalPorts?.lowerBound ?? .max, a.name, a.id) < (b.externalPorts?.lowerBound ?? .max, b.name, b.id)
        }
    }

    /// The device that gets every connection from the internet that no rule forwards, if one does.
    var exposedHost: DMZHost? {
        dmz.value?.first { $0.isEnabled && $0.destinationIPAddress != nil }
    }

    /// More › Network: the router's address, the range it gives out, and the fixed addresses.
    func loadNetwork() async {
        guard let router else { return }
        async let lan: Void = loadLAN()
        async let leases: Void = router.devices.loadFixedAddresses()
        _ = await (lan, leases)
    }

    /// (A) The DNS servers the router gives devices, for IPv4 and IPv6.
    func loadDeviceDNS() async {
        guard let router else { return }
        deviceDNS.start()
        deviceDNSIPv6.start()
        async let ipv4 = router.read("dns.user") { DeviceDNSServers.list(in: try await $0.dns.user().body) }
        async let ipv6 = router.read("dns.user_ipv6") { DeviceDNSServers.list(in: try await $0.dns.userIPv6().body) }
        let results = await (ipv4, ipv6)
        deviceDNS.apply(results.0)
        deviceDNSIPv6.apply(results.1)
    }

    /// The servers for an IP version.
    func deviceDNS(_ version: InternetBox.DNS.Version) -> Loaded<[String]> {
        version == .ipv4 ? deviceDNS : deviceDNSIPv6
    }

    /// The router's address on the home network and the range it gives out, e.g. to check a fixed IP address against.
    func loadLAN() async {
        guard let router else { return }
        lan.start()
        lan.apply(await router.read("nmc.lan_ip") { LANAddress(json: try await $0.nmc.lanIP().body) })
    }

    /// More › Router: model, firmware, starts, lights and temperatures.
    func loadRouter() async {
        guard let router else { return }
        rebootInfo.start()
        async let info = router.read("devices.info") { DeviceInfo(json: try await $0.devices.info().body) }
        async let reboot = router.read("nmc.reboot_info") { RebootInfo(json: try await $0.nmc.rebootInfo().body) }
        async let history = router.read("nmc.reboot_history") {
            BootRecord.history(in: try await $0.nmc.rebootHistory().body)
        }
        async let lights: Void = loadLights()
        async let sensors = router.read("temperature.sensor") {
            TemperatureSensor.list(in: try await $0.temperature.sensor().body)
        }
        async let memory = router.read("devices.memory_status") {
            MemoryStatus(json: try await $0.devices.memoryStatus().body)
        }
        let results = await (info, reboot, history, sensors, memory, lights)
        router.info.apply(results.0)
        rebootInfo.apply(results.1)
        router.bootHistory.apply(results.2)
        router.sensors.apply(results.3)
        router.memory.apply(results.4)
    }

    /// The status and Wi-Fi lights' brightness.
    func loadLights() async {
        guard let router else { return }
        async let status = router.read("led.status") { LightStatus(json: try await $0.led.status(.status).body) }
        async let wireless = router.read("led.status") { LightStatus(json: try await $0.led.status(.wireless).body) }
        let results = await (status, wireless)
        statusLight.apply(results.0)
        wifiLight.apply(results.1)
    }

    func addToSnapshot(_ snapshot: inout Snapshot) {
        snapshot.vpnServer = vpnServer.cached
        snapshot.vpnClients = vpnClients.cached
        snapshot.portForwarding = portForwarding.cached
    }
}
