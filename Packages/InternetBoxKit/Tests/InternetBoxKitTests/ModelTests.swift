import Foundation
import Testing

@testable import InternetBoxKit

/// The logic the screens use: signal and health words, schedules, time limits, model names, why the router started.
@Suite("Models")
struct ModelTests {
    /// Monday 2026-11-23 00:00 in UTC.
    static let monday = Date(timeIntervalSince1970: 1_795_392_000)
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static func at(_ day: Weekday, _ hour: Int, _ minute: Int = 0) -> Int {
        day.rawValue * WeekTime.day + hour * 3600 + minute * 60
    }

    /// Blocked periods in the router's format: those past Sunday midnight split, sorted (scheduler.py:
    /// _blocked_periods).
    static func schedule(_ periods: [(Int, Int)], enabled: Bool = true, value: String = "Enable") -> Schedule {
        var split: [Schedule.Period] = []
        for (begin, end) in periods {
            if begin > end {
                split += [Schedule.Period(begin: begin, end: WeekTime.week), Schedule.Period(begin: 0, end: end)]
            } else {
                split.append(Schedule.Period(begin: begin, end: end))
            }
        }
        return Schedule(id: "AA:BB:CC:DD:EE:FF", isEnabled: enabled, periods: split.sorted { $0.begin < $1.begin })
    }

    static let schoolNights = schedule(
        [Weekday.sunday, .monday, .tuesday, .wednesday, .thursday].map { day in
            (at(day, 21), at(day.next, 7) % WeekTime.week)
        })

    @Test("Wi-Fi signal words (08 › Q5)")
    func signalWords() {
        let words = [-40, -55, -56, -67, -68, -75, -76, -90].map { SignalQuality(dBm: Int64($0)) }
        #expect(words == [.excellent, .excellent, .good, .good, .fair, .fair, .weak, .weak])
        #expect(SignalQuality.weak < .excellent)
    }

    @Test("Fibre signal words (08 › Q4)")
    func fibreWords() {
        let words = [-5.0, -7.9, -8, -17.471, -24, -24.1, -27, -27.1, -30].map(FibreSignal.init(receivedPowerDBm:))
        #expect(words == [.tooStrong, .tooStrong, .good, .good, .good, .fair, .fair, .weak, .weak])
    }

    @Test("Hot when thermal mitigation is on or a sensor is above 85 °C (08 › Q7)")
    func temperatureWords() {
        func sensor(_ celsius: Double, enabled: Bool = true) -> TemperatureSensor {
            TemperatureSensor(name: "cpu", json: ["Value": .double(celsius), "Enable": .bool(enabled)])
        }
        let off = ThermalMitigation(json: ["Status": "Disabled"])
        #expect(TemperatureLevel(sensors: [sensor(54), sensor(85)], mitigation: off) == .normal)
        #expect(TemperatureLevel(sensors: [sensor(54), sensor(85.5)], mitigation: off) == .hot)
        #expect(TemperatureLevel(sensors: [sensor(90, enabled: false)], mitigation: off) == .normal)
        #expect(
            TemperatureLevel(sensors: [sensor(40)], mitigation: ThermalMitigation(json: ["Status": "Mitigation"]))
                == .hot)
        // The router's web page shows it only for "Mitigation": anything else isn't hot.
        #expect(!ThermalMitigation(json: ["Status": "Level1"]).isOn)
        #expect(TemperatureLevel(sensors: [], mitigation: nil) == .normal)
        #expect([sensor(40), sensor(58), sensor(90, enabled: false)].hottest?.celsius == 58)
    }

    @Test("Whether the internet works: the web interface's rule")
    func internetWorks() {
        func wan(_ link: String, _ state: String, _ proto: String = "dhcp", ip: String? = nil) -> WANStatus {
            var json: [String: JSONValue] = ["LinkState": .string(link), "ConnectionState": .string(state)]
            json["Protocol"] = .string(proto)
            if let ip { json["IPAddress"] = .string(ip) }
            return WANStatus(json: .object(json))
        }
        #expect(wan("up", "Bound").isConnected)
        #expect(wan("up", "Connected", "ppp").isConnected)
        #expect(wan("up", "Renewing").isConnected)
        #expect(!wan("up", "Renewing", "ppp").isConnected)
        #expect(!wan("down", "Bound").isConnected)
        #expect(!wan("up", "Idle").isConnected)
        #expect(!wan("up", "Bound", ip: "0.0.0.0").isConnected)
    }

    @Test("Days of the week, Monday first")
    func weekdays() {
        #expect(Weekday(of: Self.monday, calendar: Self.utc) == .monday)
        #expect(Weekday(of: Self.monday.addingTimeInterval(6 * 86_400 + 3600), calendar: Self.utc) == .sunday)
        #expect(Weekday.monday.calendarWeekday == 2)
        #expect(Weekday.sunday.calendarWeekday == 1)
        #expect(Weekday.sunday.next == .monday)
        #expect(Weekday.monday.previous == .sunday)
        let runs = Weekday.runs(of: [.sunday, .monday, .tuesday, .wednesday, .thursday])
        #expect(runs == [Weekday.ClosedRun(first: .sunday, last: .thursday)])
        #expect(runs[0].count == 5)
        #expect(
            Weekday.runs(of: [.monday, .wednesday, .thursday, .saturday]) == [
                Weekday.ClosedRun(first: .monday, last: .monday),
                Weekday.ClosedRun(first: .wednesday, last: .thursday),
                Weekday.ClosedRun(first: .saturday, last: .saturday),
            ])
        #expect(Weekday.runs(of: Set(Weekday.allCases)) == [Weekday.ClosedRun(first: .monday, last: .sunday)])
        #expect(Weekday.runs(of: []).isEmpty)
    }

    @Test("Times in schedules: seconds since Monday 00:00")
    func weekTime() throws {
        let wednesdayNoon = Self.monday.addingTimeInterval(2 * 86_400 + 12 * 3600)
        #expect(WeekTime.seconds(of: wednesdayNoon, calendar: Self.utc) == Self.at(.wednesday, 12))
        let next = try #require(WeekTime.date(at: Self.at(.wednesday, 21), after: wednesdayNoon, calendar: Self.utc))
        #expect(next == Self.monday.addingTimeInterval(2 * 86_400 + 21 * 3600))
        let nextWeek = try #require(WeekTime.date(at: Self.at(.monday, 7), after: wednesdayNoon, calendar: Self.utc))
        #expect(nextWeek == Self.monday.addingTimeInterval(7 * 86_400 + 7 * 3600))
        let earlierToday = try #require(
            WeekTime.date(at: Self.at(.wednesday, 7), after: wednesdayNoon, calendar: Self.utc))
        #expect(earlierToday == Self.monday.addingTimeInterval(9 * 86_400 + 7 * 3600))
        #expect(
            WeekTime.date(at: WeekTime.week, after: wednesdayNoon, calendar: Self.utc)
                == nextWeek.addingTimeInterval(-7 * 3600))
    }

    @Test("School nights: across midnight, and across the week's end")
    func schoolNights() throws {
        let schedule = Self.schoolNights
        #expect(schedule.periods.first == Schedule.Period(begin: 0, end: Self.at(.monday, 7)))
        #expect(schedule.periods.last == Schedule.Period(begin: Self.at(.sunday, 21), end: WeekTime.week))
        #expect(schedule.spans.count == 5, "the periods at the week's end are joined")
        #expect(!schedule.blocksAllWeek)
        #expect(schedule.span(containing: Self.at(.sunday, 23)) == schedule.span(containing: Self.at(.monday, 1)))
        #expect(schedule.span(containing: Self.at(.monday, 12)) == nil)

        guard case .parts(let parts) = schedule.summary else {
            Issue.record("Expected parts, got \(schedule.summary)")
            return
        }
        #expect(parts.count == 1)
        let part = try #require(parts.first)
        #expect(part.days == [.monday, .tuesday, .wednesday, .thursday, .sunday])
        #expect(Weekday.runs(of: Set(part.days)) == [Weekday.ClosedRun(first: .sunday, last: .thursday)])
        #expect(part.start == 21 * 60)
        #expect(part.end == 7 * 60)
        #expect(part.endsNextDay)
        #expect(part.endDay == nil)

        #expect(schedule.nextChange(after: Self.at(.wednesday, 12)) == Self.at(.wednesday, 21))
        #expect(schedule.nextChange(after: Self.at(.wednesday, 22)) == Self.at(.thursday, 7))
        #expect(schedule.nextChange(after: Self.at(.sunday, 23)) == Self.at(.monday, 7))
        #expect(schedule.nextChange(after: Self.at(.friday, 12)) == Self.at(.sunday, 21))
    }

    @Test("All week, every day, a weekend, nothing")
    func otherSchedules() throws {
        let allWeek = Self.schedule([(0, WeekTime.week)])
        #expect(allWeek.blocksAllWeek)
        #expect(allWeek.summary == .allWeek)
        #expect(allWeek.nextChange(after: 0) == nil)

        let everyNight = Self.schedule(Weekday.allCases.map { (Self.at($0, 22), Self.at($0, 24)) })
        guard case .parts(let parts) = everyNight.summary else {
            Issue.record("Expected parts")
            return
        }
        #expect(parts.map(\.days) == [Weekday.allCases])
        #expect(parts.first?.start == 22 * 60)
        #expect(parts.first?.end == 24 * 60)
        #expect(parts.first?.endsNextDay == false)

        let weekend = Self.schedule([(Self.at(.friday, 18), Self.at(.monday, 7))])
        guard case .parts(let weekendParts) = weekend.summary else {
            Issue.record("Expected parts")
            return
        }
        let part = try #require(weekendParts.first)
        #expect(weekendParts.count == 1)
        #expect(part.days == [.friday])
        #expect(part.start == 18 * 60)
        #expect(part.end == 7 * 60)
        #expect(part.endDay == .monday)

        #expect(Self.schedule([]).summary == .nothing)
        #expect(Schedule.single(in: false) == nil, "a device without a schedule")
    }

    @Test("Blocked now, and overrides (03 › Quirks to keep)")
    func overrides() {
        func schedule(_ json: [String: JSONValue]) -> Schedule {
            var info: [String: JSONValue] = [
                "ID": "AA:BB:CC:DD:EE:FF", "enable": true, "schedule": [], "value": "Enable",
            ]
            info.merge(json) { $1 }
            return Schedule(json: .object(info))
        }
        #expect(schedule(["value": "Disable"]).isBlockingNow)
        #expect(!schedule(["value": "Disable", "enable": false]).isBlockingNow)
        #expect(schedule(["override": ""]).override == .none)
        #expect(schedule(["override": "Enable"]).override == .allow)
        #expect(schedule(["override": "Disable", "value": "Disable"]).override == .block)
        #expect(schedule(["temporaryOverride": true]).override == .allowUntilNextChange)
        #expect(schedule(["temporaryOverride": true, "value": "Disable"]).override == .blockUntilNextChange)
        let periods = schedule([
            "schedule": [["begin": 0, "end": 3600, "state": "Disable"], ["begin": 7200, "end": 3600]]
        ])
        #expect(periods.periods == [Schedule.Period(begin: 0, end: 3600)], "only blocked periods that make sense")
    }

    @Test("Daily time limits: 1440 minutes on every day is no limit (01 › Devices)")
    func timeLimits() {
        func limit(_ minutes: [Int], enabled: Bool = true) -> TimeLimit {
            let days = Dictionary(
                uniqueKeysWithValues: zip(Weekday.allCases, minutes).map { ($0.routerKey, JSONValue.int(Int64($1))) })
            return TimeLimit(
                json: ["allowedTime": .object(days), "enable": .bool(enabled), "subject": "MAC:aa:bb:cc:dd:ee:ff"])
        }
        #expect(limit(Array(repeating: 1440, count: 7)).summary == .noLimit)
        #expect(!limit(Array(repeating: 1440, count: 7)).hasLimit)
        #expect(limit(Array(repeating: 120, count: 7)).summary == .everyDay(minutes: 120))
        #expect(
            limit([120, 120, 120, 120, 120, 240, 240]).summary == .weekdaysAndWeekend(weekdays: 120, weekend: 240))
        #expect(
            limit([1440, 1440, 1440, 1440, 1440, 240, 240]).summary == .weekdaysAndWeekend(weekdays: 1440, weekend: 240)
        )
        #expect(limit([60, 120, 60, 120, 60, 240, 240]).summary == .perDay([60, 120, 60, 120, 60, 240, 240]))
        #expect(limit(Array(repeating: 120, count: 7)).mac == "AA:BB:CC:DD:EE:FF")
        #expect(TimeLimit(json: [:]).summary == .noLimit, "days without a limit have the whole day")
        #expect(TimeLimit.ids(in: ["ids": ["aabbccddeeff"]]) == ["aabbccddeeff"])
        #expect(TimeLimitUse(json: ["consumed": 15, "left": 0, "enable": true]).isUsedUp)
        #expect(!TimeLimitUse(json: ["consumed": 15, "left": 0, "enable": false]).isUsedUp)
    }

    @Test("Router models in the app's words (01 › Names and icons)")
    func modelNames() {
        #expect(RouterModelName.display("IB4-00") == "Internet-Box 4")
        #expect(RouterModelName.display("IB5-P-00") == "Internet-Box 5 Pro")
        #expect(RouterModelName.display("ib3-12") == "Internet-Box 3")
        #expect(RouterModelName.display("IB10-01") == "Internet-Box 10")
        // An Internet Box 2 (firmware 14.40.10): not a Pro.
        #expect(RouterModelName.display("SG2-NP-00") == "Internet-Box 2")
        #expect(RouterModelName.display("SGX-00") == "SGX-00")
        #expect(RouterModelName.display("IBX-00") == "IBX-00")
        #expect(RouterModelName.display("Wingo Box") == "Wingo Box")
        #expect(RouterModelName.display("") == nil)
        #expect(RouterModelName.display(nil) == nil)
    }

    @Test("The tested models are those 00 › Supported routers marks as tested")
    func testedModels() throws {
        let overview = GoldenRequests.fileURL.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs/00-overview.md")
        let table = try String(contentsOf: overview, encoding: .utf8)
            .components(separatedBy: "## Supported routers")[1]
            .components(separatedBy: "\n\n")[2]
        // | Internet Box 4 | `IB4-00` | ✅ | ✅ | 15.21.36 |
        let tested = table.split(separator: "\n").compactMap { row -> String? in
            let cells = row.split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 5, cells[4] == "✅" else { return nil }
            return cells[2].trimmingCharacters(in: CharacterSet(charactersIn: "`"))
        }
        #expect(Set(tested) == RouterModelName.tested)
        #expect(RouterModelName.isTested("IB4-00"))
        #expect(RouterModelName.isTested("ib5-p-00"))
        #expect(!RouterModelName.isTested("SG2-NP-00"))
        #expect(!RouterModelName.isTested(nil))
    }

    @Test("Why the router started, from the boot history")
    func bootCauses() {
        func record(_ number: Int, _ reason: String, shutdown: String = "") -> BootRecord {
            BootRecord(
                number: number,
                json: [
                    "BootDate": "2026-11-19T17:25:08Z", "BootReason": .string(reason),
                    "ShutdownDate": shutdown.isEmpty ? "0001-01-01T00:00:00Z" : "2026-11-19T17:24:33Z",
                    "ShutdownReason": .string(shutdown),
                ])
        }
        let history = [
            record(1, "POR", shutdown: "Upgrade"), record(2, "Watchdog", shutdown: "Netzli"), record(3, "NMC"),
            record(4, "POR"), record(5, "Watchdog"), record(6, "Something"),
        ]
        #expect(history[0].cause(in: history) == .powerCut)
        #expect(history[1].cause(in: history) == .firmwareUpdate)
        #expect(history[2].cause(in: history) == .restart(by: "Netzli"))
        #expect(history[3].cause(in: history) == .powerCut)
        #expect(history[4].cause(in: history) == .watchdog)
        #expect(history[5].cause(in: history) == .unknown)
        #expect(history[3].shutdownDate == nil, "0001-01-01 means none")
        #expect(history[2].bootDate != nil)
    }

    @Test("IP address conflicts, as the web interface reads them")
    func ipConflicts() {
        #expect(IPConflict.list(in: [:]).isEmpty)
        let conflicts = IPConflict.list(in: ["192.168.1.20": ["AA:BB:CC:DD:EE:01", "AA:BB:CC:DD:EE:02"], "x": "AA:BB"])
        #expect(conflicts.map(\.address) == ["192.168.1.20", "x"])
        #expect(conflicts.map(\.devices) == [["AA:BB:CC:DD:EE:01", "AA:BB:CC:DD:EE:02"], ["AA:BB"]])
    }

    @Test("Input checks: time limit IDs, DHCP pools, lights")
    func inputChecks() throws {
        #expect(try InternetBox.MST.id(mac: "AA-BB-CC-DD-EE-FF") == "aabbccddeeff")
        #expect(throws: RouterError.self) { try InternetBox.MST.id(mac: "not a MAC") }
        #expect(try InternetBox.DHCP.Pool(checking: "guest") == .guest)
        #expect(throws: RouterError.self) { try InternetBox.DHCP.Pool(checking: "office") }
        #expect(try InternetBox.LED.Light(checking: "status") == .status)
        #expect(try InternetBox.LED.Light(checking: "WIRELESS") == .wireless)
        #expect(throws: RouterError.self) { try InternetBox.LED.Light(checking: "power") }
    }

    @Test("Ports, and the port forwarding rules that take a UDP port (firewall.py: _port_range, _forwards_udp)")
    func ports() throws {
        let range = InternetBox.Firewall.portRange
        #expect(try range("443") == 443...443)
        #expect(try range(" 8000 - 8010 ") == 8000...8010)
        #expect(try range("1-65535") == 1...65535)
        for wrong in ["", "0", "65536", "8010-8000", "8000-8000", "80,443", "port", "123456", "٤٤٣", "-443"] {
            #expect(throws: RouterError.self, "\(wrong)") { try range(wrong) }
        }
        #expect(InternetBox.Firewall.ports(51820) == 51820...51820)
        #expect(InternetBox.Firewall.ports("51000-52000") == 51000...52000)
        #expect(InternetBox.Firewall.ports(nil) == nil)
        #expect(InternetBox.Firewall.ports(true) == nil)
        #expect(InternetBox.Firewall.ports("") == nil)

        let rule: JSONValue = [
            "Id": "upnp_console", "Description": "", "Origin": "upnp", "Enable": true, "Protocol": 17,
            "ExternalPort": "51000-52000", "InternalPort": "51820", "DestinationIPAddress": "192.168.1.30",
            "SourcePrefix": "198.51.100.0/24",
        ]
        func changed(_ key: String, _ value: JSONValue) -> JSONValue {
            .object((rule.objectValue ?? [:]).merging([key: value]) { $1 })
        }
        let decoded = PortForwardingRule(id: "upnp_console", json: rule)
        #expect(decoded.name == "upnp_console", "no description: its ID")
        #expect(decoded.origin == .upnp)
        #expect(decoded.isShownOnWebPage)
        #expect(decoded.forwardsUDP && !decoded.forwardsTCP)
        #expect(decoded.externalPorts == 51000...52000)
        #expect(decoded.sourcePrefix == "198.51.100.0/24")
        for port in [51000, 51820, 52000] {
            #expect(decoded.forwards(udpPort: port))
            #expect(InternetBox.Firewall.forwardsUDP(rule, port: port))
        }
        #expect(!decoded.forwards(udpPort: 52001))
        #expect(!InternetBox.Firewall.forwardsUDP(rule, port: 52001))
        for other in [changed("Enable", false), changed("Protocol", "6"), changed("ExternalPort", "x")] {
            #expect(!PortForwardingRule(id: "upnp_console", json: other).forwards(udpPort: 51820))
            #expect(!InternetBox.Firewall.forwardsUDP(other, port: 51820))
        }
        #expect(InternetBox.Firewall.forwardsUDP(changed("Protocol", "6,17"), port: 51820))
        #expect(PortForwardingRule(id: "x", json: ["Origin": "router"]).origin == nil)

        let message = InternetBox.Firewall.wireGuardPortTaken(
            [rule, ["Id": "webui_wireguard", "Description": "wireguard", "DestinationIPAddress": "192.168.1.20"]],
            port: 51820)
        #expect(
            message
                == "The VPN needs UDP port 51820, but port forwarding sends it to a device: “upnp_console” to 192.168.1.30, which the device opened itself with UPnP; “wireguard” to 192.168.1.20. The router doesn't reliably refuse this: the VPN or the rules may stop working without an error. Turn the rules off first. A device that opened the port itself may open it again while UPnP is on."
        )
    }

    @Test("Fixed IP addresses are checked before they're sent (01 › Devices)")
    func fixedAddresses() throws {
        let home = try #require(
            LANAddress(json: ["Address": "192.168.0.254", "Netmask": "255.255.255.0"]).network)
        let leases = [StaticLease(mac: "02:00:00:00:00:0D", ipAddress: "192.168.0.31")]
        func check(_ ip: String, mac: String = "02:00:00:00:00:0e") -> FixedAddressProblem? {
            FixedAddressProblem.check(ip, mac: mac, network: home, leases: leases)
        }
        #expect(check("192.168.0.20") == nil)
        #expect(check(" 192.168.0.20 ") == nil)
        #expect(check("192.168.0.31", mac: "02:00:00:00:00:0d") == nil, "the device's own")
        #expect(check("192.168.0.31") == .taken(by: "02:00:00:00:00:0D"))
        #expect(check("192.168.0.254") == .routerAddress)
        #expect(check("192.168.0.0") == .networkAddress)
        #expect(check("192.168.0.255") == .networkAddress)
        #expect(check("192.168.1.60") == .outsideNetwork)
        #expect(check("192.168.0") == .notAnAddress)
        #expect(check("192.168.0.300") == .notAnAddress)
        #expect(check("") == .notAnAddress)

        let guest = GuestNetwork(json: [:]).network
        #expect(FixedAddressProblem.check("10.128.4.20", mac: "02:00:00:00:00:0F", network: guest, leases: []) == nil)
        #expect(
            FixedAddressProblem.check("10.128.0.1", mac: "02:00:00:00:00:0F", network: guest, leases: [])
                == .routerAddress)
        #expect(
            FixedAddressProblem.check("192.168.0.20", mac: "02:00:00:00:00:0F", network: guest, leases: [])
                == .outsideNetwork)
    }

    @Test("The guest Wi-Fi's timer, as an Internet Box 4 answers it: the seconds left, and when it ends (08 › H25)")
    func guestTimer() {
        #expect(GuestNetwork.secondsLeft(in: 0) == 0)
        #expect(GuestNetwork.secondsLeft(in: 3595) == 3595)
        #expect(GuestNetwork.secondsLeft(in: .null) == 0)
        let on = GuestNetwork(json: ["Enable": true, "Status": "Enabled", "ActivationTimeout": 1_796_176_789])
        #expect(on.turnsOffAt == Date(timeIntervalSince1970: 1_796_176_789))
        #expect(GuestNetwork(json: ["Enable": true, "Status": "Enabled", "ActivationTimeout": 0]).turnsOffAt == nil)
    }

    @Test("A guest Wi-Fi timer that has run out: the router refuses to read it, which is no timer (08 › H25)")
    func guestTimerRanOut() async throws {
        let router = FakeRouter()
        // As an Internet Box 4 (15.21.36) answered on 2026-12-04, a day after its timer ran out.
        await router.set { _, _ in
            .json(
                [
                    "status": .null,
                    "errors": [
                        ["error": 1_245_187, "description": "Time left is not valid (<0)", "info": ""],
                        ["error": 196_639, "description": "Function execution failed", "info": "getActivationTimer"],
                    ],
                ],
                status: 500)
        }
        let wifi = InternetBox(connection: await router.connection()).wifi
        #expect(try await wifi.guestSecondsLeft() == 0)

        await router.set { _, _ in .json(["status": 3595]) }
        #expect(try await wifi.guestSecondsLeft() == 3595)

        let failed = StubResponse.reason(500, code: 196_639, "Function execution failed", info: "getActivationTimer")
        await router.set { _, _ in failed }
        await #expect(throws: RouterError.self) { try await wifi.guestSecondsLeft() }
    }

    @Test("Wi-Fi names and passwords: the web UI's rules, for the editor's checks (01 › Wi-Fi)")
    func wifiRules() {
        #expect(WiFiNameProblem.check("Müller") == .characters, "no accents")
        #expect(WiFiNameProblem.check("Home 📶") == .characters, "no emoji")
        #expect(WiFiNameProblem.check("x") == .characters)
        #expect(WiFiNameProblem.check(String(repeating: "a", count: 33)) == .characters)
        #expect(WiFiNameProblem.check(" Home") == .spaceAtEnd)
        #expect(WiFiNameProblem.check("Home ") == .spaceAtEnd)
        #expect(WiFiNameProblem.check("My Home-2") == nil)
        #expect(WiFiNameProblem.check(String(repeating: "a", count: 32)) == nil)

        func unmet(_ password: String) -> Set<WiFiPasswordRule> {
            Set(WiFiPasswordRule.allCases.filter { !$0.isMet(by: password) })
        }
        #expect(unmet("Sonnenblume-42").isEmpty)
        #expect(WiFiPasswordRule.allMet(by: "Sonnenblume-42"))
        #expect(unmet("Sonnenblume 42").isEmpty, "a space is a symbol")
        #expect(unmet("Short-1a") == [.length])
        #expect(unmet(String(repeating: "Aa1-", count: 16)) == [.length], "64 characters")
        #expect(unmet("sonnenblume-42") == [.uppercase])
        #expect(unmet("SONNENBLUME-42") == [.lowercase])
        #expect(unmet("Sonnenblume-zz") == [.digit])
        #expect(unmet("Sonnenblume42") == [.symbol])
        #expect(unmet("Willkommen bei Müllers") == [.digit, .plainCharacters], "ü is a symbol, but not plain")
        #expect(unmet("") == [.length, .lowercase, .uppercase, .digit, .symbol])
    }

    @Test("A VPN configuration's public key: X25519, as the router keeps it for the device (07 › P3.8)")
    func vpnPublicKey() {
        // RFC 7748 § 6.1, Alice's keys.
        let privateKey = "dwdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LCo="
        let publicKey = "hSDwCYkwp1R0i33ctD73Wg2/Og0mOBr066SpjqqbTmo="
        #expect(InternetBox.WireGuard.publicKey(ofPrivateKey: privateKey) == publicKey)
        let configuration =
            "[Interface]\nPrivateKey = \(privateKey)\nAddress = 10.0.1.3/32\nDNS = 192.168.1.1\n\n"
            + "[Peer]\nPublicKey = cHVibGljLWtleQ==\nAllowedIPs = 0.0.0.0/0\nEndpoint = 203.0.113.5:51820\n"
        let keyOf = InternetBox.WireGuard.publicKey(ofConfiguration:)
        #expect(keyOf(configuration) == publicKey, "not the router's key")
        #expect(keyOf("[Interface]\r\nPrivateKey=\(privateKey)\r\n") == publicKey)
        #expect(keyOf("[Interface]\nPrivateKey = cHJpdmF0ZS1rZXk=\n") == nil, "11 bytes")
        #expect(keyOf("[Peer]\nPublicKey = \(publicKey)\n") == nil)

        let client = WireGuardClient(alias: "laptop", json: ["Alias": "laptop", "PublicKey": .string(publicKey)])
        #expect(client.publicKey == publicKey)
        #expect(WireGuardClient(alias: "phone", json: ["Alias": "phone", "PublicKey": ""]).publicKey == nil)
        #expect(WireGuardClient(alias: "phone", json: ["Alias": "phone"]).publicKey == nil)
    }

    @Test("The firewall's mode, as the router's web page shows it: by the IPv6 level, without Custom (03)")
    func firewallMode() {
        #expect(FirewallMode.allCases.map(\.level) == [.low, .medium, .high])
        #expect(FirewallMode.allCases.map(\.ipv6Level) == [.off, .medium, .high])
        #expect(FirewallLevels(level: "High", ipv6Level: "High").mode == .strict)
        #expect(FirewallLevels(level: "Low", ipv6Level: "Off").mode == .off)
        #expect(FirewallLevels(level: "Medium", ipv6Level: "Medium").otherIPv4Mode == nil)
        // Set one at a time, e.g. with pyinternetbox: the IPv6 level shows, and the IPv4 one is told apart.
        let mixed = FirewallLevels(level: "High", ipv6Level: "Off")
        #expect(mixed.mode == .off)
        #expect(mixed.otherIPv4Mode == .strict)
        // Custom, either of them, or a level the app doesn't know: no mode.
        #expect(FirewallLevels(level: "Custom", ipv6Level: "High").mode == nil)
        #expect(FirewallLevels(level: "High", ipv6Level: "Custom").mode == nil)
        #expect(FirewallLevels(level: "Medium_High", ipv6Level: "High").mode == nil)
        #expect(FirewallLevels(level: nil, ipv6Level: nil).mode == nil)
        #expect(FirewallLevels(level: "High", ipv6Level: "Custom").otherIPv4Mode == nil)
        #expect(
            FirewallLevels(level: .string("Low"), ipv6Level: .int(3)) == FirewallLevels(level: "Low", ipv6Level: nil))
    }

    @Test(
        "Port forwarding rules: their protocol, and the ports they share with another (the web page forwards each once)"
    )
    func portForwardingRules() {
        func rule(_ protocols: String, _ port: String, enabled: Bool = true) -> PortForwardingRule {
            PortForwardingRule(
                id: "webui_game",
                json: ["Protocol": .string(protocols), "ExternalPort": .string(port), "Enable": .bool(enabled)])
        }
        #expect(rule("6", "80").portProtocol == .tcp)
        #expect(rule("17", "80").portProtocol == .udp)
        #expect(rule("6,17", "80").portProtocol == .both)
        #expect(rule("47", "80").portProtocol == nil)

        let range = rule("17", "27015-27030", enabled: false)
        #expect(range.shares(27030...27040, protocol: .udp), "on or off")
        #expect(range.shares(27000...27015, protocol: .both))
        #expect(!range.shares(27015...27030, protocol: .tcp))
        #expect(!range.shares(27031...27031, protocol: .udp))
        #expect(rule("6,17", "443").shares(443...443, protocol: .tcp))
        #expect(!rule("6", "").shares(443...443, protocol: .tcp), "no port")
    }

    @Test("A rule's checks before it's saved, as the router's web page makes them (03)")
    func portForwardingChecks() {
        let rules = PortForwardingRule.list(in: [
            "webui_ssh": ["Description": "ssh", "Origin": "webui", "Protocol": "6", "ExternalPort": "14999"],
            "webui_1700000000000_1": [
                "Description": "games", "Origin": "webui", "Protocol": "17", "ExternalPort": "27015",
            ],
            "webui_web": ["Description": "web", "Origin": "webui", "SourcePrefix": "198.51.100.0/24", "Protocol": "6"],
            "upnp_3074": ["Description": "Xbox", "Origin": "upnp", "Protocol": "17", "ExternalPort": "3074"],
            "internal_toolkit": ["Origin": "internal", "Protocol": "6", "ExternalPort": "29351", "Enable": false],
            "cwmp_1": ["Origin": "cwmp", "Protocol": "6", "ExternalPort": "8080"],
        ])
        // Changed in place by its name: only a rule whose ID the router made from it, open to every address.
        #expect(rules.filter(\.isEditable).map(\.id) == ["webui_ssh"])

        let check = PortForwardingNameProblem.check
        #expect(check("minecraft", rules) == nil)
        #expect(check(" minecraft ", rules) == nil, "without the spaces at its ends")
        #expect(check(String(repeating: "a", count: 40), rules) == nil)
        for wrong in ["", "   ", String(repeating: "a", count: 41), "Grüezi", "game 🎮", "tab\there"] {
            #expect(check(wrong, rules) == .characters, "\(wrong)")
        }
        #expect(check("ssh", rules) == .taken)
        #expect(check("games", rules) == .taken, "by its name")
        #expect(check("1700000000000_1", rules) == .taken, "by the ID it would get")
        #expect(check("SSH", rules) == nil, "as the web page compares them")

        func sharing(_ ports: ClosedRange<Int>, _ portProtocol: InternetBox.Firewall.PortProtocol) -> String? {
            PortForwardingRule.sharing(ports, protocol: portProtocol, in: rules)?.id
        }
        #expect(sharing(14990...15000, .both) == "webui_ssh")
        #expect(sharing(14999...14999, .udp) == nil)
        #expect(sharing(3074...3074, .udp) == "upnp_3074", "a device's")
        #expect(sharing(29351...29351, .tcp) == "internal_toolkit", "the router's own, off")
        #expect(sharing(8080...8080, .tcp) == nil, "not the provider's")
        #expect(PortForwardingRule.sharing(14999...14999, protocol: .tcp, in: rules, except: "webui_ssh") == nil)

        let ports = InternetBox.Firewall.ports(in:)
        #expect(ports("8000-8010") == .success(8000...8010))
        #expect(ports("http") == .failure(.notAPort))
        #expect(ports("70000") == .failure(.outOfRange))
        #expect(ports("8010-8000") == .failure(.backwards))
    }

    @Test("The DMZ: the web UI's host first")
    func dmzHosts() {
        #expect(DMZHost.list(in: [:]).isEmpty)
        let hosts = DMZHost.list(in: [
            "api": ["DestinationIPAddress": "192.168.1.30", "Enable": false],
            "webui": ["DestinationIPAddress": "192.168.1.20", "SourceInterface": "data"], "odd": "text",
        ])
        #expect(hosts.map(\.id) == ["webui", "api"])
        #expect(hosts.first?.destinationIPAddress == "192.168.1.20")
        #expect(hosts.first?.isEnabled == true, "on, unless it says it's off")
        #expect(hosts.last?.isEnabled == false)
    }
}
