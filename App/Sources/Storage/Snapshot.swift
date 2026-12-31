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
    /// Every port forwarding rule, from Remote access or Security, for Shortcuts' pickers (06 › Entities).
    var portForwarding: Cached<[PortForwardingRule]>?

    init(serialNumber: String) {
        self.serialNumber = serialNumber
    }

    /// This snapshot, with the values that `other` read later: a job outside the screens, e.g. an action in Shortcuts,
    /// saves what it read or changed (06 › RouterAccess), and the screens may not have read it since.
    func keepingNewer(from other: Snapshot?) -> Snapshot {
        guard let other, other.serialNumber == serialNumber else { return self }
        var merged = self
        merged.capabilities = capabilities ?? other.capabilities
        merged.keepNewer(\.info, from: other)
        merged.keepNewer(\.wan, from: other)
        merged.keepNewer(\.nmcStatus, from: other)
        merged.keepNewer(\.conflicts, from: other)
        merged.keepNewer(\.bootHistory, from: other)
        merged.keepNewer(\.sensors, from: other)
        merged.keepNewer(\.mitigation, from: other)
        merged.keepNewer(\.memory, from: other)
        merged.keepNewer(\.fibre, from: other)
        merged.keepNewer(\.devices, from: other)
        merged.keepNewer(\.schedules, from: other)
        merged.keepNewer(\.wifi, from: other)
        merged.keepNewer(\.guest, from: other)
        merged.keepNewer(\.guestTimerSeconds, from: other)
        merged.keepNewer(\.wifiSchedule, from: other)
        merged.keepNewer(\.vpnServer, from: other)
        merged.keepNewer(\.vpnClients, from: other)
        merged.keepNewer(\.portForwarding, from: other)
        return merged
    }

    private mutating func keepNewer<Value>(_ value: WritableKeyPath<Snapshot, Cached<Value>?>, from other: Snapshot) {
        guard let theirs = other[keyPath: value] else { return }
        if let ours = self[keyPath: value], ours.updated >= theirs.updated { return }
        self[keyPath: value] = theirs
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
