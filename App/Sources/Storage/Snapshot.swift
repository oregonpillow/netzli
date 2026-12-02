import Foundation
import InternetBoxKit

/// A value, with when it was read from the router.
struct Cached<Value: Codable & Sendable>: Codable, Sendable {
    var value: Value
    var updated: Date
}

/// What Home and the lists show, kept for each router so the app can show it at once, before the router answers (02 ›
/// The app, *Snapshot cache*). **Without secrets**: Wi-Fi passwords are left out. A snapshot with another version is
/// thrown away: it's only a cache.
struct Snapshot: Codable, Sendable {
    static let currentVersion = 1

    var version = Snapshot.currentVersion
    var serialNumber: String
    var capabilities: Capabilities?
    // Home
    var info: Cached<DeviceInfo>?
    var wan: Cached<WANStatus>?
    var nmcStatus: Cached<NMCStatus>?
    var conflicts: Cached<[IPConflict]>?
    var bootHistory: Cached<[BootRecord]>?
    var sensors: Cached<[TemperatureSensor]>?
    var mitigation: Cached<ThermalMitigation>?
    var memory: Cached<MemoryStatus>?
    var fibre: Cached<FibreLine>?
    // Devices
    var devices: Cached<[DeviceSummary]>?
    var schedules: Cached<[Schedule]>?
    // Wi-Fi
    var wifi: Cached<WiFiSummary>?
    var guest: Cached<GuestNetwork>?
    var guestTimerSeconds: Cached<Int>?
    var wifiSchedule: Cached<Schedule?>?
    // Remote access
    var vpnServer: Cached<WireGuardServer>?
    var vpnClients: Cached<[WireGuardClient]>?

    init(serialNumber: String) {
        self.serialNumber = serialNumber
    }

    /// The snapshot as it's written: without Wi-Fi passwords, and without the VPN devices' public keys, which only a
    /// fresh read compares (`VPNConfigurations.prune`).
    var withoutSecrets: Snapshot {
        var copy = self
        if var wifi = copy.wifi {
            for index in wifi.value.networks.indices { wifi.value.networks[index].password = nil }
            copy.wifi = wifi
        }
        if var clients = copy.vpnClients {
            for index in clients.value.indices { clients.value[index].publicKey = nil }
            copy.vpnClients = clients
        }
        return copy
    }
}
