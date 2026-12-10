import Foundation

/// The router's times: ISO 8601 in UTC, e.g. "2026-11-22T16:56:09Z". "0001-01-01T00:00:00Z" means never (03 › Quirks
/// to keep).
public enum RouterDate {
    /// The date, or nil for never, an empty text or anything that isn't a date.
    public static func parse(_ text: String?) -> Date? {
        guard let text, !text.isEmpty, !text.hasPrefix("0001-") else { return nil }
        return try? Date(text, strategy: .iso8601)
    }
}

/// The router's memory, from `devices.memoryStatus()`, in KiB (the router's "kB").
public struct MemoryStatus: Sendable, Hashable, Codable {
    public var totalKB: Int64?
    public var freeKB: Int64?
    public var cachedKB: Int64?
    public var bufferedKB: Int64?

    public init(json: JSONValue) {
        totalKB = json["Total"]?.intValue
        freeKB = json["Free"]?.intValue
        cachedKB = json["Cached"]?.intValue
        bufferedKB = json["Buffered"]?.intValue
    }

    /// The share in use, 0 to 1. Cached and buffered memory count as free, as the system gives it back when it needs
    /// it (like Linux's "used"; the same rule for the sysinfo event, 04).
    public var usedFraction: Double? {
        guard let total = totalKB, total > 0, let free = freeKB else { return nil }
        let used = total - free - (cachedKB ?? 0) - (bufferedKB ?? 0)
        return min(1, max(0, Double(used) / Double(total)))
    }
}

/// A temperature sensor, from `temperature.sensor()`, e.g. "cpu", "wl0" or "eth10g".
public struct TemperatureSensor: Sendable, Hashable, Codable {
    public var name: String
    /// nil without a reading: an Internet Box 5 Pro's sensor of a radio that's off reads -274 °C, below absolute zero.
    public var celsius: Double?
    public var isEnabled: Bool
    /// e.g. "Enabled".
    public var status: String?
    public var lastUpdate: Date?

    public init(name: String, json: JSONValue) {
        self.name = name
        celsius = json["Value"]?.doubleValue.flatMap { $0 < -273.15 ? nil : $0 }
        isEnabled = json["Enable"]?.boolValue ?? true
        status = json["Status"]?.stringValue
        lastUpdate = RouterDate.parse(json["LastUpdate"]?.stringValue)
    }

    /// The sensors of an answer's body, by name.
    public static func list(in body: JSONValue) -> [TemperatureSensor] {
        (body.objectValue ?? [:]).keys.sorted().compactMap { name in
            guard let sensor = body[name], sensor.objectValue != nil else { return nil }
            return TemperatureSensor(name: name, json: sensor)
        }
    }
}

/// Thermal mitigation, from `mitigation.status()`: the router slows itself down while it's too hot.
public struct ThermalMitigation: Sendable, Hashable, Codable {
    /// While the router isn't too hot, "Disabled" on an Internet Box 4 and "Monitoring" on an Internet Box 5 Pro;
    /// "Mitigation" while it slows itself down.
    public var status: String?

    public init(json: JSONValue) {
        status = json["Status"]?.stringValue
    }

    /// Whether it's on: its status is "Mitigation", as the router's web page reads it (08 › Q7).
    public var isOn: Bool { status == "Mitigation" }
}

/// How warm the router is, in a word (08 › Q7).
public enum TemperatureLevel: String, Sendable, Hashable, Codable {
    case normal
    /// Thermal mitigation is on, or a sensor is above 85 °C.
    case hot

    public static let hotAbove = 85.0

    public init(sensors: [TemperatureSensor], mitigation: ThermalMitigation?) {
        let hottest = sensors.filter(\.isEnabled).compactMap(\.celsius).max() ?? 0
        self = (mitigation?.isOn ?? false) || hottest > Self.hotAbove ? .hot : .normal
    }
}

extension [TemperatureSensor] {
    /// The highest temperature of the sensors that are on.
    public var hottest: TemperatureSensor? {
        filter { $0.isEnabled && $0.celsius != nil }.max { ($0.celsius ?? 0) < ($1.celsius ?? 0) }
    }
}

/// How often the router has started, from `nmc.rebootInfo()`.
public struct RebootInfo: Sendable, Hashable, Codable {
    /// Every start, numbered like the boot history.
    public var bootCounter: Int64?
    public var watchdogRebootCounter: Int64?
    public var rebootSinceLastUpgrade: Int64?

    public init(json: JSONValue) {
        bootCounter = json["BootCounter"]?.intValue
        watchdogRebootCounter = json["WatchdogRebootCounter"]?.intValue
        rebootSinceLastUpgrade = json["RebootSinceLastUpgrade"]?.intValue
    }
}

/// One start of the router, from `nmc.rebootHistory()`: when and why it started, and shut down before.
public struct BootRecord: Sendable, Hashable, Codable {
    /// Why the router started.
    public enum Reason: Sendable, Hashable, Codable {
        /// "POR": switched on, also after a power cut.
        case powerOn
        /// "NMC": a restart from the app, the web interface or pyinternetbox.
        case restart
        /// "Watchdog": the router restarted itself, e.g. after a firmware upgrade or a problem.
        case watchdog
        case other(String)

        public init(_ text: String) {
            switch text.uppercased() {
            case "POR": self = .powerOn
            case "NMC": self = .restart
            case "WATCHDOG": self = .watchdog
            default: self = .other(text)
            }
        }
    }

    /// The start's number, like `RebootInfo.bootCounter`: the highest is the current one.
    public var number: Int
    public var bootDate: Date?
    public var bootReason: Reason?
    /// nil when no shutdown was recorded: the router lost power, or it's still running.
    public var shutdownDate: Date?
    /// The reason given to `nmc.reboot()`, e.g. "Netzli", or "Upgrade" for a firmware upgrade.
    public var shutdownReason: String?

    public init(number: Int, json: JSONValue) {
        self.number = number
        bootDate = RouterDate.parse(json["BootDate"]?.stringValue)
        bootReason = json["BootReason"]?.stringValue.flatMap { $0.isEmpty ? nil : Reason($0) }
        shutdownDate = RouterDate.parse(json["ShutdownDate"]?.stringValue)
        shutdownReason = json["ShutdownReason"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The starts of an answer's body, oldest first.
    public static func history(in body: JSONValue) -> [BootRecord] {
        (body.objectValue ?? [:]).compactMap { key, value in
            Int(key).map { BootRecord(number: $0, json: value) }
        }.sorted { $0.number < $1.number }
    }

    /// Why the router started, from this start's reason and the shutdown recorded in the start before it.
    public enum Cause: Sendable, Hashable, Codable {
        /// Switched on, also after a power cut.
        case powerCut
        /// Restarted, with the reason given, e.g. "Netzli", "WebUI" or "pyinternetbox", if it was recorded.
        case restart(by: String?)
        /// After a firmware update ("Upgrade").
        case firmwareUpdate
        /// The router restarted itself.
        case watchdog
        case unknown
    }

    /// Why this start happened. `history` is the whole boot history: the start before this one has the shutdown's
    /// reason.
    public func cause(in history: [BootRecord]) -> Cause {
        let previous = history.last { $0.number < number }
        if previous?.shutdownReason?.caseInsensitiveCompare("Upgrade") == .orderedSame { return .firmwareUpdate }
        switch bootReason {
        case .powerOn: return .powerCut
        case .restart: return .restart(by: previous?.shutdownReason)
        case .watchdog: return .watchdog
        case .other, nil: return .unknown
        }
    }
}
