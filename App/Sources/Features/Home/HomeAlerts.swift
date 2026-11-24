import Foundation
import InternetBoxKit

/// Home's alerts (01 › Home, *Alerts*), most important first: IP address conflicts, a restart in the last day, Wi-Fi
/// off by its schedule, devices blocked now by their schedule, a weak fibre signal.
struct HomeAlert: Identifiable, Equatable {
    enum Kind: Equatable {
        /// Devices that use the same IP address: their list, searched for the address.
        case conflict(address: String)
        case restarted
        case wifiOff
        case blocked
        case weakFibre
    }

    var kind: Kind
    var title: String
    var detail: String?
    var symbol: String
    var level: StatusLevel

    var id: String {
        switch kind {
        case .conflict(let address): "conflict-\(address)"
        case .restarted: "restarted"
        case .wifiOff: "wifiOff"
        case .blocked: "blocked"
        case .weakFibre: "weakFibre"
        }
    }
}

extension HomeAlert {
    /// The router counts as restarted for a day after it started (01 › Home).
    static let restartShownFor: TimeInterval = 86_400

    struct Facts {
        var conflicts: [IPConflict] = []
        var conflictDetection: Bool?
        /// How long the router has been running.
        var uptime: TimeInterval?
        var bootHistory: [BootRecord] = []
        var wifiOffUntil: Date??
        var devices: [DeviceSummary] = []
        var blocked: Set<String> = []
        var fibre: FibreLine?
    }

    static func list(_ facts: Facts, now: Date = .now) -> [HomeAlert] {
        var alerts: [HomeAlert] = []
        let names = Dictionary(
            facts.devices.compactMap { device in device.mac.map { ($0, device.name ?? $0) } },
            uniquingKeysWith: { a, _ in a })
        // The web interface shows conflicts only while the router looks for them; a missing setting counts as on.
        if facts.conflictDetection != false {
            for conflict in facts.conflicts {
                let devices = conflict.devices.map { names[$0.uppercased()] ?? $0 }
                alerts.append(
                    HomeAlert(
                        kind: .conflict(address: conflict.address),
                        title: String(localized: "Devices use the same IP address"),
                        detail: devices.isEmpty
                            ? conflict.address
                            : String(localized: "\(devices.formatted(.list(type: .and))) use \(conflict.address)."),
                        symbol: "exclamationmark.triangle.fill", level: .attention))
            }
        }
        if let uptime = facts.uptime, uptime < restartShownFor {
            let started = now.addingTimeInterval(-uptime)
            let current = facts.bootHistory.last
            alerts.append(
                HomeAlert(
                    kind: .restarted, title: String(localized: "The router restarted \(Words.ago(started, now: now))"),
                    detail: current.flatMap { Words.cause($0.cause(in: facts.bootHistory)) },
                    symbol: "arrow.clockwise.circle.fill", level: .info))
        }
        if let off = facts.wifiOffUntil {
            alerts.append(
                HomeAlert(
                    kind: .wifiOff,
                    title: off.map { String(localized: "Wi-Fi is off until \(Words.dayAndTime($0, now: now))") }
                        ?? String(localized: "Wi-Fi is off"),
                    detail: String(localized: "By its schedule"), symbol: "wifi.slash", level: .info))
        }
        let blocked = facts.devices.filter { $0.mac.map(facts.blocked.contains) ?? false }
        if !blocked.isEmpty {
            alerts.append(
                HomeAlert(
                    kind: .blocked,
                    title: Words.inflected("^[\(blocked.count) device](inflect: true) blocked now"),
                    detail: blocked.compactMap(\.name).formatted(.list(type: .and)),
                    symbol: "hand.raised.fill", level: .info))
        }
        if let fibre = facts.fibre, fibre.signal == .weak, let power = fibre.receivedPowerDBm {
            alerts.append(
                HomeAlert(
                    kind: .weakFibre, title: String(localized: "The fibre signal is weak"),
                    detail: String(
                        localized:
                            "The router receives \(Words.dBm(power)). Check that the fibre cable isn't bent or loose."),
                    symbol: "exclamationmark.triangle.fill", level: .attention))
        }
        return alerts
    }
}

extension RouterStore {
    /// How long the router has been running: what it said, counted on since.
    func uptime(at now: Date = .now) -> TimeInterval? {
        guard let upTime = info.value?.upTime, let updated = info.updated else { return nil }
        return TimeInterval(upTime) + max(0, now.timeIntervalSince(updated))
    }

    /// Home's alerts now.
    func alerts(now: Date = .now) -> [HomeAlert] {
        let off = wifi.offBySchedule(now: now)
        var facts = HomeAlert.Facts()
        facts.conflicts = conflicts.value ?? []
        facts.conflictDetection = nmcStatus.value?.ipv4ConflictDetection
        facts.uptime = uptime(at: now)
        facts.bootHistory = bootHistory.value ?? []
        facts.wifiOffUntil = off.off ? .some(off.until) : .none
        facts.devices = devices.all
        facts.blocked = devices.blocked
        facts.fibre = fibre.value
        return HomeAlert.list(facts, now: now)
    }
}
