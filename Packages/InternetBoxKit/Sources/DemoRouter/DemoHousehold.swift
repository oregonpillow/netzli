import Foundation
import InternetBoxKit

/// The Müllers' household (01 › Demo mode): the recorded Internet Box 4 with made-up names, about 18 devices, two
/// kids' iPads with schedules and time limits, a game console blocked all week, the guest Wi-Fi on with a visitor, and
/// two VPN devices, one of them added on this iPhone.
///
/// It's made from the fixture when the demo starts, so the answers keep the router's real shape. The recorded MAC
/// addresses stay, so every entry keyed by one still fits. Dates move with `now`: the recording's last moment becomes
/// `now`, and schedules and time limits are worked out for it.
public enum DemoHousehold {
    /// This iPhone in the demo: Anna's iPhone at 192.168.0.12 (02 › This iPhone).
    public static let thisDevice = "02:00:00:00:00:07"
    /// Devices that joined since the device list was last shown: the visitor's phone and the coffee machine.
    public static let newDevices: Set<String> = ["02:00:00:00:00:0F", "02:00:00:00:00:16"]
    /// The household's devices, by MAC address.
    public static var devices: [String] { members.map(\.mac) }
    /// The VPN device that this iPhone added, so the app keeps its configuration (07 › P3.8): Thomas's laptop.
    /// Anna's iPhone was added in the web interface, so it has none.
    public static let vpnDeviceAddedHere = "Thomas-Laptop"

    static let homePassword = "Sonnenblume-42"
    static let guestPassword = "Willkommen bei Müllers"
    /// The port that Plex on the Raspberry Pi opened itself, with UPnP, which is on: shaped like the recorded rules.
    static let upnpRule: JSONValue = [
        "Description": "Plex Media Server", "DestinationIPAddress": "192.168.0.53", "DestinationMACAddress": "",
        "Enable": true, "ExternalPort": "32400", "HairpinNAT": true, "HairpinNATInInterfaces": "bridge,brguest",
        "Id": "upnp_32400", "InternalPort": "32400", "LeaseDuration": 3600, "Origin": "upnp", "Protocol": "6",
        "SourceInterface": "data", "SourcePrefix": "", "Status": "Enabled", "SymmetricSNAT": false,
        "UPnPV1Compat": true,
    ]

    /// Exact values replaced everywhere: the networks' names and the VPN devices' names (also in calls).
    static let names: [String: String] = [
        "Network 1": "Müller", "Network 2": "Müller Gäste", "Device 43": "Anna-iPhone", "Device 44": "Thomas-Laptop",
    ]
    /// Text replaced inside values, e.g. the DynDNS name in a VPN client's "host;address".
    static let replacedText = ["host1.example.net": "muellers.example.net"]
    /// The neighbours' networks, for the recorded scans' "Network 1", "Network 2" and so on.
    public static let neighbours = [
        "Huber", "Keller-WLAN", "WG Sonnenhof", "Brunner 5G", "Praxis Dr. Frei", "Bäckerei Gerber", "Weber",
        "Fischer Home", "Zimmermann", "Gasser", "Meier", "Steiner", "Baumann", "Moser", "Graf", "Schneider",
    ]

    // MARK: - Devices

    enum Link {
        /// As recorded: wired, or on Wi-Fi.
        case asRecorded
        /// Connected to a Wi-Fi access point, e.g. "wl0", since a while ago.
        case wifi(interface: String, band: String, address: String, signal: Int64, width: String, since: TimeInterval)
        case offline(seen: TimeInterval)
    }

    struct Member {
        var mac: String
        var name: String
        var type: String
        var manufacturer: String
        var link = Link.asRecorded
        var address: String?
        /// When the router first saw it, if it's new.
        var firstSeen: TimeInterval?
    }

    static let hour: TimeInterval = 3600
    static let day: TimeInterval = 86_400

    /// What each Wi-Fi device downloaded and uploaded over the last day, week and month, in bytes (S13). The visitor's
    /// phone and the coffee machine are new.
    static let usage: [String: [(down: Int64, up: Int64)]] = [
        "02:00:00:00:00:07": [
            (1_400_000_000, 210_000_000), (9_600_000_000, 1_300_000_000), (38_000_000_000, 5_100_000_000),
        ],
        "02:00:00:00:00:0C": [
            (2_600_000_000, 120_000_000), (15_000_000_000, 700_000_000), (61_000_000_000, 2_800_000_000),
        ],
        "02:00:00:00:00:06": [
            (1_100_000_000, 60_000_000), (7_400_000_000, 400_000_000), (29_000_000_000, 1_600_000_000),
        ],
        "02:00:00:00:00:02": [(2_000_000, 1_000_000), (12_000_000, 6_000_000), (4_700_000_000, 900_000_000)],
        "02:00:00:00:00:16": Array(repeating: (2_250_000, 1_620_000), count: 3),
        "02:00:00:00:00:0F": Array(repeating: (900_000_000, 80_000_000), count: 3),
    ]

    /// Names that are words are in the app's language, e.g. "Lenas iPad" in German; product names stay (08, 2026-12-09).
    static let members: [Member] = [
        Member(mac: "02:00:00:00:00:02", name: "Nintendo Switch", type: "gameconsole", manufacturer: "Nintendo"),
        Member(
            mac: "02:00:00:00:00:04",
            name: String(localized: "Kids' TV", bundle: .module, comment: "A device in the demo"), type: "tv",
            manufacturer: "Samsung"),
        Member(
            mac: "02:00:00:00:00:05",
            name: String(localized: "Lena's laptop", bundle: .module, comment: "A device in the demo"), type: "laptop",
            manufacturer: "Lenovo",
            link: .offline(seen: 3 * day + 5 * hour)),
        Member(
            mac: "02:00:00:00:00:06",
            name: String(localized: "Lena's iPad", bundle: .module, comment: "A device in the demo"), type: "ipad",
            manufacturer: "Apple"),
        Member(
            mac: "02:00:00:00:00:07",
            name: String(localized: "Anna's iPhone", bundle: .module, comment: "A device in the demo"), type: "iPhone",
            manufacturer: "Apple"),
        Member(
            mac: "02:00:00:00:00:08",
            name: String(localized: "Thomas's MacBook Pro", bundle: .module, comment: "A device in the demo"),
            type: "laptop", manufacturer: "Apple",
            link: .offline(seen: 9 * hour)),
        Member(
            mac: "02:00:00:00:00:09",
            name: String(localized: "Anna's MacBook Air", bundle: .module, comment: "A device in the demo"),
            type: "laptop", manufacturer: "Apple"),
        Member(mac: "02:00:00:00:00:0A", name: "Apple TV", type: "apple-tv", manufacturer: "Apple"),
        Member(
            mac: "02:00:00:00:00:0B",
            name: String(localized: "Thomas's iPhone", bundle: .module, comment: "A device in the demo"),
            type: "iPhone", manufacturer: "Apple",
            link: .offline(seen: 9 * hour + 20 * 60)),
        Member(
            mac: "02:00:00:00:00:0C",
            name: String(localized: "Noah's iPad", bundle: .module, comment: "A device in the demo"), type: "ipad",
            manufacturer: "Apple",
            link: .wifi(
                interface: "wl0", band: "5GHz", address: "192.168.0.29", signal: -63, width: "80MHz", since: 5 * hour)),
        Member(
            mac: "02:00:00:00:00:0D",
            name: String(localized: "Printer", bundle: .module, comment: "A device in the demo"), type: "printer",
            manufacturer: "HP", address: "192.168.0.31"),
        Member(mac: "02:00:00:00:00:0E", name: "Raspberry Pi", type: "computer", manufacturer: "Raspberry Pi"),
        Member(
            mac: "02:00:00:00:00:0F",
            name: String(localized: "Visitor's phone", bundle: .module, comment: "A device in the demo"),
            type: "smartphone", manufacturer: "Samsung",
            link: .wifi(
                interface: "wlguest2", band: "2.4GHz", address: "10.128.0.12", signal: -64, width: "20MHz",
                since: 50 * 60),
            firstSeen: 50 * 60),
        Member(mac: "02:00:00:00:00:10", name: "Sonos Arc", type: "sonos-speaker", manufacturer: "Sonos"),
        Member(
            mac: "02:00:00:00:00:11",
            name: String(localized: "Network switch", bundle: .module, comment: "A device in the demo"),
            type: "ethernet switch", manufacturer: "Netgear"),
        Member(mac: "02:00:00:00:00:13", name: "Hue Bridge", type: "bulb", manufacturer: "Philips"),
        Member(mac: "02:00:00:00:00:14", name: "NAS", type: "storage", manufacturer: "Synology"),
        Member(
            mac: "02:00:00:00:00:16",
            name: String(localized: "Coffee machine", bundle: .module, comment: "A device in the demo"),
            type: "ha-switch", manufacturer: "myStrom",
            link: .wifi(
                interface: "wl1", band: "2.4GHz", address: "192.168.0.26", signal: -58, width: "20MHz",
                since: 2 * hour),
            firstSeen: 2 * hour),
    ]

    // MARK: - Making the demo

    /// The fixture as the Müllers' router at `now`.
    public static func apply(to fixture: Fixture, now: Date = .now, calendar: Calendar = .current) -> Fixture {
        let shift = now.timeIntervalSince(recordedAt(fixture))
        // The household's devices, and the router itself.
        let kept = Set(devices + ["02:00:00:00:00:01"])
        var copy = fixture
        copy.entries = fixture.entries.map { entry in
            var entry = entry
            // Each scan was recorded on its own, so its "Network 1" isn't the household's network.
            if entry.function == "wifi.scan" {
                entry.answer = entry.answer.map(neighbourhood)
                return entry
            }
            entry.call = entry.call.mapped { renamed($0, inPaths: true) }
            entry.arguments = entry.arguments.mapValues { $0.mapped { renamed($0, inPaths: false) } }
            guard var answer = entry.answer else { return entry }
            answer = answer.mapped { value in
                var value = renamed(value, inPaths: false)
                if case .string(let text) = value, text.count == 20, let date = RouterDate.parse(text) {
                    value = .string(date.addingTimeInterval(shift).formatted(.iso8601))
                }
                return withoutDropped(value, keeping: kept)
            }
            answer = answer.mapped { value in
                guard let mac = value["Key"]?.stringValue, value["Names"] != nil,
                    let member = members.first(where: { $0.mac == mac })
                else { return value }
                return edited(value, as: member, now: now)
            }
            entry.answer = household(entry.function, entry.arguments, answer, now: now, calendar: calendar)
            return entry
        }
        return copy
    }

    /// When the fixture was recorded: when the router last read its temperature sensors, which it does every few
    /// seconds. Otherwise noon on the recording's day.
    static func recordedAt(_ fixture: Fixture) -> Date {
        let sensors = fixture.entries.first { $0.function == "temperature.sensor" }?.answer?["status"]?.objectValue
        let updates = (sensors ?? [:]).values.compactMap { RouterDate.parse($0["LastUpdate"]?.stringValue) }
        return updates.max() ?? (try? Date("\(fixture.date)T12:00:00Z", strategy: .iso8601)) ?? .now
    }

    /// A text with the household's names: whole values, and the VPN devices' names in call paths.
    static func renamed(_ value: JSONValue, inPaths: Bool) -> JSONValue {
        guard case .string(var text) = value else { return value }
        if let new = names[text] { return .string(new) }
        for (old, new) in replacedText { text = text.replacingOccurrences(of: old, with: new) }
        if inPaths, text.hasPrefix("/") {
            for (old, new) in names { text = text.replacingOccurrences(of: "/\(old)/", with: "/\(new)/") }
        }
        return .string(text)
    }

    /// A scan with the neighbours' names (`neighbours`) for the recorded "Network 1" and so on. Hidden networks stay
    /// without one.
    static func neighbourhood(_ scan: JSONValue) -> JSONValue {
        scan.mapped { network in
            guard network["BSSID"] != nil, let ssid = network["SSID"]?.stringValue, ssid.hasPrefix("Network "),
                let number = Int(ssid.dropFirst("Network ".count)), number > 0
            else { return network }
            return network.setting("SSID", .string(neighbours[(number - 1) % neighbours.count]))
        }
    }

    /// Lists without the recorded devices that aren't the household's, e.g. their fixed addresses.
    static func withoutDropped(_ value: JSONValue, keeping kept: Set<String>) -> JSONValue {
        guard case .array(let items) = value else { return value }
        return .array(
            items.filter { item in
                let mac = item["Key"]?.stringValue ?? item["MACAddress"]?.stringValue?.uppercased()
                guard let mac, mac.hasPrefix("02:00:00:00:00:") else { return true }
                return kept.contains(mac)
            })
    }

    static func edited(_ device: JSONValue, as member: Member, now: Date) -> JSONValue {
        var object = device.objectValue ?? [:]
        object["Name"] = .string(member.name)
        object["Names"] = [["Id": "webui", "Name": .string(member.name), "Source": "webui", "Suffix": ""]]
        object["DeviceType"] = .string(member.type)
        object["DeviceTypes"] = [["Id": "webui", "Source": "webui", "Type": .string(member.type)]]
        object["Manufacturer"] = .string(member.manufacturer)
        object["Manufacturers"] = [
            ["Id": "dil", "Priority": 30, "Source": "dil", "Value": .string(member.manufacturer)]
        ]
        if let address = member.address { setAddress(address, in: &object) }
        if let totals = usage[member.mac] {
            // From the device's side: what it received is what it downloaded (04 › Directions, S13).
            object["Bandwidth"] = .array(
                zip(["Last1Day", "Last1Week", "Last1Month"], totals).map { id, amount in
                    ["Id": .string(id), "RxBytes": .int(amount.down), "TxBytes": .int(amount.up)]
                })
        }
        if let firstSeen = member.firstSeen {
            object["FirstSeen"] = .string(now.addingTimeInterval(-firstSeen).formatted(.iso8601))
        }
        switch member.link {
        case .asRecorded:
            break
        case .offline(let seen):
            object["Active"] = false
            object["LastConnection"] = .string(now.addingTimeInterval(-seen).formatted(.iso8601))
        case .wifi(let interface, let band, let address, let signal, let width, let since):
            object["Active"] = true
            object["InterfaceName"] = .string(interface)
            object["Layer2Interface"] = .string(interface.uppercased())
            object["OperatingFrequencyBand"] = .string(band)
            object["SignalStrength"] = .int(signal)
            object["AvgSignalStrengthByChain"] = .int(signal - 2)
            object["SignalNoiseRatio"] = .int(signal + 95)
            object["OperatingStandard"] = "ax"
            object["LinkBandwidth"] = .string(width)
            object["LastConnection"] = .string(now.addingTimeInterval(-since).formatted(.iso8601))
            setAddress(address, in: &object)
        }
        return .object(object)
    }

    static func setAddress(_ address: String, in object: inout [String: JSONValue]) {
        object["IPAddress"] = .string(address)
        object["IPAddressSource"] = "DHCP"
        object["IPv4Address"] = [
            [
                "Address": .string(address), "AddressSource": "DHCP",
                "Id": .string(address.replacingOccurrences(of: ".", with: "_")), "Reserved": false,
                "Scope": "global", "Status": "reachable",
            ]
        ]
    }

    // MARK: - Answers

    /// What's different in the household from the recording, for each function.
    static func household(
        _ function: String, _ arguments: [String: JSONValue], _ answer: JSONValue, now: Date, calendar: Calendar
    ) -> JSONValue {
        switch function {
        case "wifi.summary":
            guard let accessPoints = answer["status"]?["wlanvap"]?.objectValue else { return answer }
            let updated = Dictionary(uniqueKeysWithValues: accessPoints.map { ($0, wifiAccessPoint($0, $1)) })
            return answer.setting(path: ["status", "wlanvap"], .object(updated))
        case "wifi.ssid":
            return answer.mapped { network in
                guard network["PassPhrase"] != nil, let group = network["GroupName"]?.stringValue else {
                    return network
                }
                return network.setting("PassPhrase", .string(group == "guest" ? guestPassword : homePassword))
            }
        case "wifi.guest":
            // On for 4 hours since an hour ago: the timer counts down from 3 hours (`workedOut(_:)`).
            let end = Int64(now.timeIntervalSince1970) + 3 * 3600
            return answer.setting(path: ["data", "ActivationTimeout"], .int(end))
        case "wifi.activation_timer":
            return ["status": 10_800]
        case "lan.ethernet_port":
            // Noah's iPad is on Wi-Fi.
            return answer.mapped { value in
                guard case .array(let links) = value else { return value }
                return .array(links.filter { $0["Key"]?.stringValue != "02:00:00:00:00:0C" })
            }
        case "scheduler.complete_schedules" where arguments["schedule_type"]?.stringValue == "ToD":
            let schedules = deviceSchedules(now: now, calendar: calendar)
            return ["data": ["scheduleInfo": .array(schedules.map(\.value))], "status": true]
        case "scheduler.device_schedule":
            guard let mac = arguments["mac"]?.stringValue,
                let schedule = deviceSchedules(now: now, calendar: calendar).first(where: { $0.key == mac })
            else { return answer }
            return ["data": ["scheduleInfo": schedule.value], "status": true]
        case "mst.get":
            let ids = devices.map { $0.replacingOccurrences(of: ":", with: "").lowercased() }
            return ["data": ["ids": .array(ids.map(JSONValue.string))], "status": .null]
        case "mst.config":
            guard let limit = timeLimit(arguments["id"]?.stringValue) else { return answer }
            let allowed = JSONValue.object(
                Dictionary(uniqueKeysWithValues: Weekday.allCases.map { ($0.routerKey, JSONValue(limit.minutes($0))) }))
            return answer.setting(path: ["data", "allowedTime"], allowed)
                .setting(path: ["data", "enable"], true).setting(path: ["data", "status"], "Active")
        case "mst.stats":
            guard let limit = timeLimit(arguments["id"]?.stringValue) else { return answer }
            let today = limit.minutes(Weekday(of: now, calendar: calendar))
            let used = min(limit.used, today)
            return [
                "data": [
                    "consumed": JSONValue(used), "enable": true, "left": JSONValue(today - used), "status": "Active",
                ],
                "status": .null,
            ]
        case "wireguard.server_status":
            return answer.mapped { server in
                guard server["ListenPort"] != nil else { return server }
                return server.setting("Enable", true).setting("Status", "Enabled")
            }
        case "firewall.port_forwarding":
            // The VPN is on, so no rule may send its port to a device (08 › H23). The Raspberry Pi opened a port
            // itself, with UPnP.
            return answer.mapped { rule in
                guard rule["Id"] == "webui_wireguard" else { return rule }
                return rule.setting("Enable", false).setting("Status", "Disabled")
            }
            .setting(path: ["status", "upnp_32400"], upnpRule)
        case "dns.user":
            // A Pi-hole on the Raspberry Pi; over IPv6, devices ask the router.
            return answer.setting(path: ["status", "DNSServers"], "192.168.0.53")
        case "dns.user_ipv6":
            return answer.setting(path: ["status", "DNSServers"], "")
        case "firewall.status":
            return answer.setting(path: ["status", "UpnpPortForwardingEnable"], true)
                .setting(path: ["status", "UpnpPortForwardingStatus"], true)
        case "wireguard.client_status" where arguments["alias"]?.stringValue == "Thomas-Laptop":
            let connected = 3 * hour + 21 * 60
            return answer.mapped { stats in
                guard stats["Connected"] != nil else { return stats }
                return stats.setting("Connected", true).setting("ConnectionDuration", JSONValue(Int(connected)))
                    .setting("LastConnectTimestamp", .string(now.addingTimeInterval(-connected).formatted(.iso8601)))
                    .setting("ReceivedBytes", 312_000_000).setting("SentBytes", 1_240_000_000)
            }
        case "wireguard.client_status" where arguments["alias"]?.stringValue == "Anna-iPhone":
            return answer.mapped { stats in
                guard stats["Connected"] != nil else { return stats }
                let last = now.addingTimeInterval(-(2 * day + 3 * hour))
                return stats.setting("LastConnectTimestamp", .string(last.formatted(.iso8601)))
            }
        case "wireguard.clients":
            // The key of the configuration that this iPhone kept (`DemoRouter.vpnConfiguration(of:)`).
            guard var clients = answer["status"]?.objectValue else { return answer }
            for (path, client) in clients where client["Alias"]?.stringValue == vpnDeviceAddedHere {
                let key = DemoRouter.number(in: path).map(DemoRouter.vpnPrivateKey)
                    .flatMap(InternetBox.WireGuard.publicKey(ofPrivateKey:))
                clients[path] = client.setting("PublicKey", key.map(JSONValue.string) ?? "")
            }
            return answer.setting("status", .object(clients))
        default:
            return answer
        }
    }

    /// An access point's settings: the household's passwords and how many devices are on it.
    static func wifiAccessPoint(_ name: String, _ settings: JSONValue) -> JSONValue {
        let guest = settings["SSID"]?.stringValue == names["Network 2"]
        let devices: [String: Int] = ["wl0": 2, "wl1": 3, "wlguest2": 1]
        var updated = settings.setting(
            path: ["Security", "KeyPassPhrase"], .string(guest ? guestPassword : homePassword))
        if let count = devices[name] {
            updated = updated.setting("ActiveAssociatedDeviceNumberOfEntries", .init(count))
        }
        return updated
    }

    // MARK: - Schedules and time limits

    /// A schedule's blocked periods: `start` to `end` hours on every day, split at the week's end.
    static func everyDay(from start: Int, to end: Int) -> [Schedule.Period] {
        let length = ((end - start + 24) % 24) * 3600
        return (0..<7).flatMap { day -> [Schedule.Period] in
            let begin = day * WeekTime.day + start * 3600
            guard begin + length > WeekTime.week else { return [Schedule.Period(begin: begin, end: begin + length)] }
            return [
                Schedule.Period(begin: begin, end: WeekTime.week),
                Schedule.Period(begin: 0, end: begin + length - WeekTime.week),
            ]
        }.sorted { $0.begin < $1.begin }
    }

    /// The devices' schedules, as `getCompleteSchedules` lists them, with the state at `now`.
    static func deviceSchedules(now: Date, calendar: Calendar) -> [(key: String, value: JSONValue)] {
        let allWeek = [Schedule.Period(begin: 0, end: WeekTime.week)]
        let schedules: [(mac: String, periods: [Schedule.Period], override: String, isEnabled: Bool)] = [
            ("02:00:00:00:00:02", allWeek, "", true),  // the Switch, blocked all week
            ("02:00:00:00:00:04", allWeek, "Enable", true),  // the kids' TV, allowed until set back
            ("02:00:00:00:00:05", WeekGrid(.schoolNights).periods, "", false),  // Lena's laptop, off in the holidays
            ("02:00:00:00:00:06", everyDay(from: 21, to: 7), "", true),  // Lena's iPad, every night
            ("02:00:00:00:00:0C", everyDay(from: 22, to: 0), "", true),  // Noah's iPad
        ]
        let seconds = WeekTime.seconds(of: now, calendar: calendar)
        return schedules.map { mac, periods, override, isEnabled in
            let schedule = Schedule(id: mac, isEnabled: isEnabled, periods: periods)
            let blocked = override.isEmpty ? schedule.span(containing: seconds) != nil : override == "Disable"
            let json: JSONValue = [
                "ID": .string(mac), "base": "Weekly", "def": "Enable", "device": "LOCAL", "enable": .bool(isEnabled),
                "name": "", "override": .string(override),
                "schedule": .array(
                    periods.map { ["begin": JSONValue($0.begin), "end": JSONValue($0.end), "state": "Disable"] }),
                "stateMode": "Default", "target": ["LOCAL"], "temporaryOverride": false,
                // One that's off has its default (03 › Quirks to keep).
                "value": isEnabled && blocked ? "Disable" : "Enable",
            ]
            return (mac, json)
        }
    }

    /// The devices blocked at `now`: by their schedule, or by a daily time limit that's used up.
    static func blocked(now: Date, calendar: Calendar) -> Set<String> {
        let scheduled = deviceSchedules(now: now, calendar: calendar).filter { $0.value["value"] == "Disable" }
        let usedUp = members.map(\.mac).filter { mac in
            guard let limit = timeLimit(mac.replacingOccurrences(of: ":", with: "").lowercased()) else { return false }
            return limit.used >= limit.minutes(Weekday(of: now, calendar: calendar))
        }
        return Set(scheduled.map(\.key) + usedUp)
    }

    struct Limit {
        var weekdays: Int
        var weekend: Int
        /// Minutes used today.
        var used: Int

        func minutes(_ day: Weekday) -> Int { day.isWeekend ? weekend : weekdays }
    }

    /// The kids' daily time limits: Lena's hour is used up, Noah has some left.
    static func timeLimit(_ id: String?) -> Limit? {
        switch id {
        case "020000000006": Limit(weekdays: 60, weekend: 60, used: 60)
        case "02000000000c": Limit(weekdays: 120, weekend: 240, used: 45)
        default: nil
        }
    }
}

extension DemoRouter {
    /// The demo: the recorded Internet Box 4 as the Müllers' router at `now` (`DemoHousehold`), with their traffic
    /// from then on (`DemoTraffic`). Its clock starts at `now` and runs.
    public static func household(now: Date = .now, calendar: Calendar = .current) throws -> DemoRouter {
        let started = ContinuousClock.now
        return try household(now: now, calendar: calendar) {
            let elapsed = (ContinuousClock.now - started).components
            return now.addingTimeInterval(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
        }
    }

    /// The demo with its own clock and way of waiting, for tests.
    static func household(
        now: Date, calendar: Calendar, clock: @escaping @Sendable () -> Date,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) throws -> DemoRouter {
        DemoRouter(
            fixture: DemoHousehold.apply(to: try bundledFixture(), now: now, calendar: calendar),
            traffic: .household(start: now, blocked: DemoHousehold.blocked(now: now, calendar: calendar)),
            clock: clock, sleep: sleep, calendar: calendar)
    }
}

extension JSONValue {
    /// The value with `transform` applied to every value in it, the innermost first.
    func mapped(_ transform: (JSONValue) -> JSONValue) -> JSONValue {
        switch self {
        case .array(let items): transform(.array(items.map { $0.mapped(transform) }))
        case .object(let object): transform(.object(object.mapValues { $0.mapped(transform) }))
        default: transform(self)
        }
    }

    /// An object with `value` at `key`; anything else as it is.
    func setting(_ key: String, _ value: JSONValue) -> JSONValue {
        guard var object = objectValue else { return self }
        object[key] = value
        return .object(object)
    }

    /// An object with `value` at `path`, where every object on the way exists.
    func setting(path: [String], _ value: JSONValue) -> JSONValue {
        guard let key = path.first else { return value }
        guard let child = self[key] else { return path.count == 1 ? setting(key, value) : self }
        return setting(key, child.setting(path: Array(path.dropFirst()), value))
    }
}
