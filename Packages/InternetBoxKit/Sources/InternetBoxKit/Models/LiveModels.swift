import Foundation

/// The router's clock, from `sysbus.time()`: e.g. "Mon, 23 Nov 2026 21:32:20 GMT+0100", to the second.
public enum RouterClock {
    static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// The time in `sysbus.time()`'s answer body (`time`), or nil.
    public static func date(in body: JSONValue) -> Date? {
        parse(body["time"]?.stringValue)
    }

    /// A time as the router writes it: "Mon, 23 Nov 2026 21:32:20 GMT+0100". Without an offset after "GMT", it's
    /// UTC.
    public static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        let parts = text.split(separator: " ")
        guard parts.count >= 5, let day = Int(parts[1]), let year = Int(parts[3]),
            let month = months.firstIndex(of: parts[2].prefix(3).lowercased())
        else { return nil }
        let clock = parts[4].split(separator: ":").compactMap { Int($0) }
        guard clock.count == 3 else { return nil }
        var offset = 0
        if parts.count >= 6 {
            var zone = parts[5].uppercased()
            if zone.hasPrefix("GMT") || zone.hasPrefix("UTC") { zone.removeFirst(3) }
            zone.removeAll { $0 == ":" }
            if !zone.isEmpty {
                guard let sign = zone.first, sign == "+" || sign == "-", zone.count == 5,
                    let hours = Int(zone.dropFirst().prefix(2)), let minutes = Int(zone.suffix(2))
                else { return nil }
                offset = (sign == "-" ? -1 : 1) * (hours * 3600 + minutes * 60)
            }
        }
        guard let zone = TimeZone(secondsFromGMT: offset) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let components = DateComponents(
            year: year, month: month + 1, day: day, hour: clock[0], minute: clock[1], second: clock[2])
        return calendar.date(from: components)
    }
}

/// One sample of an event log (04 › Sources): the internet history (S1, `devices.networkXT()`, the counters of one
/// interface), a port's (S5) or a Wi-Fi device's (S6, `events.log(mac:)`). Counters since the router started, in the
/// log's own direction (04 › Directions).
public struct EventLogSample: Sendable, Hashable, Codable {
    /// The router's time, to the second.
    public var timestamp: Date
    public var rxBytes: Int64
    public var txBytes: Int64
    /// A Wi-Fi device's signal (S6 only), in dBm.
    public var signalDBm: Int64?
    /// In dB (S6 only).
    public var signalNoiseRatio: Int64?
    /// In dBm (S6 only).
    public var noiseDBm: Int64?

    public init(
        timestamp: Date, rxBytes: Int64, txBytes: Int64, signalDBm: Int64? = nil, signalNoiseRatio: Int64? = nil,
        noiseDBm: Int64? = nil
    ) {
        self.timestamp = timestamp
        self.rxBytes = rxBytes
        self.txBytes = txBytes
        self.signalDBm = signalDBm
        self.signalNoiseRatio = signalNoiseRatio
        self.noiseDBm = noiseDBm
    }

    /// A sample of a port or a Wi-Fi device; nil without a time or counters.
    public init?(json: JSONValue) {
        self.init(json: json, counters: json)
    }

    /// The counters of `interface`, e.g. "veip0", in a sample of the internet history; nil if it doesn't have them.
    public init?(json: JSONValue, interface: String) {
        guard let counters = json[interface] else { return nil }
        self.init(json: json, counters: counters)
    }

    private init?(json: JSONValue, counters: JSONValue) {
        guard let timestamp = RouterDate.parse(json["Timestamp"]?.stringValue),
            let rx = counters["RxBytes"]?.intValue, let tx = counters["TxBytes"]?.intValue
        else { return nil }
        self.init(timestamp: timestamp, rxBytes: rx, txBytes: tx)
        signalDBm = json["SignalStrength"]?.intValue
        signalNoiseRatio = json["SignalNoiseRatio"]?.intValue
        noiseDBm = json["Noise"]?.intValue
    }

    /// The samples of a port's or a Wi-Fi device's log, oldest first. Empty for a port without a link, or a device
    /// the router keeps no log for.
    public static func list(in body: JSONValue) -> [EventLogSample] {
        (body.arrayValue ?? []).compactMap(EventLogSample.init(json:)).sorted { $0.timestamp < $1.timestamp }
    }

    /// The samples of one interface in the internet history, oldest first.
    public static func list(in body: JSONValue, interface: String) -> [EventLogSample] {
        (body.arrayValue ?? []).compactMap { EventLogSample(json: $0, interface: interface) }
            .sorted { $0.timestamp < $1.timestamp }
    }
}

/// A device on a Wi-Fi access point, from `wifi.stationStats(id:)` (04 › Sources, S7). The list also has devices
/// that moved to another access point a moment ago, as not active.
public struct StationStats: Sendable, Hashable, Codable {
    /// Upper case with colons, like a device's key.
    public var mac: String
    public var isActive: Bool
    /// The access point's counters, since the device connected: what it sent is the device's download (04 ›
    /// Directions).
    public var txBytes: Int64?
    public var rxBytes: Int64?
    /// The rate of the last data sent to the device, in kbit/s (`LastDataDownlinkRate`).
    public var downlinkRateKbps: Int64?
    /// The rate of the last data the device sent, in kbit/s (`LastDataUplinkRate`).
    public var uplinkRateKbps: Int64?
    public var signalDBm: Int64?
    public var signalNoiseRatio: Int64?
    public var noiseDBm: Int64?
    /// e.g. "ax" (`OperatingStandard`).
    public var standard: String?
    /// e.g. "80MHz" (`LinkBandwidth`).
    public var channelWidth: String?
    /// Seconds since it connected (`ConnectionDuration`).
    public var connectedSeconds: Int64?

    public init?(json: JSONValue) {
        guard let mac = json["MACAddress"]?.stringValue, !mac.isEmpty else { return nil }
        self.mac = mac.uppercased()
        isActive = json["Active"]?.boolValue ?? true
        txBytes = json["TxBytes"]?.intValue
        rxBytes = json["RxBytes"]?.intValue
        downlinkRateKbps = json["LastDataDownlinkRate"]?.intValue
        uplinkRateKbps = json["LastDataUplinkRate"]?.intValue
        signalDBm = json["SignalStrength"]?.intValue
        signalNoiseRatio = json["SignalNoiseRatio"]?.intValue
        noiseDBm = json["Noise"]?.intValue
        standard = json["OperatingStandard"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        channelWidth = json["LinkBandwidth"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        connectedSeconds = json["ConnectionDuration"]?.intValue
    }

    /// The devices an access point lists, active or not.
    public static func list(in body: JSONValue) -> [StationStats] {
        (body.arrayValue ?? []).compactMap(StationStats.init(json:))
    }

    /// The signal in a word (08 › Q5).
    public var signalQuality: SignalQuality? { signalDBm.map(SignalQuality.init(dBm:)) }

    /// The Wi-Fi generation of `standard`: 4 for "n", 5 for "ac", 6 for "ax", 7 for "be"; nil for older ones.
    public var wifiGeneration: Int? {
        switch standard?.lowercased() {
        case "n": 4
        case "ac": 5
        case "ax": 6
        case "be": 7
        default: nil
        }
    }
}

/// A Wi-Fi radio now, from `wifi.radio(id:)` (04 › Sources, S11).
public struct RadioStatus: Sendable, Hashable, Codable {
    public var band: WiFiBand?
    public var channel: Int64?
    public var isAutoChannel: Bool?
    /// Whether it's looking for a better channel now (`AutoChannelSelecting`), after `WiFi.searchChannel(band:)`.
    public var isSearchingChannel: Bool?
    /// The channels it can use (`PossibleChannels`).
    public var possibleChannels: [Int]?
    /// e.g. "160MHz" (`CurrentOperatingChannelBandwidth`).
    public var channelWidth: String?
    /// The width it's set to, e.g. "20MHz", or "Auto" (`OperatingChannelBandwidth`).
    public var channelWidthSetting: String?
    /// How much of the time the channel is busy, in % (`ChannelLoad`).
    public var channelLoad: Int64?
    /// In % (`Interference`).
    public var interference: Int64?
    public var noiseDBm: Int64?
    /// e.g. "Up" (`RadioStatus`).
    public var status: String?
    /// Whether the band is turned on (`PersistentEnable`), which `WiFi.setBandEnabled(_:_:)` sets. Its status may
    /// lag: a band takes about 20 seconds to come up.
    public var isEnabled: Bool?
    public var connectedDevices: Int64?

    public init(json: JSONValue) {
        band = json["OperatingFrequencyBand"]?.stringValue.flatMap(WiFiBand.init(rawValue:))
        channel = json["Channel"]?.intValue
        isAutoChannel = json["AutoChannelEnable"]?.boolValue
        isSearchingChannel = json["AutoChannelSelecting"]?.boolValue
        possibleChannels = json["PossibleChannels"].map(InternetBox.WiFi.channels(in:))
        channelWidth = (json["CurrentOperatingChannelBandwidth"] ?? json["OperatingChannelBandwidth"])?.stringValue
            .flatMap { $0.isEmpty ? nil : $0 }
        channelWidthSetting = json["OperatingChannelBandwidth"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        channelLoad = json["ChannelLoad"]?.intValue
        interference = json["Interference"]?.intValue
        noiseDBm = json["Noise"]?.intValue
        status = json["RadioStatus"]?.stringValue
        isEnabled = (json["PersistentEnable"] ?? json["Enable"])?.boolValue
        connectedDevices = json["ActiveAssociatedDevices"]?.intValue
    }
}

/// Data a Wi-Fi device used over the last day, week and month, from its entry in `devices.get()` (`Bandwidth`, 04 ›
/// Sources, S13). The router counts Wi-Fi devices only, and from the device's side: received is downloaded (08 ›
/// H8).
public struct UsageTotals: Sendable, Hashable, Codable {
    public struct Amount: Sendable, Hashable, Codable {
        public var rxBytes: Int64
        public var txBytes: Int64

        public init(rxBytes: Int64, txBytes: Int64) {
            self.rxBytes = rxBytes
            self.txBytes = txBytes
        }
    }

    public var day: Amount?
    public var week: Amount?
    public var month: Amount?

    public init(day: Amount?, week: Amount?, month: Amount?) {
        self.day = day
        self.week = week
        self.month = month
    }

    /// A device's totals; nil when the router has none for it, e.g. for a wired device.
    public init?(device: JSONValue) {
        var found: [String: Amount] = [:]
        for entry in device["Bandwidth"]?.arrayValue ?? [] {
            guard let id = entry["Id"]?.stringValue, let rx = entry["RxBytes"]?.intValue,
                let tx = entry["TxBytes"]?.intValue
            else { continue }
            found[id] = Amount(rxBytes: rx, txBytes: tx)
        }
        guard !found.isEmpty else { return nil }
        self.init(day: found["Last1Day"], week: found["Last1Week"], month: found["Last1Month"])
    }
}

/// The router's load and memory, pushed every 5 s through an event channel (`sysinfo`, 04 › Sources, S8).
public struct SystemInfo: Sendable, Hashable, Codable {
    public var timestamp: Date?
    /// Seconds since the router started.
    public var uptime: Int64?
    /// The load averages over 1, 5 and 15 minutes. The router sends them × 65536.
    public var load1: Double?
    public var load5: Double?
    public var load15: Double?
    /// In bytes.
    public var totalRAM: Int64?
    public var freeRAM: Int64?
    public var bufferRAM: Int64?
    public var cachedRAM: Int64?
    public var processes: Int64?

    /// - Parameter json: the event's attributes for the router, "HGW".
    public init(json: JSONValue) {
        timestamp = RouterDate.parse(json["Timestamp"]?.stringValue)
        uptime = json["uptime"]?.intValue
        load1 = json["loadaverage_1min"]?.doubleValue.map { $0 / 65536 }
        load5 = json["loadaverage_5min"]?.doubleValue.map { $0 / 65536 }
        load15 = json["loadaverage_15min"]?.doubleValue.map { $0 / 65536 }
        let unit = max(1, json["mem_unit"]?.intValue ?? 1)
        totalRAM = json["totalram"]?.intValue.map { $0 * unit }
        freeRAM = json["freeram"]?.intValue.map { $0 * unit }
        bufferRAM = json["bufferram"]?.intValue.map { $0 * unit }
        cachedRAM = json["cachedram"]?.intValue.map { $0 * unit }
        processes = json["procs"]?.intValue
    }

    /// The share of memory in use, 0 to 1, by the same rule as `MemoryStatus`: cached and buffered memory count as
    /// free.
    public var memoryUsedFraction: Double? {
        guard let total = totalRAM, total > 0, let free = freeRAM else { return nil }
        let used = total - free - (cachedRAM ?? 0) - (bufferRAM ?? 0)
        return min(1, max(0, Double(used) / Double(total)))
    }
}

/// How busy the router's processor is, pushed through an event channel (`cpu`, 04 › Sources, S8): all cores together,
/// and each core.
public struct CPUUsage: Sendable, Hashable, Codable {
    public struct Core: Sendable, Hashable, Codable {
        /// "cpu" for all cores, "cpu0", "cpu1", … for each.
        public var name: String
        public var timestamp: Date?
        /// The share of time busy, in % (`Total`).
        public var busy: Int64?
        public var user: Int64?
        public var system: Int64?
        public var ioWait: Int64?

        public init(name: String, json: JSONValue) {
            self.name = name
            timestamp = RouterDate.parse(json["Timestamp"]?.stringValue)
            user = json["User"]?.intValue
            system = json["System"]?.intValue
            ioWait = json["IOwait"]?.intValue
            busy = json["Total"]?.intValue ?? json["Idle"]?.intValue.map { 100 - $0 }
        }
    }

    public var all: Core?
    /// Each core, by number.
    public var cores: [Core]

    /// - Parameter json: the event's attributes for the router, "HGW".
    public init(json: JSONValue) {
        let entries = json.objectValue ?? [:]
        all = entries["cpu"].map { Core(name: "cpu", json: $0) }
        cores = entries.keys.filter { $0.hasPrefix("cpu") && $0 != "cpu" }
            .sorted { (Int($0.dropFirst(3)) ?? .max, $0) < (Int($1.dropFirst(3)) ?? .max, $1) }
            .map { Core(name: $0, json: entries[$0] ?? .null) }
    }
}

/// An Ethernet port of the router, from `lan.ethernetPort(_:)` (04 › Sources, S14): its link, and the devices the
/// router has seen behind it.
public struct EthernetPortStatus: Sendable, Hashable, Codable {
    /// e.g. "ETH3".
    public var name: String
    /// Whether something is plugged in and the link is up.
    public var isUp: Bool
    /// The link's speed in Mbit/s, e.g. 1000; 0 without a link (`CurrentBitRate`).
    public var bitRateMbps: Int64?
    /// The fastest the port can go, in Mbit/s (`MaxBitRateSupported`).
    public var maxBitRateMbps: Int64?
    /// e.g. "Full" (`CurrentDuplexMode`).
    public var duplex: String?
    /// The MAC addresses behind the port (`LLinks`), also of devices that aren't connected now.
    public var macs: [String]

    public init(name: String, json: JSONValue) {
        self.name = json["Key"]?.stringValue ?? name
        let state = json["NetDevState"]?.stringValue?.lowercased()
        isUp = state.map { $0 == "up" } ?? (json["Active"]?.boolValue ?? false)
        bitRateMbps = json["CurrentBitRate"]?.intValue
        maxBitRateMbps = json["MaxBitRateSupported"]?.intValue
        duplex = json["CurrentDuplexMode"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        macs = (json["LLinks"]?.arrayValue ?? []).compactMap { $0["Key"]?.stringValue?.uppercased() }
    }

    /// The port's number in its name: 3 for "ETH3", for `lan.ethernetPort(_:)`.
    public static func number(of name: String) -> Int? {
        guard name.uppercased().hasPrefix("ETH") else { return nil }
        return Int(name.dropFirst(3))
    }
}

/// An event from an event channel (03 › Event channels), e.g. the router's `sysinfo`.
public struct RouterEvent: Sendable, Hashable {
    /// Who sent it, e.g. "Devices.Device.HGW".
    public var handler: String
    /// What it is, e.g. "sysinfo" or "cpu".
    public var reason: String
    public var attributes: JSONValue

    public init(handler: String, reason: String, attributes: JSONValue) {
        self.handler = handler
        self.reason = reason
        self.attributes = attributes
    }

    /// An entry of a channel's `events`; nil if it isn't one.
    public init?(json: JSONValue) {
        guard let data = json["data"], let handler = data["handler"]?.stringValue,
            let reason = data["object"]?["reason"]?.stringValue
        else { return nil }
        self.init(handler: handler, reason: reason, attributes: data["object"]?["attributes"] ?? .null)
    }

    /// The router's load and memory, if this is a `sysinfo` event.
    public var systemInfo: SystemInfo? {
        guard reason == "sysinfo", let router = attributes["HGW"] else { return nil }
        return SystemInfo(json: router)
    }

    /// The processor's use, if this is a `cpu` event.
    public var cpu: CPUUsage? {
        guard reason == "cpu", let router = attributes["HGW"] else { return nil }
        return CPUUsage(json: router)
    }
}

/// A channel's answer to opening or polling it: its ID and the events that were waiting (03 › Event channels).
public struct EventBatch: Sendable, Hashable {
    public var channelID: Int?
    public var events: [RouterEvent]

    public init(channelID: Int?, events: [RouterEvent]) {
        self.channelID = channelID
        self.events = events
    }

    /// From `events.openChannel(events:)` or `events.poll(id:)`.
    public init(answer: RouterAnswer) {
        let status = answer.status
        channelID = status?["channelid"]?.intValue.flatMap { Int(exactly: $0) }
        events = (status?["events"]?.arrayValue ?? []).compactMap(RouterEvent.init(json:))
    }
}
