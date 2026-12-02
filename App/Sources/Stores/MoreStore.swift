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

    /// More › Remote access: the VPN server, its devices and their connections, and the DynDNS names. The VPN devices'
    /// configurations that no longer work are deleted then (`VPNConfigurations.prune`).
    func loadRemoteAccess() async {
        guard let router else { return }
        vpnServer.start()
        vpnClients.start()
        vpnConfigurations.reload()
        let keptCount = vpnConfigurations.keptCount
        async let server = router.read("wireguard.server_status") {
            guard let server = WireGuardServer.first(in: try await $0.wireguard.serverStatus().body) else {
                throw RouterError.notAvailable("No VPN server.")
            }
            return server
        }
        async let clients = router.read("wireguard.clients") {
            WireGuardClient.list(in: try await $0.wireguard.clients().body)
        }
        async let hosts = router.read("dyndns.hosts") { DynDNSHost.list(in: try await $0.dyndns.hosts().body) }
        let results = await (server, clients, hosts)
        vpnServer.apply(results.0)
        vpnClients.apply(results.1)
        dynDNS.apply(results.2)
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

    /// More › Network: the router's address, the range it gives out, and the fixed addresses.
    func loadNetwork() async {
        guard let router else { return }
        async let lan: Void = loadLAN()
        async let leases: Void = router.devices.loadFixedAddresses()
        _ = await (lan, leases)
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
    }
}
