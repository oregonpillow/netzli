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

    /// Whether the router has no traffic samples for a watched device: its log (S6) is gone, or was read and had none,
    /// and no access point has listed the device since (S7). On the guest Wi-Fi, where the log is a device's only
    /// source, the Internet Box 4 keeps none (08 › H11).
    public func hasNoSamples(_ mac: String) -> Bool {
        let mac = mac.uppercased()
        if unavailable.contains(.deviceHistory(mac)) { return true }
        return devices[mac]?.traffic.isEmpty ?? false
    }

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
        if !guests.isEmpty { parts.append((.guest, guestSpeed(now: now))) }
        return parts
    }

    /// The guest Wi-Fi's speed now: its access points' together (S3), if known. It's a device's when the device is
    /// alone on the guest Wi-Fi (`DeviceList.aloneOnGuestWiFi`, 04 › Guest Wi-Fi).
    public func guestSpeed(now: Date) -> Speed? {
        Self.sum(series(of: .guest), now: now)
    }

    /// The guest Wi-Fi's speeds over the last 30 minutes, every `step` seconds, as the breakdown's chart has them: for
    /// the chart of a device alone on the guest Wi-Fi.
    public func guestSpeeds(now: Date, step: TimeInterval) -> [SpeedPoint] {
        breakdownChart([.guest], now: now, step: step).map {
            SpeedPoint(date: $0.date, value: $0.speed, segment: $0.segment)
        }
    }

    /// Who uses the network most right now (01 › Live, *Top devices*).
    public enum User: Hashable, Sendable {
        /// A device on a main Wi-Fi network (S7).
        case wifi(mac: String)
        /// The device alone on the guest Wi-Fi: the guest access points' traffic (S3).
        case guest(mac: String)
        /// An Ethernet port (S5): named after its device when it's the only one connected behind it.
        case port(String)
    }

    /// The Wi-Fi devices on the main networks and the ports with a speed now, fastest first (download and upload
    /// together).
    ///
    /// - Parameter guest: the device alone on the guest Wi-Fi, if there is one (`DeviceList.aloneOnGuestWiFi`): it's
    ///   listed too, with the guest Wi-Fi's speed.
    public func topUsers(now: Date, aloneOnGuestWiFi guest: String? = nil) -> [(user: User, speed: Speed)] {
        var users: [(user: User, speed: Speed)] = []
        for (mac, station) in stations {
            if let speed = station.traffic.currentSpeed(now: now) { users.append((.wifi(mac: mac), speed)) }
        }
        if let guest, let speed = guestSpeed(now: now) { users.append((.guest(mac: guest.uppercased()), speed)) }
        for (name, port) in ports {
            if let speed = port.traffic.currentSpeed(now: now) { users.append((.port(name), speed)) }
        }
        return users.sorted {
            ($0.speed.down + $0.speed.up, "\($0.user)") > ($1.speed.down + $1.speed.up, "\($1.user)")
        }
    }

    /// The devices behind a port (S14), by MAC address: of those in `connected`, if it's given. A port with one is
    /// named after it (04 › Wired devices).
    public func devices(behind port: String, connected: Set<String>?) -> [String] {
        let macs = ports[port.uppercased()]?.status?.macs ?? []
        guard let connected else { return macs }
        return macs.filter { connected.contains($0) }
    }

    /// The speeds now of the devices whose traffic the router measures (01 › Devices, 04 › What each view uses): those
    /// on the main Wi-Fi networks (S7), wired devices alone on their port (S5), and the device alone on the guest Wi-Fi
    /// (S3). By MAC address, in upper case.
    public func speeds(of devices: [DeviceSummary], now: Date) -> [String: Speed] {
        let connected = Set(devices.filter(\.isConnected).compactMap { $0.mac?.uppercased() })
        let guest = DeviceList.aloneOnGuestWiFi(devices)
        var speeds: [String: Speed] = [:]
        for device in devices where device.isConnected {
            guard let mac = device.mac?.uppercased() else { continue }
            switch device.connection {
            case .wifi(_, guest: false):
                speeds[mac] = station(mac)?.traffic.currentSpeed(now: now)
            case .wifi(_, guest: true):
                guard mac == guest else { continue }
                speeds[mac] = guestSpeed(now: now)
            case .ethernet(let port):
                guard self.devices(behind: port, connected: connected) == [mac] else { continue }
                speeds[mac] = ports[port.uppercased()]?.traffic.currentSpeed(now: now)
            case .other, nil:
                continue
            }
        }
        return speeds
    }

    /// The series a part adds up: the ports' with a link (S5), or the access points' on a band or of the guest
    /// network (S3), empty until they're read.
    func series(of part: Part) -> [Series<Counters>] {
        switch part {
        case .wired:
            return ports.keys.sorted().compactMap { ports[$0] }
                .filter { $0.status?.isUp == true || !$0.traffic.isEmpty }.map(\.traffic)
        case .wifi(let band):
            return accessPoints.filter { !$0.isGuest && $0.band == band }.map { interfaces[$0.name] ?? Series() }
        case .guest:
            return accessPoints.filter(\.isGuest).map { interfaces[$0.name] ?? Series() }
        }
    }

    /// A part's speed at a moment of the breakdown's chart.
    public struct PartPoint: Sendable, Hashable {
        public var date: Date
        public var part: Part
        public var speed: Speed
        /// The chart joins points only within a segment: a moment where a part has no speed ends one.
        public var segment: Int
    }

    /// The breakdown over time, for a stacked chart (01 › Live, *Breakdown*): each part's speed every `step` seconds,
    /// at whole multiples of it, over the 30 minutes before `now`, and at `now`. A part's speed at a moment is that of
    /// the pair of samples around it, added up over its ports or access points. After a part's newest pair, it keeps
    /// that pair's speed for 3 of its intervals, as the figures do, so that the chart reaches `now` while the ports'
    /// history, which comes every 15 s, is on its way; the next samples replace it. A moment where one of the parts
    /// has no speed, e.g. across a gap, has no points: the router doesn't say. The access points' counters have no
    /// history, so the chart starts when Live started reading them. Where an item's speeds start, e.g. at the access
    /// points' first samples, there's a point too, so that the chart shows as soon as they give a speed. Parts with
    /// nothing to read, e.g. wired without a port with a link, are left out.
    public func breakdownChart(_ parts: [Part], now: Date, step: TimeInterval) -> [PartPoint] {
        let parts = parts.filter { !series(of: $0).isEmpty }
        guard step > 0, !parts.isEmpty else { return [] }
        let spans = parts.map { part in series(of: part).map { $0.spans() } }
        var cursors = spans.map { [Int](repeating: 0, count: $0.count) }
        let end = (now.timeIntervalSinceReferenceDate / step).rounded(.down) * step
        let first = end - (Series<Counters>.window / step).rounded(.down) * step
        var moments = Set(
            stride(from: first, through: end, by: step).map { Date(timeIntervalSinceReferenceDate: $0) })
        moments.insert(now)
        for item in spans.joined() {
            var previous: Date?
            for span in item {
                if span.from != previous, span.from.timeIntervalSinceReferenceDate > first { moments.insert(span.from) }
                previous = span.to
            }
        }
        var points: [PartPoint] = []
        var segment = 0
        var drawing = false
        for date in moments.sorted() where date <= now {
            var speeds: [Speed] = []
            for index in parts.indices {
                var total = Speed(down: 0, up: 0)
                var known = true
                for item in spans[index].indices {
                    let itemSpans = spans[index][item]
                    var cursor = cursors[index][item]
                    while cursor < itemSpans.count, itemSpans[cursor].to < date { cursor += 1 }
                    cursors[index][item] = cursor
                    guard let speed = Self.speed(in: itemSpans, at: cursor, date: date) else {
                        known = false
                        continue
                    }
                    total.down += speed.down
                    total.up += speed.up
                }
                guard known else { break }
                speeds.append(total)
            }
            if speeds.count == parts.count {
                for (part, speed) in zip(parts, speeds) {
                    points.append(PartPoint(date: date, part: part, speed: speed, segment: segment))
                }
                drawing = true
            } else if drawing {
                segment += 1
                drawing = false
            }
        }
        return points
    }

    /// An item's speed at `date`, with `cursor` at its first pair that ends at `date` or later: that pair's, if it
    /// has begun; after the newest pair, the newest pair's for 3 intervals.
    private static func speed(in spans: [Series<Counters>.Span], at cursor: Int, date: Date) -> Speed? {
        if cursor < spans.count { return spans[cursor].from <= date ? spans[cursor].speed : nil }
        guard let newest = spans.last,
            date.timeIntervalSince(newest.to) <= Speeds.gapFactor * max(newest.interval, 1)
        else { return nil }
        return newest.speed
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
