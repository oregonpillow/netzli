import Foundation
import InternetBoxKit

/// The alerts (06 › Alerts), each off until turned on in Settings › Alerts.
enum AlertKind: String, CaseIterable, Codable, Sendable {
    case newDevice
    case restarted
    case ipConflict
    case publicAddress
}

/// Something an alert tells (06 › Alerts).
enum AlertEvent: Hashable, Sendable {
    /// A device the app hasn't seen on this router before: its name, and the network it's on.
    case newDevice(mac: String, name: String, link: String?)
    /// The router started again: when, why, and the version it runs now after a firmware update.
    case restarted(at: Date?, cause: BootRecord.Cause, firmware: String?)
    /// Devices use the same IP address: their names, or their MAC addresses.
    case ipConflict(address: String, devices: [String])
    /// The router's public IPv4 address changed, and whether the router's VPN is on.
    case publicAddressChanged(vpnOn: Bool)
}

/// What the router says now, for the alerts: only what the alerts that are on need (06 › Alerts, *How it works*).
struct AlertReading: Sendable {
    var date: Date
    var devices: [DeviceSummary]?
    /// `DeviceInfo:get`'s `SoftwareVersion`.
    var firmware: String?
    var bootCounter: Int64?
    /// Read only when the boot counter changed.
    var bootHistory: [BootRecord]?
    var conflicts: [IPConflict]?
    var wan: WANStatus?
    /// Whether the router's VPN is on: read only when the public address changed.
    var vpnOn: Bool?

    init(date: Date = .now) {
        self.date = date
    }

    /// Reads what the alerts in `kinds` need, and after a change what its alert says: the boot history after a
    /// restart, the VPN's state after a new public address, and the devices' names for a new IP address conflict.
    /// A function the router doesn't have is left out; any other failure fails the reading.
    ///
    /// - Parameter known: the router's profile, with what the app knew before.
    static func read(
        _ box: InternetBox, known: RouterProfile, kinds: Set<AlertKind>, now: Date = .now
    ) async throws -> AlertReading {
        async let devices = optional(kinds.contains(.newDevice)) { try await box.devices.summary() }
        async let info = optional(kinds.contains(.restarted)) { DeviceInfo(json: try await box.devices.info().body) }
        async let reboot = optional(kinds.contains(.restarted)) {
            RebootInfo(json: try await box.nmc.rebootInfo().body)
        }
        async let conflicts = optional(kinds.contains(.ipConflict)) {
            IPConflict.list(in: try await box.nmc.ipConflicts().body)
        }
        async let wan = optional(kinds.contains(.publicAddress)) {
            WANStatus(json: try await box.nmc.wanStatus(details: true).body)
        }
        var reading = AlertReading(date: now)
        reading.devices = try await devices
        reading.firmware = try await info?.softwareVersion
        reading.bootCounter = try await reboot?.bootCounter
        reading.conflicts = try await conflicts
        reading.wan = try await wan
        if let counter = reading.bootCounter, let before = known.bootCounter, counter != before {
            reading.bootHistory = try await optional(true) {
                BootRecord.history(in: try await box.nmc.rebootHistory().body)
            }
        }
        if let address = reading.wan?.publicIPv4, let before = known.publicIPv4, address != before {
            reading.vpnOn = try await optional(true) {
                WireGuardServer.first(in: try await box.wireguard.serverStatus().body)?.isEnabled ?? false
            }
        }
        let knownConflicts = Set(known.conflicts ?? [])
        if reading.devices == nil, reading.conflicts?.contains(where: { !knownConflicts.contains($0.address) }) == true
        {
            reading.devices = try await optional(true) { try await box.devices.summary() }
        }
        return reading
    }

    /// `read` when `needed`; nil when it isn't, or when the router doesn't have the function.
    private static func optional<Value: Sendable>(
        _ needed: Bool, _ read: @Sendable () async throws -> Value
    ) async throws -> Value? {
        guard needed else { return nil }
        do {
            return try await read()
        } catch RouterError.notAvailable, RouterError.notPermitted {
            return nil
        }
    }

    /// Keeps what was read in the router's snapshot cache, so the app shows it at once (06 › RouterAccess).
    func add(to snapshot: inout Snapshot) {
        if let devices { snapshot.devices = Cached(value: devices, updated: date) }
        if let conflicts { snapshot.conflicts = Cached(value: conflicts, updated: date) }
        if let bootHistory { snapshot.bootHistory = Cached(value: bootHistory, updated: date) }
        if let wan { snapshot.wan = Cached(value: wan, updated: date) }
    }
}

/// The comparison behind the alerts (06 › Alerts): what the router says now, against what the app knew about it, kept
/// with the router's profile. Background refresh runs it to send alerts; the app runs it after each refresh too, so
/// what it has shown isn't announced later.
enum AlertCheck {
    /// The reason the app and the actions give the router when they restart it (`nmc.reboot`): such a restart isn't
    /// announced, as it was asked for from an iPhone with Netzli.
    static let ownRestart = "Netzli"

    /// Notes in `profile` what `reading` has, and returns what the alerts in `kinds` tell about it. What the app
    /// didn't know before isn't a change: e.g. the first device list of a router, or the first public address.
    static func compare(
        _ reading: AlertReading, with profile: inout RouterProfile, kinds: Set<AlertKind>
    ) -> [AlertEvent] {
        var events: [AlertEvent] = []
        if let devices = reading.devices {
            let before = profile.seenDevices
            let firstList = before.isEmpty && profile.deviceListShown == nil
            NewDevices.record(devices.compactMap(\.mac), in: &profile, now: reading.date)
            if kinds.contains(.newDevice), !firstList {
                var announced = Set<String>()
                for device in devices {
                    guard let mac = device.mac, before[mac] == nil, announced.insert(mac).inserted else { continue }
                    events.append(.newDevice(mac: mac, name: DeviceRow.name(device), link: Words.link(of: device)))
                }
            }
        }
        if let counter = reading.bootCounter {
            if let before = profile.bootCounter, counter != before, kinds.contains(.restarted),
                let event = restart(counter: counter, reading: reading, firmwareBefore: profile.firmware)
            {
                events.append(event)
            }
            profile.bootCounter = counter
        }
        if let firmware = reading.firmware { profile.firmware = firmware }
        if let conflicts = reading.conflicts {
            let before = Set(profile.conflicts ?? [])
            if kinds.contains(.ipConflict) {
                let names = Dictionary(
                    (reading.devices ?? []).compactMap { device in device.mac.map { ($0.uppercased(), device) } },
                    uniquingKeysWith: { first, _ in first })
                for conflict in conflicts where !before.contains(conflict.address) {
                    let devices = conflict.devices.map { mac in names[mac.uppercased()].map(DeviceRow.name) ?? mac }
                    events.append(.ipConflict(address: conflict.address, devices: devices))
                }
            }
            profile.conflicts = conflicts.map(\.address)
        }
        if let address = reading.wan?.publicIPv4 {
            if let before = profile.publicIPv4, address != before, kinds.contains(.publicAddress) {
                events.append(.publicAddressChanged(vpnOn: reading.vpnOn ?? false))
            }
            profile.publicIPv4 = address
        }
        return events
    }

    /// The restart that brought the boot counter to `counter`, unless Netzli asked for it. A firmware version other
    /// than the one known means an update too, should the history not say so.
    private static func restart(counter: Int64, reading: AlertReading, firmwareBefore: String?) -> AlertEvent? {
        let history = reading.bootHistory ?? []
        let start = history.last { Int64($0.number) == counter } ?? history.last
        var cause = start?.cause(in: history) ?? .unknown
        if case .restart(let by?) = cause, by.caseInsensitiveCompare(ownRestart) == .orderedSame { return nil }
        let updated = reading.firmware.flatMap { now in firmwareBefore.flatMap { now != $0 ? now : nil } }
        if updated != nil { cause = .firmwareUpdate }
        return .restarted(
            at: start?.bootDate, cause: cause, firmware: cause == .firmwareUpdate ? reading.firmware : nil)
    }
}

extension WANStatus {
    /// The router's public IPv4 address while the internet works; nil without one, e.g. while the line is down.
    var publicIPv4: String? {
        guard isConnected, let text = ipAddress, let address = IPv4Address(text), address.value != 0 else {
            return nil
        }
        return address.description
    }
}
