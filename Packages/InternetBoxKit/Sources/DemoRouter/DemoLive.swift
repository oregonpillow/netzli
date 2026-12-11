import Foundation
import InternetBoxKit

/// The demo's answers to Live's reads (02 › Demo, 04 › Sources): every counter, history and device list from one
/// simulation (`DemoTraffic`), the router's clock, and event channels that send the router's health as the router
/// does, `sysinfo` every 5 s and `cpu` every 126 s (08 › H6), after the last 20 minutes' at first (`healthBacklog`).
extension DemoRouter {
    /// An open event channel: what it's subscribed to, and until when its events were sent.
    struct EventChannel: Sendable {
        var events: Set<String>
        var sentUntil: Date
    }

    /// The answer to one of Live's reads; nil for the other calls, which the fixture answers.
    func liveAnswer(_ call: RouterCall, traffic: DemoTraffic) async throws -> JSONValue? {
        let now = clock()
        switch call.target {
        case .sysbus("Time:getTime"):
            return ["status": true, "data": ["time": .string(Self.routerTime(now))]]
        case .sysbus(let path) where path.hasPrefix("NeMo/Intf/") && path.hasSuffix(":getNetDevStats"):
            let name = String(path.dropFirst("NeMo/Intf/".count).dropLast(":getNetDevStats".count))
            return counters(of: name, call: call, traffic: traffic, at: now)
        case .sysbus(let path) where path.hasPrefix("NeMo/Intf/") && path.hasSuffix(":getStationStats"):
            let name = String(path.dropFirst("NeMo/Intf/".count).dropLast(":getStationStats".count))
            return stations(on: name, call: call, traffic: traffic, at: now)
        case .ws("Devices.Device.HGW", "getEventLog") where call.parameters["type"] == "network_xt":
            return internetHistory(traffic: traffic, at: now)
        case .ws(let service, "getEventLog")
        where service.hasPrefix("Devices.Device.") && call.parameters["type"] == "network":
            return log(of: String(service.dropFirst("Devices.Device.".count)), traffic: traffic, at: now)
        case .ws("eventmanager", "open_channel"):
            return openChannel(call, at: now)
        case .ws("eventmanager", "get_events"):
            return try await poll(call)
        default:
            return nil
        }
    }

    // MARK: - Counters (S2, S3, S4)

    /// The internet's counters (S2), an access point's (S3) or the bridge's (S4), in the fixture's answer for the
    /// same call.
    func counters(of name: String, call: RouterCall, traffic: DemoTraffic, at now: Date) -> JSONValue? {
        guard var status = fixture.entry(for: call)?.answer?["status"]?.objectValue else { return nil }
        let received: Int64
        let sent: Int64
        switch name {
        case "veip0":
            // The router's internet interface receives the downloads.
            (received, sent) = traffic.bytes(in: nil, at: now)
        case "bridge":
            // The router sends the downloads to the home network.
            let bytes = traffic.bytes(in: nil, at: now)
            (received, sent) = (bytes.up, bytes.down)
        default:
            // An access point sends the downloads to its devices.
            let bytes = traffic.bytes(in: name, at: now)
            (received, sent) = (bytes.up, bytes.down)
        }
        status["RxBytes"] = .int(received)
        status["TxBytes"] = .int(sent)
        status["RxPackets"] = .int(received / 1_000)
        status["TxPackets"] = .int(sent / 1_000)
        return ["status": .object(status)]
    }

    // MARK: - Devices on an access point (S7)

    /// The devices on an access point now, each like the fixture's first, with the access point's counters since the
    /// device connected. A guest access point's are like the device in its recording (`IB4-00-guest.json`), whose
    /// `DeviceType` is "Guest"; an access point without a recorded device uses a main one's.
    func stations(on name: String, call: RouterCall, traffic: DemoTraffic, at now: Date) -> JSONValue? {
        let recorded =
            fixture.entry(for: call)
            ?? fixture.entries.first { $0.function == "wifi.station_stats" && $0.answer?["status"]?[0] != nil }
        guard let template = recorded?.answer?["status"]?[0]?.objectValue else { return nil }
        let stations = traffic.devices.filter { $0.place == name }.map { device -> JSONValue in
            var station = template
            let bytes = traffic.bytesSinceConnecting(device, at: now)
            let signal = traffic.signal(of: device, at: now)
            let link = Self.link(of: device)
            station["MACAddress"] = .string(device.mac)
            station["Active"] = true
            station["AuthenticationState"] = true
            // What the access point sent is the device's download (04 › Directions).
            station["TxBytes"] = .int(bytes.down)
            station["RxBytes"] = .int(bytes.up)
            station["TxPackets"] = .int(bytes.down / 1_000)
            station["RxPackets"] = .int(bytes.up / 1_000)
            station["SignalStrength"] = .int(signal)
            station["Noise"] = .int(Self.noise)
            station["SignalNoiseRatio"] = .int(signal - Self.noise)
            station["LastDataDownlinkRate"] = .int(link.down)
            station["LastDataUplinkRate"] = .int(link.up)
            station["OperatingStandard"] = .string(link.standard)
            station["LinkBandwidth"] = .string(link.width)
            station["ConnectionDuration"] = .int(Int64(now.timeIntervalSince(traffic.connectedAt(device))))
            station["AssociationTime"] = .string(traffic.connectedAt(device).formatted(.iso8601))
            return .object(station)
        }
        return ["status": .array(stations)]
    }

    /// The noise on every access point, in dBm, as in the household's device list.
    static let noise: Int64 = -95

    /// A Wi-Fi device's link: its rates in kbit/s, standard and channel width.
    static func link(of device: DemoTraffic.Device) -> (down: Int64, up: Int64, standard: String, width: String) {
        switch device.mac {
        case "02:00:00:00:00:07": (1_200_950, 864_700, "ax", "80MHz")
        case "02:00:00:00:00:0C": (576_470, 432_350, "ax", "80MHz")
        case "02:00:00:00:00:06": (144_444, 130_000, "n", "20MHz")
        case "02:00:00:00:00:02": (72_222, 65_000, "n", "20MHz")
        default: (86_000, 77_400, "ax", "20MHz")
        }
    }

    // MARK: - Histories (S1, S5, S6)

    /// The internet's history (S1): 100 samples, one every 10 s.
    func internetHistory(traffic: DemoTraffic, at now: Date) -> JSONValue {
        let other =
            fixture.entries.first { $0.function == "devices.network_xt" }?.answer?["status"]?.arrayValue?
            .last?["brmptcp"] ?? ["RxBytes": 0, "RxPackets": 0, "TxBytes": 0, "TxPackets": 0]
        let samples = Self.sampleTimes(before: now, every: 10, phase: 3, count: 100).map { date -> JSONValue in
            let bytes = traffic.bytes(in: nil, at: date)
            return [
                "Timestamp": .string(date.formatted(.iso8601)), "brmptcp": other,
                "veip0": [
                    "RxBytes": .int(bytes.down), "RxPackets": .int(bytes.down / 1_000), "TxBytes": .int(bytes.up),
                    "TxPackets": .int(bytes.up / 1_000),
                ],
            ]
        }
        return ["status": .array(samples)]
    }

    /// A port's history (S5), 72 samples, or a Wi-Fi device's (S6), 100 samples, one every 15 s. Wired devices and
    /// devices on the guest Wi-Fi have none, as on the Internet Box 4 (04 › Wired devices, 08 › H11); the other ports
    /// answer from the fixture.
    func log(of name: String, traffic: DemoTraffic, at now: Date) -> JSONValue? {
        if name.hasPrefix("ETH") {
            guard traffic.devices.contains(where: { $0.place == name }) else { return nil }
            let samples = Self.sampleTimes(before: now, every: 15, phase: 9, count: 72).map { date -> JSONValue in
                let bytes = traffic.bytes(in: name, at: date)
                // What the port sent is the download of the devices behind it.
                return [
                    "RxBytes": .int(bytes.up), "RxPackets": .int(bytes.up / 1_000), "TxBytes": .int(bytes.down),
                    "TxPackets": .int(bytes.down / 1_000), "Timestamp": .string(date.formatted(.iso8601)),
                ]
            }
            return ["status": .array(samples)]
        }
        guard let device = traffic.device(name), device.isOnWiFi, !device.isOnGuestWiFi else { return ["status": []] }
        let phase = Int(device.mac.unicodeScalars.reduce(0) { $0 + $1.value } % 15)
        let samples = Self.sampleTimes(before: now, every: 15, phase: phase, count: 100)
            .filter { $0 >= traffic.connectedAt(device) }
            .map { date -> JSONValue in
                let bytes = traffic.bytes(of: device, at: date)
                let signal = traffic.signal(of: device, at: date)
                // From the device's side: what it received is its download.
                return [
                    "RxBytes": .int(bytes.down), "RxPackets": .int(bytes.down / 1_000), "TxBytes": .int(bytes.up),
                    "TxPackets": .int(bytes.up / 1_000), "SignalStrength": .int(signal), "Noise": .int(Self.noise),
                    "SignalNoiseRatio": .int(signal - Self.noise), "Timestamp": .string(date.formatted(.iso8601)),
                ]
            }
        return ["status": .array(samples)]
    }

    /// The times of a history's samples, oldest first, to the second: one every `every` seconds, at `phase` seconds
    /// past each multiple of it, the newest at least a second before `now`.
    static func sampleTimes(before now: Date, every interval: Int, phase: Int, count: Int) -> [Date] {
        let latest = Int(now.timeIntervalSince1970.rounded(.down)) - 1
        let newest = latest - ((latest - phase) % interval + interval) % interval
        return (0..<count).reversed().map { Date(timeIntervalSince1970: TimeInterval(newest - $0 * interval)) }
    }

    // MARK: - Event channels (S8)

    /// How far back a new channel's first answer goes. The router's health has no history to read, so on a router the
    /// health charts start empty, the processor's for up to 2 minutes; the demo's start full, as its traffic charts do
    /// (08 › *Decided during implementation*, 2026-12-11).
    static let healthBacklog: TimeInterval = 20 * 60

    /// Opens a channel for the events it names, e.g. `sysinfo` and `cpu`. Unlike the router, it answers with the
    /// events of the last 20 minutes that no channel has sent yet, since the router started (`healthBacklog`).
    func openChannel(_ call: RouterCall, at now: Date) -> JSONValue {
        let names = (call.parameters["events"]?.arrayValue ?? []).compactMap { $0["event"]?.stringValue }
        lastChannel += 1
        let channel = EventChannel(events: Set(names), sentUntil: now)
        channels[lastChannel] = channel
        let start = [healthSentUntil, bootedAt].compactMap(\.self)
            .reduce(now.addingTimeInterval(-Self.healthBacklog), max)
        let backlog = Self.events(of: channel, from: start, to: now, bootedAt: bootedAt, limit: nil)
        healthSentUntil = now
        return ["status": ["channelid": .int(Int64(lastChannel)), "events": .array(backlog)]]
    }

    /// The channel's events since the last poll, or the next one: the router holds a poll until an event comes, or
    /// for 10 s (08 › H7). A channel that was never opened is refused with HTTP 500, as on the router, and so is one
    /// opened before a restart; while the router restarts, it doesn't answer.
    func poll(_ call: RouterCall) async throws -> JSONValue {
        let id = call.parameters["channelid"]?.intValue.flatMap { Int(exactly: $0) } ?? 0
        let deadline = clock().addingTimeInterval(10)
        while true {
            try checkAnswering()
            guard let channel = channels[id] else {
                throw RouterError.rejected(
                    httpStatus: 500,
                    reasons: [RouterReason(code: 196_639, description: "Function execution failed", info: "get_events")]
                )
            }
            let now = clock()
            let events = Self.events(of: channel, from: channel.sentUntil, to: now, bootedAt: bootedAt)
            if !events.isEmpty || now >= deadline {
                channels[id]?.sentUntil = now
                healthSentUntil = now
                return ["status": ["channelid": .int(Int64(id)), "events": .array(events)]]
            }
            let next = Self.nextEvent(of: channel, after: now) ?? deadline
            try await sleep(.seconds(max(0.05, min(next, deadline).timeIntervalSince(now))))
        }
    }

    /// `sysinfo` comes every 5 s, `cpu` every 126 s, both at fixed moments.
    static let eventTimes: [(name: String, every: Int, phase: Int)] = [("sysinfo", 5, 0), ("cpu", 126, 13)]

    static func nextEvent(of channel: EventChannel, after now: Date) -> Date? {
        let seconds = Int(now.timeIntervalSince1970.rounded(.down))
        return eventTimes.filter { channel.events.contains($0.name) }.map { event in
            let next = seconds + event.every - ((seconds - event.phase) % event.every + event.every) % event.every
            return Date(timeIntervalSince1970: TimeInterval(next))
        }.min()
    }

    /// The events due after `start`, up to `end`: at most the last `limit` of each kind.
    ///
    /// - Parameters:
    ///   - bootedAt: when the router started, for its uptime.
    ///   - limit: how many of each kind at most; nil for all.
    static func events(
        of channel: EventChannel, from start: Date, to end: Date, bootedAt: Date?, limit: Int? = 3
    ) -> [JSONValue] {
        let first = Int(start.timeIntervalSince1970.rounded(.down)) + 1
        let last = Int(end.timeIntervalSince1970.rounded(.down))
        guard first <= last else { return [] }
        var due: [(time: Int, event: JSONValue)] = []
        for event in eventTimes where channel.events.contains(event.name) {
            let firstDue = first + ((event.phase - first) % event.every + event.every) % event.every
            for time in Array(stride(from: firstDue, through: last, by: event.every)).suffix(limit ?? .max) {
                let date = Date(timeIntervalSince1970: TimeInterval(time))
                let uptime = bootedAt.map { max(0, Int64(date.timeIntervalSince($0))) } ?? 0
                let attributes = event.name == "cpu" ? cpu(at: date) : systemInfo(at: date, uptime: uptime)
                let object: JSONValue = ["reason": .string(event.name), "attributes": ["HGW": attributes]]
                due.append((time, ["data": ["handler": "Devices.Device.HGW", "object": object]]))
            }
        }
        return due.sorted { $0.time < $1.time }.map(\.event)
    }

    /// The router's load and memory at a moment: a load around 2.2, as on the tested box, and about half the memory
    /// in use.
    static func systemInfo(at date: Date, uptime: Int64) -> JSONValue {
        let t = date.timeIntervalSince1970
        func load(_ value: Double) -> JSONValue { .int(Int64((value * 65_536).rounded())) }
        return [
            "Timestamp": .string(date.formatted(.iso8601)), "uptime": .int(uptime),
            "loadaverage_1min": load(2.2 + 0.25 * sin(2 * .pi * t / 420) + 0.08 * sin(2 * .pi * t / 67)),
            "loadaverage_5min": load(2.2 + 0.1 * sin(2 * .pi * t / 420 - 0.5)),
            "loadaverage_15min": load(2.2 + 0.03 * sin(2 * .pi * t / 420 - 1)),
            "totalram": 1_001_700_000, "freeram": .int(Int64(323_548_000 + 6_000_000 * sin(2 * .pi * t / 600))),
            "sharedram": 5_256_000, "bufferram": 40_004_000, "cachedram": 125_024_000, "totalswap": 0,
            "procs": 303, "mem_unit": 1,
        ]
    }

    /// How busy the processor was, all cores (`cpu`) and each (`cpu0` to `cpu3`), in %.
    static func cpu(at date: Date) -> JSONValue {
        let total = 5 + Int64((2 * sin(2 * .pi * date.timeIntervalSince1970 / 900)).rounded())
        func core(_ busy: Int64) -> JSONValue {
            let busy = max(1, busy)
            return [
                "Guest": 0, "Guest_nice": 0, "IOwait": 0, "Idle": .int(100 - busy), "Irq": 0, "Nice": 0, "Softirq": 0,
                "Steal": 0, "System": .int(busy / 2), "Timestamp": .string(date.formatted(.iso8601)),
                "Total": .int(busy), "User": .int(busy - busy / 2),
            ]
        }
        return [
            "cpu": core(total), "cpu0": core(total + 1), "cpu1": core(total + 2), "cpu2": core(total - 2),
            "cpu3": core(total - 1),
        ]
    }

    // MARK: - Clock

    /// A time as the router writes it, in Swiss time: "Mon, 23 Nov 2026 21:32:20 GMT+0100".
    static func routerTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Zurich")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'Z"
        return formatter.string(from: date)
    }
}
