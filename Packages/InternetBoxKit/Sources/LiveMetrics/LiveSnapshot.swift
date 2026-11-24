import Foundation
import InternetBoxKit

/// Everything the engine has gathered, for the screens (04 › The engine). Series keep 30 minutes, also after their
/// topic's last subscriber left, so coming back shows them at once.
public struct LiveSnapshot: Sendable {
    /// When it last changed.
    public var date: Date?
    public var pace: LivePace = .normal
    /// The router's access points, from its capabilities: main or guest, and their bands.
    public var accessPoints: [WiFiAccessPointInfo] = []

    /// S1 and S2.
    public var internet = Series<Counters>()
    /// S3 by access point, e.g. "wl0", and S4 as "bridge".
    public var interfaces: [String: Series<Counters>] = [:]
    /// S7: the devices on the main access points, by MAC address.
    public var stations: [String: Station] = [:]
    /// The devices a screen watches (`LiveTopic.device`), by MAC address.
    public var devices: [String: Device] = [:]
    /// S5 and S14, by port name, e.g. "ETH3".
    public var ports: [String: Port] = [:]

    /// S8: the router's newest load and memory, every 5 s.
    public var systemInfo: SystemInfo?
    /// S8: how busy the processor is, every 2 minutes (08 › H6).
    public var cpu: CPUUsage?
    /// The load average over 1 minute.
    public var load = Series<Double>()
    /// The share of memory in use, 0 to 1.
    public var memory = Series<Double>()
    /// The processor's busy share, all cores, in %.
    public var cpuBusy = Series<Double>()
    /// S10.
    public var temperatures: [TemperatureSensor]?
    /// S11, by radio, e.g. "wifi0_bcm".
    public var radios: [String: RadioStatus] = [:]
    /// S12.
    public var fibre: FibreLine?

    /// Sources dropped after "not found" or "Permission denied": what depends on them hides.
    public var unavailable: Set<LiveSource> = []
    /// Why the newest read failed, when it couldn't reach the router or log in; nil once a read works again.
    public var failure: RouterError?

    public init() {}

    /// A device on a main access point (S7).
    public struct Station: Sendable {
        /// e.g. "wl0".
        public var accessPoint: String
        public var band: WiFiBand?
        /// What the access point said last: rates, signal, standard.
        public var stats: StationStats
        public var traffic = Series<Counters>()
        /// When the access point last listed it as connected.
        public var lastSeen: Date

        public init(accessPoint: String, band: WiFiBand?, stats: StationStats, lastSeen: Date) {
            self.accessPoint = accessPoint
            self.band = band
            self.stats = stats
            self.lastSeen = lastSeen
        }
    }

    /// A device a screen watches: its history (S6), then its access point's samples (S7).
    public struct Device: Sendable {
        public var traffic = Series<Counters>()
        /// Its signal, in dBm.
        public var signal = Series<Int64>()

        public init() {}
    }

    /// An Ethernet port: its link and devices (S14), and its traffic (S5).
    public struct Port: Sendable {
        public var status: EthernetPortStatus?
        public var traffic = Series<Counters>()

        public init() {}
    }

    /// Forgets what's older than 30 minutes.
    mutating func trim(now: Date) {
        internet.trim(now: now)
        for name in interfaces.keys { interfaces[name]?.trim(now: now) }
        for mac in stations.keys { stations[mac]?.traffic.trim(now: now) }
        for mac in devices.keys {
            devices[mac]?.traffic.trim(now: now)
            devices[mac]?.signal.trim(now: now)
        }
        for name in ports.keys { ports[name]?.traffic.trim(now: now) }
        load.trim(now: now)
        memory.trim(now: now)
        cpuBusy.trim(now: now)
        if stations.values.contains(where: { now.timeIntervalSince($0.lastSeen) >= Series<Counters>.window }) {
            stations = stations.filter { now.timeIntervalSince($0.value.lastSeen) < Series<Counters>.window }
        }
    }

    /// A device on a main access point, by its MAC address in any case.
    public func station(_ mac: String) -> Station? { stations[mac.uppercased()] }

    /// A watched device, by its MAC address in any case.
    public func device(_ mac: String) -> Device? { devices[mac.uppercased()] }

    /// Adds a device an access point lists (S7) to the stations, and to the watched devices when `toDevice`. A
    /// device that moved to another access point starts a run: its counters start again there.
    mutating func add(
        _ stats: StationStats, accessPoint: String, band: WiFiBand?, at moment: Moment, interval: Double,
        startsRun: Bool, toDevice: Bool
    ) {
        var station =
            stations[stats.mac] ?? Station(accessPoint: accessPoint, band: band, stats: stats, lastSeen: moment.date)
        let startsRun = startsRun || station.accessPoint != accessPoint
        station.accessPoint = accessPoint
        station.band = band
        station.stats = stats
        station.lastSeen = moment.date
        let counters = CounterSource.station.counters(stats)
        if let counters {
            station.traffic.add(.init(at: moment, interval: interval, value: counters), startsRun: startsRun)
        }
        stations[stats.mac] = station
        guard toDevice else { return }
        var device = devices[stats.mac] ?? Device()
        if let counters {
            device.traffic.add(.init(at: moment, interval: interval, value: counters), startsRun: startsRun)
        }
        if let dBm = stats.signalDBm {
            device.signal.add(.init(at: moment, interval: interval, value: dBm), startsRun: startsRun)
        }
        devices[stats.mac] = device
    }

    /// Adds a Wi-Fi device's history (S6): its traffic and signal.
    mutating func addHistory(_ samples: [EventLogSample], device mac: String, offset: TimeInterval) {
        let interval = CounterSource.deviceLog.historyInterval ?? 15
        var device = devices[mac] ?? Device()
        device.traffic.addHistory(samples.map { .init($0, source: .deviceLog, offset: offset) })
        device.signal.addHistory(
            samples.compactMap { sample in
                sample.signalDBm.map {
                    .init(routerTime: sample.timestamp, interval: interval, offset: offset, value: $0)
                }
            })
        devices[mac] = device
    }
}

// MARK: - What Live shows

extension LiveSnapshot {
    /// A part of Live's breakdown (01 › Live, *Breakdown*).
    public enum Part: Hashable, Sendable {
        /// Every Ethernet port: the sum of their histories (S5).
        case wired
        /// The main Wi-Fi access points on a band (S3).
        case wifi(WiFiBand)
        /// The guest access points (S3).
        case guest
    }

    /// The breakdown's parts this router has, each with its speed now, if known: wired, then each band of its main
    /// Wi-Fi, then guest Wi-Fi (04 › What each view uses).
    public func breakdown(now: Date) -> [(part: Part, speed: Speed?)] {
        var parts: [(part: Part, speed: Speed?)] = [(.wired, Self.sum(ports.values.map(\.traffic), now: now))]
        for band in WiFiBand.allCases {
            let names = accessPoints.filter { !$0.isGuest && $0.band == band }.map(\.name)
            guard !names.isEmpty else { continue }
            parts.append((.wifi(band), Self.sum(names.compactMap { interfaces[$0] }, now: now)))
        }
        let guests = accessPoints.filter(\.isGuest).map(\.name)
        if !guests.isEmpty { parts.append((.guest, Self.sum(guests.compactMap { interfaces[$0] }, now: now))) }
        return parts
    }

    /// Who uses the network most right now (01 › Live, *Top devices*).
    public enum User: Hashable, Sendable {
        /// A device on a main Wi-Fi network (S7).
        case wifi(mac: String)
        /// An Ethernet port (S5): named after its device when it's the only one connected behind it.
        case port(String)
    }

    /// The Wi-Fi devices and ports with a speed now, fastest first (download and upload together).
    public func topUsers(now: Date) -> [(user: User, speed: Speed)] {
        var users: [(user: User, speed: Speed)] = []
        for (mac, station) in stations {
            if let speed = station.traffic.currentSpeed(now: now) { users.append((.wifi(mac: mac), speed)) }
        }
        for (name, port) in ports {
            if let speed = port.traffic.currentSpeed(now: now) { users.append((.port(name), speed)) }
        }
        return users.sorted {
            ($0.speed.down + $0.speed.up, "\($0.user)") > ($1.speed.down + $1.speed.up, "\($1.user)")
        }
    }

    /// The sum of the current speeds of some series; nil if none has one.
    static func sum(_ series: [Series<Counters>], now: Date) -> Speed? {
        let speeds = series.compactMap { $0.currentSpeed(now: now) }
        guard !speeds.isEmpty else { return nil }
        return Speed(down: speeds.reduce(0) { $0 + $1.down }, up: speeds.reduce(0) { $0 + $1.up })
    }

    /// Above this share, in %, the processor is busy (08 › Q7).
    public static let busyAbove = 80.0

    /// Whether the router is "Busy" (08 › Q7): its latest `cpu` event is above 80 %. The router sends one every
    /// 126 s (08 › H6).
    public func isBusy(now: Date) -> Bool {
        guard let busy = cpuBusy.current(now: now) else { return false }
        return busy > Self.busyAbove
    }
}
