import Foundation
import InternetBoxKit

/// The demo's changes (07 › P3.6). A change edits the fixture's answers as the router would change, so reading again
/// shows it: a new name goes into every list that has the device, and turning Wi-Fi off takes its access points down.
/// A few reads are worked out from other answers, so that one change shows everywhere: a device's schedule comes from the
/// list of schedules, and today's use of a time limit from the limit. Where the demo's time runs (`simulatesTime`),
/// schedules and the router's uptime follow it.
///
/// What isn't simulated, and what the demo assumes where the router's answer isn't known: 08 › *Decided during
/// implementation*.
extension DemoRouter {
    /// A schedule's type and ID: "ToD" and a device's MAC address, or "WLAN" and "wl0" for the Wi-Fi's.
    struct ScheduleKey: Hashable, Sendable {
        var type: String
        var id: String
    }

    /// An override until the schedule next changes (`Scheduler:overrideState`): the state, and when it ends. nil: never,
    /// as for a schedule that blocks all week.
    struct TemporaryOverride: Sendable {
        var state: String
        var until: Date?
    }

    /// A speed test that runs: when it started, and who started it, e.g. "webui".
    struct SpeedTestRun: Sendable {
        var started: Date
        var origin: String
    }

    /// Applies a change, and gives the router's answer to it: `{"status": true}` unless the router's own is known.
    /// Changes the demo doesn't know are `notAvailable`.
    func change(_ call: RouterCall) throws -> JSONValue {
        let now = clock()
        let parameters = call.parameters
        // `_set` and the `/ws` set take their settings in another "parameters".
        let settings = parameters["parameters"]?.objectValue ?? [:]
        switch call.target {
        case .sysbus("Scheduler:addSchedule"), .sysbus("Scheduler:enableSchedule"),
            .sysbus("Scheduler:overrideSchedule"), .sysbus("Scheduler:overrideState"),
            .sysbus("Scheduler:removeSchedules"):
            return changeSchedule(call.method, parameters, at: now)
        case .sysbus("ToD:setMST"):
            return try setTimeLimit(parameters)
        case .sysbus("ToD:deleteMST"):
            return deleteTimeLimit(parameters)
        case .ws("Devices", "destroyDevice"):
            removeDevice(parameters["key"]?.stringValue ?? "")
            return ["status": true]
        case .sysbus("WOL:sendWakeOnLan"):
            return ["status": true]
        case .sysbus("NMC/Wifi:set"):
            return try setWiFi(parameters)
        case .sysbus("NMC/Guest:set"):
            return try setGuestWiFi(parameters)
        case .sysbus("NMC/WlanTimer:setActivationTimer"):
            return try setGuestTimer(parameters, at: now)
        case .sysbus("WireGuard/Server/default:_set"):
            return try setVPNServer(settings)
        case .sysbus("WireGuard/Server:_add"):
            return try addVPNServer()
        case .sysbus("WireGuard/Server/default/Client:_add"):
            return try addVPNClient(settings)
        case .sysbus("Firewall:setPortForwarding"):
            return try setPortForwarding(parameters)
        case .sysbus("Firewall:deletePortForwarding"):
            return try deletePortForwarding(parameters)
        case .sysbus("Firewall:commit"):
            return ["status": true]
        case .sysbus("Firewall:set"):
            return try setFirewall(parameters)
        case .sysbus("Firewall:setFirewallLevel"), .sysbus("Firewall:setFirewallIPv6Level"):
            return try setFirewallLevel(call.method, parameters)
        case .sysbus("Firewall:setDMZ"):
            return try setDMZ(parameters)
        case .sysbus("Firewall:deleteDMZ"):
            return deleteDMZ(parameters)
        case .sysbus("NMC/DHCPv4/DNSServers/User:set"):
            return try setDeviceDNS(.ipv4, parameters)
        case .sysbus("NMC/DHCPv6/DNSServers/User:set"):
            return try setDeviceDNS(.ipv6, parameters)
        case .sysbus("SSW/Steering:set"):
            return try setSteering(parameters)
        case .sysbus("NMC:reboot"):
            return restart(reason: parameters["reason"]?.stringValue ?? "", at: now)
        case .ws(InternetBox.SpeedTest.service, "TestStart"):
            return startSpeedTest(parameters, at: now)
        case .ws(let service, "set"):
            if let key = service.between("Devices.Device.", "") { return try setDevice(key, settings) }
        case .sysbus(let path):
            if let name = path.between("NeMo/Intf/", ":setWLANConfig") { return try setWLANConfig(name, parameters) }
            if path.between("NeMo/Intf/", ":scan") != nil {
                // A scan changes nothing: it finds the networks recorded around the router, by a radio it has.
                guard let answer = fixture.entry(for: call)?.answer else { throw Self.notFound("scan") }
                return answer
            }
            if let radio = path.between("NeMo/Intf/", ":startAutoChannelSelection") { return try searchChannel(radio) }
            if let name = path.between(Self.networkEntryPath, ":set") { return try setNetworkEntry(name, parameters) }
            if let light = path.between("LEDs/LED/", ":set") { return try setLight(light, parameters) }
            if let pool = path.between("DHCPv4/Server/Pool/", ":addStaticLease") {
                return try setStaticLease(pool: pool, parameters, adding: true, at: now)
            }
            if let pool = path.between("DHCPv4/Server/Pool/", ":setStaticLease") {
                return try setStaticLease(pool: pool, parameters, adding: false, at: now)
            }
            if let pool = path.between("DHCPv4/Server/Pool/", ":deleteStaticLease") {
                return try deleteStaticLease(pool: pool, parameters)
            }
            if let name = path.between(Self.vpnClientPath, ":\(call.method)") {
                return try changeVPNClient(name, method: call.method, settings)
            }
        default:
            break
        }
        throw RouterError.notAvailable("The demo can't change \(call.endpoint).")
    }

    /// A read worked out from other answers, or nil: the fixture answers it.
    func workedOut(_ call: RouterCall) throws -> JSONValue? {
        let now = clock()
        switch call.target {
        case .sysbus("Scheduler:getCompleteSchedules"):
            guard simulatesTime, let type = call.parameters["type"]?.stringValue, let items = schedules(type),
                let answer = fixture.entry(for: call)?.answer
            else { return nil }
            let current = items.map { scheduleState($0, type: type, at: now) }
            return answer.setting(path: ["data", "scheduleInfo"], .array(current))
        case .sysbus("Scheduler:getSchedule"):
            guard let type = call.parameters["type"]?.stringValue, let id = call.parameters["ID"]?.stringValue,
                let items = schedules(type)
            else { return nil }
            guard let item = items.first(where: { $0["ID"]?.stringValue == id }) else { return ["status": false] }
            return [
                "data": ["scheduleInfo": simulatesTime ? scheduleState(item, type: type, at: now) : item],
                "status": true,
            ]
        case .sysbus("ToD:getMST"), .sysbus("ToD:statsMST"):
            // The router answers "not found" for an ID it doesn't list (mst.py: get).
            guard let id = call.parameters["id"]?.stringValue, let ids = timeLimitIDs() else { return nil }
            guard ids.contains(id) else { throw Self.notFound(call.method) }
            return call.method == "statsMST" ? timeLimitUse(id, at: now) : nil
        case .sysbus("DeviceInfo:get"):
            guard let bootedAt, let answer = fixture.entry(for: call)?.answer else { return nil }
            return answer.setting(path: ["status", "UpTime"], .int(Int64(max(0, now.timeIntervalSince(bootedAt)))))
        case .ws(let service, "get") where call.parameters.isEmpty:
            guard let key = service.between("Devices.Device.", "") else { return nil }
            if let device = device(key) { return ["status": device] }
            guard fixture.entry(for: call) != nil else { throw Self.notFound(call.method) }
            return nil
        case .ws(InternetBox.SpeedTest.service, "TestStatus"):
            return speedTestStatus(at: now)
        case .sysbus("NMC/WlanTimer:getActivationTimer") where call.parameters["InterfaceName"] == "guest":
            // It counts down to `ActivationTimeout`, as on the router (08 › H25).
            guard let end = fixture.entry(for: Self.guestStatus)?.answer?["data"]?["ActivationTimeout"]?.intValue,
                end > 0
            else { return nil }
            return ["status": .int(max(0, end - Int64(now.timeIntervalSince1970)))]
        default:
            return nil
        }
    }

    // MARK: - Answers

    /// The entries for a call, with the session or without it.
    func entryIndices(for call: RouterCall) -> [Int] {
        let request = RouterRequest.call(call).json(includingAuth: false)
        return fixture.entries.indices.filter { index in
            fixture.entries[index].call["path"] == request["path"]
                && fixture.entries[index].call["body"] == request["body"]
        }
    }

    /// Changes the answers to a call, with the session and without it. False if the fixture has none.
    @discardableResult
    func editAnswers(to call: RouterCall, _ edit: (JSONValue) -> JSONValue) -> Bool {
        var found = false
        for index in entryIndices(for: call) {
            guard let answer = fixture.entries[index].answer else { continue }
            fixture.entries[index].answer = edit(answer)
            found = true
        }
        return found
    }

    /// Sets the answer to a call: in every entry for it, or in a new one.
    func setAnswer(
        _ answer: JSONValue, for call: RouterCall, function: String, arguments: [String: JSONValue] = [:]
    ) {
        let indices = entryIndices(for: call)
        for index in indices {
            fixture.entries[index].answer = answer
            fixture.entries[index].error = nil
        }
        if indices.isEmpty {
            let request = RouterRequest.call(call).json(includingAuth: true)
            fixture.entries.append(
                Fixture.Entry(function: function, arguments: arguments, call: request, answer: answer))
        }
    }

    /// Removes the entries for a call: then it's `notAvailable`, as for an object the router doesn't have.
    func removeEntries(for call: RouterCall) {
        let removed = Set(entryIndices(for: call))
        fixture.entries = fixture.entries.indices.filter { !removed.contains($0) }.map { fixture.entries[$0] }
    }

    /// The router's answer for an object it doesn't have: HTTP 404, "Object or parameter not found", with the method.
    static func notFound(_ method: String) -> RouterError {
        Fixture.Failure(
            httpStatus: 404,
            reasons: [RouterReason(code: 196_618, description: "Object or parameter not found", info: method)]
        ).routerError
    }

    /// The router's refusal of a call it can't carry out: HTTP 500, "Function execution failed", with the method.
    static func failed(_ method: String, _ description: String = "Function execution failed") -> RouterError {
        .rejected(httpStatus: 500, reasons: [RouterReason(code: 196_639, description: description, info: method)])
    }

    // MARK: - Schedules

    /// The list of schedules of a type, "ToD" or "WLAN" (scheduler.py: complete_schedules).
    static func completeSchedules(_ type: String) -> RouterCall {
        .sysbus("Scheduler:getCompleteSchedules", ["type": .string(type)])
    }

    /// The schedules of a type, as the list has them; nil if the fixture has no list.
    func schedules(_ type: String) -> [JSONValue]? {
        fixture.entry(for: Self.completeSchedules(type))?.answer?["data"]?["scheduleInfo"]?.arrayValue
    }

    /// The scheduler's changes, for devices' schedules and the Wi-Fi's alike. Changing a schedule that doesn't exist
    /// answers `{"status": false}` and changes nothing; removing one always succeeds.
    func changeSchedule(_ method: String, _ parameters: [String: JSONValue], at now: Date) -> JSONValue {
        if method == "addSchedule" { return addSchedule(parameters, at: now) }
        guard let type = parameters["type"]?.stringValue, let id = parameters["ID"]?.stringValue else {
            return ["status": false]
        }
        let key = ScheduleKey(type: type, id: id)
        guard let item = schedules(type)?.first(where: { $0["ID"]?.stringValue == id }) else {
            return ["status": .bool(method == "removeSchedules")]
        }
        switch method {
        case "enableSchedule":
            updateSchedule(key, at: now) { $0?.setting("enable", .bool(parameters["enable"]?.boolValue ?? true)) }
        case "overrideSchedule":
            // A lasting override, or "" to follow the schedule again: either ends an override until the next change.
            temporaryOverrides[key] = nil
            updateSchedule(key, at: now) { $0?.setting("override", parameters["override"] ?? "") }
        case "overrideState":
            let state = parameters["state"]?.stringValue ?? ""
            temporaryOverrides[key] =
                state.isEmpty
                ? nil : TemporaryOverride(state: state, until: overrideEnd(of: Schedule(json: item), state, after: now))
            updateSchedule(key, at: now) { $0?.setting("override", "") }
        default:
            temporaryOverrides[key] = nil
            updateSchedule(key, at: now) { _ in nil }
        }
        return ["status": true]
    }

    /// Creates or replaces a schedule, in the shape the router lists it. It ends the schedule's overrides.
    func addSchedule(_ parameters: [String: JSONValue], at now: Date) -> JSONValue {
        guard let type = parameters["type"]?.stringValue, let info = parameters["info"],
            let id = info["ID"]?.stringValue
        else { return ["status": false] }
        let key = ScheduleKey(type: type, id: id)
        temporaryOverrides[key] = nil
        updateSchedule(key, at: now) { _ in
            [
                "ID": .string(id), "base": info["base"] ?? "Weekly", "def": info["def"] ?? "Enable", "device": "LOCAL",
                "enable": info["enable"] ?? true, "name": "", "override": info["override"] ?? "",
                "schedule": info["schedule"] ?? [], "stateMode": "Default", "target": ["LOCAL"],
                "temporaryOverride": false, "value": "Enable",
            ]
        }
        return ["status": true]
    }

    /// Changes a schedule with `edit`, which gets nil if there's none and gives nil to remove it, and works out its
    /// state at `now`.
    func updateSchedule(_ key: ScheduleKey, at now: Date, _ edit: (JSONValue?) -> JSONValue?) {
        var items = schedules(key.type) ?? []
        let index = items.firstIndex { $0["ID"]?.stringValue == key.id }
        let updated = edit(index.map { items[$0] }).map { scheduleState($0, type: key.type, at: now) }
        switch (index, updated) {
        case (let index?, let item?): items[index] = item
        case (let index?, nil): items.remove(at: index)
        case (nil, let item?): items.append(item)
        case (nil, nil): return
        }
        setAnswer(
            ["data": ["scheduleInfo": .array(items)], "status": true], for: Self.completeSchedules(key.type),
            function: "scheduler.complete_schedules")
    }

    /// A schedule with its state at `now` (03 › Quirks to keep): "value" is "Disable" while it blocks. One that's off
    /// has its default, "Enable", as pyinternetbox's tests found on the router. An override until the next change comes
    /// first, then a lasting one, then the blocked times.
    func scheduleState(_ item: JSONValue, type: String, at now: Date) -> JSONValue {
        guard let id = item["ID"]?.stringValue else { return item }
        let key = ScheduleKey(type: type, id: id)
        if let until = temporaryOverrides[key]?.until, now >= until {
            temporaryOverrides[key] = nil
        }
        let schedule = Schedule(json: item)
        let temporary = schedule.isEnabled ? temporaryOverrides[key] : nil
        let value: String
        if !schedule.isEnabled {
            value = item["def"]?.stringValue ?? "Enable"
        } else if let temporary {
            value = temporary.state
        } else if let lasting = schedule.overrideState {
            value = lasting
        } else {
            let blocked = schedule.span(containing: WeekTime.seconds(of: now, calendar: calendar)) != nil
            value = blocked ? "Disable" : "Enable"
        }
        return item.setting("value", .string(value)).setting("temporaryOverride", .bool(temporary != nil))
    }

    /// When an override until the schedule next changes ends: allowing ends when the schedule next blocks, blocking
    /// when it next allows, i.e. at the end of the blocked time it's in, or of the next one. Never, for a schedule that
    /// blocks all week or never.
    func overrideEnd(of schedule: Schedule, _ state: String, after now: Date) -> Date? {
        let spans = schedule.spans
        guard !spans.isEmpty, !spans.contains(where: { $0.length >= WeekTime.week }) else { return nil }
        let seconds = WeekTime.seconds(of: now, calendar: calendar)
        // The blocked time that starts next, after now.
        func wait(_ span: Schedule.Span) -> Int {
            let wait = ((span.start - seconds) % WeekTime.week + WeekTime.week) % WeekTime.week
            return wait == 0 ? WeekTime.week : wait
        }
        guard let next = spans.min(by: { wait($0) < wait($1) }) else { return nil }
        let end = state == "Disable" ? (schedule.span(containing: seconds) ?? next).end : next.start
        return WeekTime.date(at: end, after: now.addingTimeInterval(1), calendar: calendar)
    }

    // MARK: - Time limits

    /// A time limit's settings (mst.py: config).
    static func timeLimit(_ id: String) -> RouterCall { .sysbus("ToD:getMST", ["id": .string(id)]) }

    /// The IDs of the time limits (mst.py: get); nil if the fixture has no list.
    func timeLimitIDs() -> [String]? {
        fixture.entry(for: .sysbus("ToD:listMST"))?.answer?["data"]?["ids"]?.arrayValue?.compactMap(\.stringValue)
    }

    /// Creates or changes a time limit. A new one starts at the whole day, 1440 minutes, on every day, and the days
    /// given change, as pyinternetbox's tests found on the router.
    func setTimeLimit(_ parameters: [String: JSONValue]) throws -> JSONValue {
        guard let id = parameters["id"]?.stringValue else { throw Self.failed("setMST") }
        let current = fixture.entry(for: Self.timeLimit(id))?.answer?["data"]
        let wholeDay = JSONValue(TimeLimit.wholeDay)
        var allowed =
            current?["allowedTime"]?.objectValue
            ?? Dictionary(uniqueKeysWithValues: Weekday.allCases.map { ($0.routerKey, wholeDay) })
        allowed.merge(parameters["allowedTime"]?.objectValue ?? [:]) { _, given in given }
        let enable = parameters["enable"]?.boolValue ?? true
        let limit: JSONValue = [
            "allowedTime": .object(allowed), "enable": .bool(enable), "status": enable ? "Active" : "Disabled",
            "subject": parameters["subject"] ?? current?["subject"] ?? .null,
        ]
        setAnswer(
            ["data": limit, "status": .null], for: Self.timeLimit(id), function: "mst.config",
            arguments: ["id": .string(id)])
        let ids = timeLimitIDs() ?? []
        if !ids.contains(id) {
            setTimeLimitIDs(ids + [id])
        }
        return ["status": true]
    }

    /// Deletes a time limit, with its use.
    func deleteTimeLimit(_ parameters: [String: JSONValue]) -> JSONValue {
        guard let id = parameters["id"]?.stringValue else { return ["status": false] }
        if let ids = timeLimitIDs(), ids.contains(id) {
            setTimeLimitIDs(ids.filter { $0 != id })
        }
        removeEntries(for: Self.timeLimit(id))
        removeEntries(for: Self.timeLimitUse(id))
        return ["status": true]
    }

    func setTimeLimitIDs(_ ids: [String]) {
        setAnswer(
            ["data": ["ids": .array(ids.map(JSONValue.string))], "status": .null], for: .sysbus("ToD:listMST"),
            function: "mst.get")
    }

    /// Today's use of a time limit (mst.py: stats).
    static func timeLimitUse(_ id: String) -> RouterCall { .sysbus("ToD:statsMST", ["id": .string(id)]) }

    /// Today's use of a time limit: the minutes used, which don't grow in the demo, and what's left of today's limit.
    func timeLimitUse(_ id: String, at now: Date) -> JSONValue? {
        guard let limit = fixture.entry(for: Self.timeLimit(id))?.answer?["data"] else { return nil }
        let consumed = fixture.entry(for: Self.timeLimitUse(id))?.answer?["data"]?["consumed"]?.intValue ?? 0
        let today = Weekday(of: now, calendar: calendar).routerKey
        let allowed = limit["allowedTime"]?[today]?.intValue ?? Int64(TimeLimit.wholeDay)
        return [
            "data": [
                "consumed": .int(consumed), "enable": limit["enable"] ?? false,
                "left": .int(max(0, allowed - consumed)), "status": limit["status"] ?? .null,
            ],
            "status": .null,
        ]
    }

    // MARK: - Devices

    /// Every device, as `devices.get()` reads them.
    static let deviceList = RouterCall.ws("Devices", "get", ["expression": .null, "flags": .null])
    /// The devices on the home network, as `devices.summary()` reads them.
    static let homeDevices = RouterCall.ws("Devices", "get", ["expression": "lan and not self", "flags": .null])

    /// Whether a value is the device with this key: an object with its "Key" and the router's "Names".
    static func isDevice(_ value: JSONValue, key: String) -> Bool {
        value["Key"]?.stringValue == key && value["Names"] != nil
    }

    /// A device in the list of every device.
    func device(_ key: String) -> JSONValue? {
        fixture.entry(for: Self.deviceList)?.answer?["status"]?.arrayValue?.first { Self.isDevice($0, key: key) }
    }

    /// Applies `edit` to a device in every answer that has it. False if there's none.
    func editDevice(_ key: String, _ edit: (JSONValue) -> JSONValue) -> Bool {
        var found = false
        for index in fixture.entries.indices {
            guard let answer = fixture.entries[index].answer else { continue }
            fixture.entries[index].answer = answer.mapped { value in
                guard Self.isDevice(value, key: key) else { return value }
                found = true
                return edit(value)
            }
        }
        return found
    }

    /// Removes a device from every list.
    func removeDevice(_ key: String) {
        for index in fixture.entries.indices {
            guard let answer = fixture.entries[index].answer else { continue }
            fixture.entries[index].answer = answer.mapped { value in
                guard case .array(let items) = value else { return value }
                return .array(items.filter { !Self.isDevice($0, key: key) })
            }
        }
    }

    /// Adds a device the router doesn't know yet, as a fixed IP address for it does: offline and never connected, with
    /// the address reserved, and the router's own name for it, e.g. "Device-75", where 75 is its index. Its shape is
    /// assumed from the recorded devices (08).
    func addDevice(_ key: String, reserved ip: String, at now: Date) {
        let devices = fixture.entry(for: Self.deviceList)?.answer?["status"]?.arrayValue ?? []
        let index = String((devices.compactMap { $0["Index"]?.intValue }.max() ?? 0) + 1)
        let address: JSONValue = [
            "Address": .string(ip), "AddressSource": "DHCP", "Id": .string(ip.replacingOccurrences(of: ".", with: "_")),
            "Reserved": true, "Scope": "global", "Status": "not reachable",
        ]
        let device: JSONValue = [
            "Active": false, "DeviceType": "", "DiscoverySource": "dhcp", "FirstSeen": .string(now.formatted(.iso8601)),
            "IPAddress": "", "IPv4Address": [address], "IPv6Address": [], "Index": .string(index), "InterfaceName": "",
            "Key": .string(key), "LastConnection": "0001-01-01T00:00:00Z", "Name": .string("Device-\(index)"),
            "Names": [["Id": "default", "Name": "Device", "Source": "default", "Suffix": .string(index)]],
            "PhysAddress": .string(key), "Tags": "lan edev mac physical ipv4 dhcp",
        ]
        for call in [Self.deviceList, Self.homeDevices] {
            editAnswers(to: call) { answer in
                guard let list = answer["status"]?.arrayValue else { return answer }
                return answer.setting("status", .array(list + [device]))
            }
        }
    }

    /// Renames a device or sets its type, as the web UI does: its "Name" or "DeviceType", and the web UI's entry in
    /// its "Names" or "DeviceTypes".
    func setDevice(_ key: String, _ settings: [String: JSONValue]) throws -> JSONValue {
        let found = editDevice(key) { device in
            var device = device
            if let name = settings["Name"]?.stringValue {
                let names = Self.settingWebUI(in: device["Names"], ["Name": .string(name)], new: ["Suffix": ""])
                device = device.setting("Name", .string(name)).setting("Names", names)
            }
            if let type = settings["DeviceType"]?.stringValue {
                let types = Self.settingWebUI(in: device["DeviceTypes"], ["Type": .string(type)])
                device = device.setting("DeviceType", .string(type)).setting("DeviceTypes", types)
            }
            return device
        }
        guard found else { throw Self.notFound("set") }
        return ["status": true]
    }

    /// A device's names or types with `values` in the web UI's entry, which is added if it's missing.
    static func settingWebUI(
        in list: JSONValue?, _ values: [String: JSONValue], new extra: [String: JSONValue] = [:]
    ) -> JSONValue {
        var items = list?.arrayValue ?? []
        if let index = items.firstIndex(where: { $0["Source"] == "webui" }) {
            items[index] = setting(values, in: items[index])
        } else {
            items.append(setting(values.merging(extra) { value, _ in value }, in: ["Id": "webui", "Source": "webui"]))
        }
        return .array(items)
    }

    /// An object with these values set, leaving out nulls.
    static func setting(_ values: [String: JSONValue], in object: JSONValue) -> JSONValue {
        values.filter { !$0.value.isNull }.reduce(object) { $0.setting($1.key, $1.value) }
    }

    // MARK: - Wi-Fi

    /// Whether Wi-Fi is on (wifi.py: status).
    static let wifiStatus = RouterCall.sysbus("NMC/Wifi:get")
    /// The guest Wi-Fi (wifi.py: guest).
    static let guestStatus = RouterCall.sysbus("NMC/Guest:get")
    /// The Wi-Fi network entries (SSW), e.g. "priv5g" (wifi.py: ssid).
    static let networkEntries = RouterCall.sysbus("SSW/DataElements/Network/SSID:get")
    static let networkEntryPath = "SSW/DataElements/Network/SSID/"

    /// The access points, radios and base settings below an interface, "lan" or "guest".
    func interfaceMIBs(_ interface: String) -> JSONValue? {
        let path = JSONValue.string("/sysbus/NeMo/Intf/\(interface):getMIBs")
        return fixture.entries.first { $0.call["path"] == path }?.answer?["status"]
    }

    /// The access points below an interface: the Wi-Fi's below "lan", e.g. "wl0" and "wl1"; below "guest" also the
    /// guest Wi-Fi's, e.g. "wlguest2".
    func accessPoints(_ interface: String) -> Set<String> {
        Set((interfaceMIBs(interface)?["wlanvap"]?.objectValue ?? [:]).keys)
    }

    /// Changes the status of every `getMIBs` answer, e.g. the access points below "lan" and "guest".
    func editMIBs(_ edit: (JSONValue) -> JSONValue) {
        for index in fixture.entries.indices {
            guard let path = fixture.entries[index].call["path"]?.stringValue, path.hasPrefix("/sysbus/NeMo/Intf/"),
                path.hasSuffix(":getMIBs"), let answer = fixture.entries[index].answer, let status = answer["status"]
            else { continue }
            fixture.entries[index].answer = answer.setting("status", edit(status))
        }
    }

    /// Brings access points up or down, in every answer that lists them.
    func setAccessPoints(_ names: Set<String>, up: Bool) {
        editMIBs { status in
            guard var accessPoints = status["wlanvap"]?.objectValue else { return status }
            for name in names {
                accessPoints[name] = accessPoints[name]?.setting("VAPStatus", up ? "Up" : "Down")
            }
            return status.setting("wlanvap", .object(accessPoints))
        }
    }

    /// Turns Wi-Fi on or off. Off takes every access point down and turns the guest Wi-Fi off; on brings the Wi-Fi's
    /// access points up, and the guest Wi-Fi stays off (wifi.py: set_enabled).
    func setWiFi(_ parameters: [String: JSONValue]) throws -> JSONValue {
        guard let enable = parameters["Enable"]?.boolValue else { throw Self.failed("set") }
        let found = editAnswers(to: Self.wifiStatus) { answer in
            answer.setting(path: ["data", "Enable"], .bool(enable)).setting(path: ["data", "Status"], .bool(enable))
        }
        guard found else { throw Self.notFound("set") }
        if enable {
            setAccessPoints(accessPoints("lan").filter(radioIsOn), up: true)
        } else {
            setAccessPoints(accessPoints("lan").union(accessPoints("guest")), up: false)
            editAnswers(to: Self.guestStatus) { answer in
                answer.setting(path: ["data", "Enable"], false).setting(path: ["data", "Status"], "Disabled")
            }
        }
        return ["status": true]
    }

    /// Turns the guest Wi-Fi on or off. Turning it on while Wi-Fi is off turns Wi-Fi on too, as the router does, which
    /// takes it about 20 seconds (wifi.py: set_guest_enabled).
    func setGuestWiFi(_ parameters: [String: JSONValue]) throws -> JSONValue {
        guard let enable = parameters["Enable"]?.boolValue else { throw Self.failed("set") }
        let found = editAnswers(to: Self.guestStatus) { answer in
            answer.setting(path: ["data", "Enable"], .bool(enable))
                .setting(path: ["data", "Status"], enable ? "Enabled" : "Disabled")
        }
        guard found else { throw Self.notFound("set") }
        let wifiOn = fixture.entry(for: Self.wifiStatus)?.answer?["data"]?["Enable"]?.boolValue ?? true
        if enable, !wifiOn {
            _ = try setWiFi(["Enable": true])
        }
        setAccessPoints(accessPoints("guest").subtracting(accessPoints("lan")).filter(radioIsOn), up: enable)
        return ["status": true]
    }

    /// Sets the hours after which the guest Wi-Fi turns off, and turns it on, as the router does, also with 0.
    /// `ActivationTimeout` is then when it turns off, a Unix time, and the timer counts down to it in seconds
    /// (`workedOut(_:)`, 08 › H25). The demo doesn't turn it off when the time is up.
    func setGuestTimer(_ parameters: [String: JSONValue], at now: Date) throws -> JSONValue {
        guard let hours = parameters["Timeout"]?.intValue else { throw Self.failed("setActivationTimer") }
        let interface = parameters["InterfaceName"] ?? "guest"
        setAnswer(
            ["status": .int(hours * 3600)],
            for: .sysbus("NMC/WlanTimer:getActivationTimer", ["InterfaceName": interface]),
            function: "wifi.activation_timer")
        if interface == "guest" {
            let end = hours > 0 ? Int64(now.timeIntervalSince1970) + hours * 3600 : 0
            editAnswers(to: Self.guestStatus) { $0.setting(path: ["data", "ActivationTimeout"], .int(end)) }
            _ = try setGuestWiFi(["Enable": true])
        }
        return ["status": true]
    }

    /// Saves access point or radio settings: into every answer that lists them, and an access point's name, password
    /// and visibility into the network entry of its band (SSW). Answers with a null status, as the router does.
    func setWLANConfig(_ accessPoint: String, _ parameters: [String: JSONValue]) throws -> JSONValue {
        guard accessPoints("lan").union(accessPoints("guest")).contains(accessPoint) else {
            throw Self.notFound("setWLANConfig")
        }
        guard let mibs = parameters["mibs"]?.objectValue else { throw Self.failed("setWLANConfig") }
        editMIBs { Self.merged(mibs, into: $0) }
        if let settings = mibs["wlanvap"]?[accessPoint] {
            copyToNetworkEntry(accessPoint, settings)
        }
        for (radio, settings) in mibs["wlanradio"]?.objectValue ?? [:] {
            setRadio(radio, settings)
            if let enable = settings["PersistentEnable"]?.boolValue { setRadio(radio, on: enable) }
        }
        return ["status": .null]
    }

    /// Turns a band's radio on or off (wifi.py: set_band_enabled): its access points, the guest Wi-Fi's too, go down,
    /// and come up again while Wi-Fi, and the guest Wi-Fi for its own, is on. The router takes about 20 seconds to
    /// bring a band up; the demo does it at once.
    func setRadio(_ name: String, on: Bool) {
        let status: JSONValue = on ? "Up" : "Down"
        let state: [String: JSONValue] = ["Enable": .bool(on), "Status": .bool(on), "RadioStatus": status]
        editAnswers(to: .sysbus("NeMo/Intf/\(name):get")) { answer in
            answer.setting("status", Self.setting(state, in: answer["status"] ?? [:]))
        }
        editMIBs { mibs in
            guard let radio = mibs["wlanradio"]?[name] else { return mibs }
            return mibs.setting(path: ["wlanradio", name], radio.setting("RadioStatus", status))
        }
        let wifiOn = fixture.entry(for: Self.wifiStatus)?.answer?["data"]?["Enable"]?.boolValue ?? true
        let guestOn = fixture.entry(for: Self.guestStatus)?.answer?["data"]?["Enable"]?.boolValue ?? false
        let home = accessPoints("lan")
        let onRadio = home.union(accessPoints("guest")).filter { radio(of: $0) == name }
        setAccessPoints(onRadio.intersection(home), up: on && wifiOn)
        setAccessPoints(onRadio.subtracting(home), up: on && wifiOn && guestOn)
    }

    /// An access point's radio, e.g. "wifi0_bcm" for "wl0".
    func radio(of accessPoint: String) -> String? {
        ["lan", "guest"].lazy.compactMap { interface in
            self.interfaceMIBs(interface)?["base"]?[accessPoint]?["LLIntf"]?.objectValue?.keys.sorted().first
        }.first
    }

    /// Whether an access point's radio is on (`PersistentEnable`): a band that's off keeps its access points down.
    func radioIsOn(_ accessPoint: String) -> Bool {
        guard let radio = radio(of: accessPoint) else { return true }
        let answer = fixture.entry(for: .sysbus("NeMo/Intf/\(radio):get"))?.answer
        return answer?["status"]?["PersistentEnable"]?.boolValue ?? true
    }

    /// Saves a radio's settings into its own answer too (`NeMo/Intf/wifi0_bcm:get`), and the width it then uses into
    /// every answer that has the radio: the width it's set to, or its widest for "Auto". A radio that chooses its
    /// channel keeps the one it has.
    func setRadio(_ name: String, _ settings: JSONValue) {
        let radioStatus = RouterCall.sysbus("NeMo/Intf/\(name):get")
        editAnswers(to: radioStatus) { answer in
            answer.setting("status", Self.deepMerged(settings, into: answer["status"] ?? [:]))
        }
        guard let width = settings["OperatingChannelBandwidth"]?.stringValue else { return }
        let inUse: (JSONValue) -> JSONValue = { radio in
            let widest = width == "Auto" ? radio["MaxChannelBandwidth"] : nil
            return radio.setting("CurrentOperatingChannelBandwidth", widest ?? .string(width))
        }
        editAnswers(to: radioStatus) { $0.setting("status", inUse($0["status"] ?? [:])) }
        editMIBs { status in
            guard let radio = status["wlanradio"]?[name] else { return status }
            return status.setting(path: ["wlanradio", name], inUse(radio))
        }
    }

    /// Lets a radio choose its channel again: in the demo, it finds the one it has to be the best.
    func searchChannel(_ radio: String) throws -> JSONValue {
        guard fixture.entry(for: .sysbus("NeMo/Intf/\(radio):get")) != nil else {
            throw Self.notFound("startAutoChannelSelection")
        }
        return ["status": true]
    }

    /// Turns band steering on or off.
    func setSteering(_ parameters: [String: JSONValue]) throws -> JSONValue {
        guard let enable = parameters["Enable"]?.boolValue else { throw Self.failed("set") }
        let found = editAnswers(to: .sysbus("SSW/Steering:get")) { answer in
            answer.setting(path: ["status", "Enable"], .bool(enable))
        }
        guard found else { throw Self.notFound("set") }
        return ["status": true]
    }

    /// Settings merged into a `getMIBs` answer's status: into the access points and radios it has, e.g. "wlanvap" ›
    /// "wl0", leaving out nulls.
    static func merged(_ mibs: [String: JSONValue], into status: JSONValue) -> JSONValue {
        var status = status
        for (group, interfaces) in mibs {
            for (name, settings) in interfaces.objectValue ?? [:] {
                guard let current = status[group]?[name] else { continue }
                status = status.setting(path: [group, name], deepMerged(settings, into: current))
            }
        }
        return status
    }

    static func deepMerged(_ value: JSONValue, into current: JSONValue) -> JSONValue {
        guard let changes = value.objectValue, var object = current.objectValue else { return value }
        for (key, change) in changes where !change.isNull {
            object[key] = object[key].map { deepMerged(change, into: $0) } ?? change
        }
        return .object(object)
    }

    /// Gives the network entry of an access point's band, e.g. "priv5g" for "wl0", the access point's name, password
    /// and visibility. The entries of the Wi-Fi ("lan") and the guest Wi-Fi ("guest") are apart; the one this router
    /// serves itself has "HasLocalBSS".
    func copyToNetworkEntry(_ accessPoint: String, _ settings: JSONValue) {
        let group = accessPoints("lan").contains(accessPoint) ? "lan" : "guest"
        guard let mibs = interfaceMIBs(group),
            let radio = mibs["base"]?[accessPoint]?["LLIntf"]?.objectValue?.keys.sorted().first,
            let band = mibs["wlanradio"]?[radio]?["OperatingFrequencyBand"]?.stringValue
        else { return }
        // The entries' band is a number, e.g. "5" for "5GHz".
        let number = band.replacingOccurrences(of: "GHz", with: "")
        let values: [String: JSONValue] = [
            "SSID": settings["SSID"] ?? .null, "PassPhrase": settings["Security"]?["KeyPassPhrase"] ?? .null,
            "SSIDAdvertisementEnabled": settings["SSIDAdvertisementEnabled"] ?? .null,
        ]
        editAnswers(to: Self.networkEntries) { answer in
            guard var entries = answer["status"]?.objectValue else { return answer }
            for (name, entry) in entries
            where entry["GroupName"]?.stringValue == group && entry["HasLocalBSS"]?.boolValue == true
                && entry["Band"].map({ $0.stringValue ?? $0.jsonString() }) == number
            {
                entries[name] = Self.setting(values, in: entry)
            }
            return answer.setting("status", .object(entries))
        }
    }

    /// Changes a network entry, e.g. "priv6g" when the 5 GHz network's settings are copied to the 6 GHz network.
    func setNetworkEntry(_ name: String, _ parameters: [String: JSONValue]) throws -> JSONValue {
        var found = false
        editAnswers(to: Self.networkEntries) { answer in
            guard let entry = answer["status"]?[name] else { return answer }
            found = true
            return answer.setting(path: ["status", name], Self.setting(parameters, in: entry))
        }
        guard found else { throw Self.notFound("set") }
        return ["status": true]
    }

    // MARK: - Lights

    func setLight(_ light: String, _ parameters: [String: JSONValue]) throws -> JSONValue {
        guard let brightness = parameters["Brightness"] else { throw Self.failed("set") }
        let found = editAnswers(to: .sysbus("LEDs/LED/\(light):get")) { answer in
            answer.setting(path: ["status", "Brightness"], brightness)
        }
        guard found else { throw Self.notFound("set") }
        return ["status": true]
    }

    // MARK: - Fixed IP addresses

    /// A pool's fixed addresses (dhcp.py: static_leases).
    static func staticLeases(_ pool: String) -> RouterCall { .sysbus("DHCPv4/Server/Pool/\(pool):getStaticLeases") }

    /// A pool's network, with the router's address in it: the home network's, or the guest Wi-Fi's.
    func network(of pool: String) -> LocalNetwork? {
        switch pool {
        case "default":
            fixture.entry(for: .sysbus("NMC:getLANIP"))?.answer?["data"].flatMap { LANAddress(json: $0).network }
        case "guest": fixture.entry(for: Self.guestStatus)?.answer?["data"].map { GuestNetwork(json: $0).network }
        default: nil
        }
    }

    /// Reserves an address for a device (`addStaticLease`), or changes the one it has (`setStaticLease`), in place.
    /// Refused as the router does: a second address for a device that has one, "Lease is already static" (dhcp.py:
    /// add_static_lease). Refused, as the demo takes the router to do (08): an address outside the pool's network, its
    /// network and broadcast addresses, the router's own, one reserved for another device, and a change for a device
    /// without an address. A device the router doesn't know yet is added to the device list, as on the router.
    func setStaticLease(
        pool: String, _ parameters: [String: JSONValue], adding: Bool, at now: Date
    ) throws -> JSONValue {
        let method = adding ? "addStaticLease" : "setStaticLease"
        guard let leases = fixture.entry(for: Self.staticLeases(pool))?.answer?["status"]?.arrayValue,
            let network = network(of: pool)
        else { throw Self.notFound(method) }
        guard let mac = parameters["MACAddress"]?.stringValue?.lowercased(),
            let ip = parameters["IPAddress"]?.stringValue,
            let address = IPv4Address(ip), network.contains(address),
            ![network.address, network.networkAddress, network.broadcastAddress].contains(address),
            !leases.contains(where: { $0["IPAddress"]?.stringValue == ip && Self.mac(of: $0) != mac })
        else { throw Self.failed(method) }
        let current = leases.firstIndex { Self.mac(of: $0) == mac }
        if adding, current != nil { throw Self.failed(method, "Lease is already static") }
        let lease: JSONValue = [
            "IPAddress": .string(ip), "LeasePath": .string("DHCPv4.Server.Pool.\(pool).Rule.default.Lease.01:\(mac)"),
            "MACAddress": .string(mac),
        ]
        var updated = leases
        if let current {
            updated[current] = lease
        } else if adding {
            updated.append(lease)
        } else {
            throw Self.failed(method)
        }
        setAnswer(["status": .array(updated)], for: Self.staticLeases(pool), function: "dhcp.static_leases")
        if adding, device(mac.uppercased()) == nil {
            addDevice(mac.uppercased(), reserved: ip, at: now)
        }
        return ["status": true]
    }

    func deleteStaticLease(pool: String, _ parameters: [String: JSONValue]) throws -> JSONValue {
        guard let leases = fixture.entry(for: Self.staticLeases(pool))?.answer?["status"]?.arrayValue else {
            throw Self.notFound("deleteStaticLease")
        }
        let mac = parameters["MACAddress"]?.stringValue?.lowercased()
        setAnswer(
            ["status": .array(leases.filter { Self.mac(of: $0) != mac })], for: Self.staticLeases(pool),
            function: "dhcp.static_leases")
        return ["status": true]
    }

    /// A lease's MAC address, in lower case as the router writes it.
    static func mac(of lease: JSONValue) -> String? { lease["MACAddress"]?.stringValue?.lowercased() }

    // MARK: - Port forwarding

    static let portForwarding = RouterCall.sysbus("Firewall:getPortForwarding")

    /// Adds a port forwarding rule, or changes the one with its ID. The router answers with the ID (pyinternetbox's
    /// tests). It puts "webui_" before the ID of a rule from the web UI, unless the ID has it already: that's the rule
    /// of that ID, changed in place.
    func setPortForwarding(_ parameters: [String: JSONValue]) throws -> JSONValue {
        guard let given = parameters["id"]?.stringValue, !given.isEmpty,
            let origin = parameters["origin"]?.stringValue
        else {
            throw Self.failed("setPortForwarding")
        }
        let id = origin == "webui" && !given.hasPrefix("webui_") ? "webui_\(given)" : given
        let rules = fixture.entry(for: Self.portForwarding)?.answer?["status"]?.objectValue ?? [:]
        let enable = parameters["enable"]?.boolValue ?? true
        let values: [String: JSONValue] = [
            "Id": .string(id), "Origin": .string(origin),
            "Description": parameters["description"] ?? .null, "Enable": .bool(enable),
            "Status": enable ? "Enabled" : "Disabled", "Protocol": parameters["protocol"] ?? .null,
            "ExternalPort": parameters["externalPort"] ?? .null, "InternalPort": parameters["internalPort"] ?? .null,
            "DestinationIPAddress": parameters["destinationIPAddress"] ?? .null,
            "SourceInterface": parameters["sourceInterface"] ?? .null,
            "SourcePrefix": parameters["sourcePrefix"] ?? .null,
        ]
        var updated = rules
        updated[id] = Self.setting(values, in: rules[id] ?? [:])
        setAnswer(["status": .object(updated)], for: Self.portForwarding, function: "firewall.port_forwarding")
        return ["status": .string(id)]
    }

    /// Deletes a rule of the origin, by its ID or, for one from the web UI, the ID without "webui_" (pyinternetbox's
    /// E2E tests). A rule that isn't there is refused (08).
    func deletePortForwarding(_ parameters: [String: JSONValue]) throws -> JSONValue {
        let rules = fixture.entry(for: Self.portForwarding)?.answer?["status"]?.objectValue ?? [:]
        guard let given = parameters["id"]?.stringValue, let origin = parameters["origin"]?.stringValue,
            let id = [given, "webui_\(given)"].first(where: { rules[$0]?["Origin"]?.stringValue == origin })
        else {
            throw Self.failed("deletePortForwarding")
        }
        var updated = rules
        updated[id] = nil
        setAnswer(["status": .object(updated)], for: Self.portForwarding, function: "firewall.port_forwarding")
        return ["status": true]
    }

    // MARK: - Firewall

    static let firewallStatus = RouterCall.sysbus("Firewall:get")
    static let dmz = RouterCall.sysbus("Firewall:getDMZ")

    /// UPnP on or off, in the firewall's state.
    func setFirewall(_ parameters: [String: JSONValue]) throws -> JSONValue {
        guard case .bool(let enable)? = parameters["UpnpPortForwardingEnable"] else { throw Self.failed("set") }
        editAnswers(to: Self.firewallStatus) {
            $0.setting(path: ["status", "UpnpPortForwardingEnable"], .bool(enable))
                .setting(path: ["status", "UpnpPortForwardingStatus"], .bool(enable))
        }
        return ["status": true]
    }

    /// The IPv4 or the IPv6 level, which the firewall's state has too. Another level is refused (08).
    func setFirewallLevel(_ method: String, _ parameters: [String: JSONValue]) throws -> JSONValue {
        let ipv6 = method == "setFirewallIPv6Level"
        guard let level = parameters["level"]?.stringValue,
            ipv6
                ? InternetBox.Firewall.IPv6Level(rawValue: level) != nil
                : InternetBox.Firewall.Level(rawValue: level) != nil
        else {
            throw Self.failed(method)
        }
        setAnswer(
            ["status": .string(level)],
            for: .sysbus(ipv6 ? "Firewall:getFirewallIPv6Level" : "Firewall:getFirewallLevel"),
            function: ipv6 ? "firewall.ipv6_level" : "firewall.level")
        editAnswers(to: Self.firewallStatus) {
            $0.setting(path: ["status", ipv6 ? "AdvancedIPv6Level" : "AdvancedLevel"], .string(level))
        }
        return ["status": true]
    }

    /// Sets the DMZ host of its ID, "webui", which the router answers with (pyinternetbox's E2E tests).
    func setDMZ(_ parameters: [String: JSONValue]) throws -> JSONValue {
        guard let id = parameters["id"]?.stringValue, !id.isEmpty,
            let address = parameters["destinationIPAddress"]?.stringValue.flatMap(IPv4Address.init)
        else {
            throw Self.failed("setDMZ")
        }
        let enable = parameters["enable"]?.boolValue ?? true
        var hosts = fixture.entry(for: Self.dmz)?.answer?["status"]?.objectValue ?? [:]
        hosts[id] = [
            "DestinationIPAddress": .string(address.description), "Enable": .bool(enable),
            "SourceInterface": parameters["sourceInterface"] ?? "data", "Status": enable ? "Enabled" : "Disabled",
        ]
        setAnswer(["status": .object(hosts)], for: Self.dmz, function: "firewall.dmz")
        return ["status": .string(id)]
    }

    /// Removes the DMZ host of its ID; without one, nothing changes.
    func deleteDMZ(_ parameters: [String: JSONValue]) -> JSONValue {
        var hosts = fixture.entry(for: Self.dmz)?.answer?["status"]?.objectValue ?? [:]
        hosts[parameters["id"]?.stringValue ?? ""] = nil
        setAnswer(["status": .object(hosts)], for: Self.dmz, function: "firewall.dmz")
        return ["status": true]
    }

    // MARK: - DNS

    /// The DNS servers for devices, as the router keeps them: checked as the kit checks them, which an E2E test's
    /// refusal relies on.
    func setDeviceDNS(_ version: InternetBox.DNS.Version, _ parameters: [String: JSONValue]) throws -> JSONValue {
        guard let servers = parameters["DNSServers"]?.stringValue else { throw Self.failed("set") }
        let list = servers.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard (try? InternetBox.DNS.checkedServers(servers.isEmpty ? [] : list, version: version)) == servers else {
            throw Self.failed("set")
        }
        let ipv4 = version == .ipv4
        setAnswer(
            ["status": ["DNSServers": .string(servers), "Source": "User"]],
            for: .sysbus(ipv4 ? "NMC/DHCPv4/DNSServers/User:get" : "NMC/DHCPv6/DNSServers/User:get"),
            function: ipv4 ? "dns.user" : "dns.user_ipv6")
        return ["status": true]
    }

    // MARK: - VPN

    static let vpnApp = RouterCall.sysbus("WireGuard:_get")
    static let vpnServers = RouterCall.sysbus("WireGuard/Server:_get")
    static let vpnClients = RouterCall.sysbus("WireGuard/Server/default/Client:_get")
    static let vpnClientPath = "WireGuard/Server/default/Client/"

    /// A VPN device's connection (wireguard.py: client_status).
    static func vpnClientStatus(_ name: String) -> RouterCall {
        .sysbus("\(vpnClientPath)\(name)/InfoStats:_get")
    }

    /// A key in WireGuard's form: 32 bytes of `byte`, in base 64. Made up, as the fixture's are.
    static func fakeKey(_ byte: Int) -> String {
        Data(repeating: UInt8(truncatingIfNeeded: byte), count: 32).base64EncodedString()
    }

    /// The private key the demo gives the VPN device at `WireGuard.Server.1.Client.<number>.`: made up, and its
    /// public key is the device's `PublicKey`, as on a router.
    static func vpnPrivateKey(_ number: Int) -> String {
        fakeKey(0x80 + number)
    }

    /// The number in a WireGuard path, e.g. 2 in "WireGuard.Server.1.Client.2.".
    static func number(in path: String) -> Int? {
        path.split(separator: ".").last.flatMap { Int($0) }
    }

    /// Changes the VPN server named "default". False if there's none.
    func editVPNServer(_ edit: (JSONValue) -> JSONValue) -> Bool {
        var found = false
        editAnswers(to: Self.vpnServers) { answer in
            guard var servers = answer["status"]?.objectValue else { return answer }
            for (path, server) in servers where server["Alias"] == "default" {
                servers[path] = edit(server)
                found = true
            }
            return answer.setting("status", .object(servers))
        }
        return found
    }

    /// Turns the VPN server on or off.
    func setVPNServer(_ settings: [String: JSONValue]) throws -> JSONValue {
        guard let enable = settings["Enable"]?.boolValue else { throw Self.failed("_set") }
        let found = editVPNServer { server in
            server.setting("Enable", .bool(enable)).setting("Status", enable ? "Enabled" : "Disabled")
        }
        guard found else { throw Self.notFound("_set") }
        return ["status": true]
    }

    /// Creates the VPN server, as the router names it, "default". The router refuses a second one.
    func addVPNServer() throws -> JSONValue {
        let servers = fixture.entry(for: Self.vpnServers)?.answer?["status"]?.objectValue ?? [:]
        guard !servers.values.contains(where: { $0["Alias"]?.isTruthy == true }) else {
            throw Self.failed("_add", "duplicate keys")
        }
        let server: JSONValue = [
            "Alias": "default", "Enable": false, "ListenPort": 51820, "PublicKey": .string(Self.fakeKey(3)),
            "ServerHostName": "", "Status": "Disabled", "SubnetIPv4": "10.0.1.0/24", "SubnetOffsetIPv6": -1,
        ]
        setAnswer(
            ["status": ["WireGuard.Server.": [:], "WireGuard.Server.1.": server]], for: Self.vpnServers,
            function: "wireguard.server_status")
        if fixture.entry(for: Self.vpnClients) == nil {
            setAnswer(
                ["status": ["WireGuard.Server.1.Client.": [:]]], for: Self.vpnClients, function: "wireguard.clients")
        }
        return ["status": true]
    }

    /// Adds a VPN device: off, without keys until its configuration is made, at the next free address of the VPN.
    func addVPNClient(_ settings: [String: JSONValue]) throws -> JSONValue {
        guard let name = settings["Alias"]?.stringValue, !name.isEmpty else { throw Self.failed("_add") }
        guard var clients = fixture.entry(for: Self.vpnClients)?.answer?["status"]?.objectValue else {
            throw Self.notFound("_add")
        }
        guard !clients.values.contains(where: { $0["Alias"]?.stringValue == name }) else {
            throw Self.failed("_add", "duplicate keys")
        }
        let number = (clients.keys.compactMap(Self.number(in:)).max() ?? 0) + 1
        let subnet =
            fixture.entry(for: Self.vpnServers)?.answer?["status"]?.objectValue?.values
            .first { $0["Alias"] == "default" }?["SubnetIPv4"]?.stringValue ?? "10.0.1.0/24"
        let prefix = subnet.split(separator: "/").first.map {
            $0.split(separator: ".").dropLast().joined(separator: ".")
        }
        let used = Set(clients.values.compactMap { $0["PrivateIPAddress"]?.stringValue })
        let address = (2...254).lazy.map { "\(prefix ?? "10.0.1").\($0)" }.first { !used.contains($0) } ?? ""
        let path = "WireGuard.Server.1.Client.\(number)."
        clients[path] = [
            "Alias": .string(name), "Enable": false, "ExtraData": settings["ExtraData"] ?? "", "IntranetAccess": true,
            "PreSharedKey": "", "PrivateIPAddress": .string(address), "PublicIPv6Address": "", "PublicKey": "",
            "Status": "Disabled",
        ]
        setAnswer(["status": .object(clients)], for: Self.vpnClients, function: "wireguard.clients")
        let stats: JSONValue = [
            "Connected": false, "ConnectionDuration": 0, "Endpoint": "", "HandshakeDate": "",
            "LastConnectTimestamp": "0001-01-01T00:00:00Z", "LastConnectionDuration": 0, "ReceivedBytes": .null,
            "SentBytes": .null,
        ]
        setAnswer(
            ["status": .object(["\(path)InfoStats.": stats])], for: Self.vpnClientStatus(name),
            function: "wireguard.client_status", arguments: ["alias": .string(name)])
        return ["status": true]
    }

    /// Changes a VPN device (`_set`), deletes it (`_del`) or makes its configuration.
    func changeVPNClient(_ name: String, method: String, _ settings: [String: JSONValue]) throws -> JSONValue {
        guard var clients = fixture.entry(for: Self.vpnClients)?.answer?["status"]?.objectValue,
            let path = clients.keys.sorted().first(where: { clients[$0]?["Alias"]?.stringValue == name }),
            let client = clients[path]
        else { throw Self.notFound(method) }
        var answer: JSONValue = ["status": true]
        switch method {
        case "_set":
            clients[path] = Self.setting(settings, in: client)
        case "_del":
            clients[path] = nil
            removeEntries(for: Self.vpnClientStatus(name))
        case "GeneratePrivateKeyAndGetQRConfig":
            let privateKey = Self.vpnPrivateKey(Self.number(in: path) ?? 0)
            clients[path] = client.setting(
                "PublicKey", .string(InternetBox.WireGuard.publicKey(ofPrivateKey: privateKey) ?? ""))
            answer = ["status": .string(vpnConfiguration(client, privateKey: privateKey))]
        default:
            throw RouterError.notAvailable("The demo can't change \(Self.vpnClientPath)\(name):\(method).")
        }
        setAnswer(["status": .object(clients)], for: Self.vpnClients, function: "wireguard.clients")
        return answer
    }

    /// A VPN device's configuration, as the router makes it: the device's key and address, the router's address for
    /// names, and where it finds the server: the router's public address.
    func vpnConfiguration(_ client: JSONValue, privateKey: String) -> String {
        let server = fixture.entry(for: Self.vpnServers)?.answer?["status"]?.objectValue?.values
            .first { $0["Alias"] == "default" }
        let lanIP = fixture.entry(for: .sysbus("NMC:getLANIP"))?.answer?["data"]?["Address"]?.stringValue ?? ""
        let publicIP = fixture.entry(for: .sysbus("NMC:getWANStatus"))?.answer?["data"]?["IPAddress"]?.stringValue ?? ""
        return """
            [Interface]
            PrivateKey = \(privateKey)
            Address = \(client["PrivateIPAddress"]?.stringValue ?? "")/32
            DNS = \(lanIP)

            [Peer]
            PublicKey = \(server?["PublicKey"]?.stringValue ?? "")
            AllowedIPs = 0.0.0.0/0
            Endpoint = \(publicIP):\(server?["ListenPort"]?.intValue ?? 51820)

            """
    }

    /// The configuration a VPN device got when it was added, as the app keeps it (07 › P3.8): for one whose keys the
    /// demo made, e.g. the household's `DemoHousehold.vpnDeviceAddedHere`, with where it finds the router as it was
    /// added (`ExtraData`). nil for another, e.g. one of the recording's.
    public func vpnConfiguration(of name: String) -> String? {
        guard let clients = fixture.entry(for: Self.vpnClients)?.answer?["status"]?.objectValue,
            let path = clients.keys.sorted().first(where: { clients[$0]?["Alias"]?.stringValue == name }),
            let client = clients[path], let number = Self.number(in: path)
        else { return nil }
        let privateKey = Self.vpnPrivateKey(number)
        guard let key = client["PublicKey"]?.stringValue,
            key == InternetBox.WireGuard.publicKey(ofPrivateKey: privateKey)
        else { return nil }
        var configuration = vpnConfiguration(client, privateKey: privateKey)
        // As `WireGuard.addClient(name:endpoint:intranetAccess:)` did.
        if let endpoint = client["ExtraData"]?.stringValue?.split(separator: ";", omittingEmptySubsequences: false)
            .first, !endpoint.isEmpty,
            let match = configuration.firstMatch(of: /Endpoint = \d+\.\d+\.\d+\.\d+/.asciiOnlyDigits())
        {
            configuration.replaceSubrange(match.range, with: "Endpoint = \(endpoint)")
        }
        return configuration
    }

    // MARK: - Restart

    /// Restarts the router: it doesn't answer for `restartDuration`, and its event channels and speed test end. The
    /// start is counted and kept in its history, with the reason for the shutdown before.
    func restart(reason: String, at now: Date) -> JSONValue {
        let end = now.addingTimeInterval(restartDuration)
        restartingUntil = end
        bootedAt = end
        channels = [:]
        speedTest = nil
        var counter: Int64?
        editAnswers(to: .sysbus("NMC/Reboot:get")) { answer in
            guard let starts = answer["status"]?["BootCounter"]?.intValue else { return answer }
            counter = starts + 1
            let sinceUpgrade = answer["status"]?["RebootSinceLastUpgrade"]?.intValue ?? 0
            return answer.setting(path: ["status", "BootCounter"], .int(starts + 1))
                .setting(path: ["status", "RebootSinceLastUpgrade"], .int(sinceUpgrade + 1))
        }
        editAnswers(to: .sysbus("NMC/Reboot/Reboot:get")) { answer in
            guard var history = answer["status"]?.objectValue else { return answer }
            let numbers = history.keys.compactMap { Int64($0) }.sorted()
            if let last = numbers.last, let shutdown = history[String(last)] {
                history[String(last)] = shutdown.setting("ShutdownDate", .string(now.formatted(.iso8601)))
                    .setting("ShutdownReason", .string(reason))
            }
            history[String(counter ?? (numbers.last ?? 0) + 1)] = [
                "BootDate": .string(end.formatted(.iso8601)), "BootReason": "NMC",
                "ShutdownDate": "0001-01-01T00:00:00Z", "ShutdownReason": "",
            ]
            // The router keeps its last 10 starts.
            for number in history.keys.compactMap({ Int64($0) }).sorted().dropLast(10) {
                history[String(number)] = nil
            }
            return answer.setting("status", .object(history))
        }
        return ["status": true]
    }

    // MARK: - Speed test

    /// Starts a speed test, which replaces one that runs.
    func startSpeedTest(_ parameters: [String: JSONValue], at now: Date) -> JSONValue {
        speedTest = SpeedTestRun(started: now, origin: parameters["origin"]?.stringValue ?? "webui")
        return ["status": .string(Self.speedTestText([("status", "SUCCESS"), ("downloadDuration", 10_000)]))]
    }

    /// The speed test's state, as the router reports it while it runs (pyinternetbox's tests recorded one): the ping
    /// for 2 s, the download for 10 s and its result for 2 s, then the upload the same way. The progress and the time
    /// left count the download and upload only. About 8.1 Gbit/s down and 7.7 Gbit/s up, as recorded on a 10 Gbit/s
    /// line, a little different each time. Nil when none runs: the fixture's "IDLE".
    func speedTestStatus(at now: Date) -> JSONValue? {
        guard let run = speedTest else { return nil }
        let t = now.timeIntervalSince(run.started)
        let seed = run.started.timeIntervalSince1970
        let download = 8_120 * (1 + 0.012 * sin(seed / 7))
        let upload = 7_680 * (1 + 0.012 * cos(seed / 5))
        let measuring = 0.97 + 0.03 * sin(t * 1.7)
        // `measured`: the seconds of the download and upload done, 0 to 20.
        func status(_ event: String, measured: Double, _ values: [(String, JSONValue)]) -> JSONValue {
            let fields: [(String, JSONValue)] = [
                ("event", .string(event)), ("origin", .string(run.origin)),
                ("progress", .int(Int64(max(1, Int(measured / 20 * 100))))),
                ("time_remaining", Self.number(20 - measured, places: 1)),
            ]
            return ["status": .string(Self.speedTestText(fields + values))]
        }
        switch t {
        case ..<2:
            let ping = Self.number(1.6 + 0.15 * sin(seed), places: 3)
            return status("PROGRESS_PING", measured: 0, [("current_value", ping)])
        case ..<12:
            let speed = Self.number(download * measuring, places: 2)
            return status("PROGRESS_DOWNLOAD", measured: t - 2, [("current_value", speed)])
        case ..<14:
            let result = Self.number(download, places: 2)
            return status("DOWNLOAD_DONE", measured: 10, [("average", result), ("max", result)])
        case ..<24:
            let speed = Self.number(upload * measuring, places: 2)
            return status("PROGRESS_UPLOAD", measured: t - 4, [("current_value", speed)])
        case ..<26:
            let result = Self.number(upload, places: 2)
            return status("UPLOAD_DONE", measured: 20, [("average", result), ("max", result)])
        default:
            speedTest = nil
            return nil
        }
    }

    /// JSON as the speed test writes it, in a string: `{\n\t"event":\t"IDLE"\n}`.
    static func speedTestText(_ fields: [(String, JSONValue)]) -> String {
        let lines = fields.map { "\t\(JSONValue.string($0.0).jsonString()):\t\($0.1.jsonString())" }
        return "{\n" + lines.joined(separator: ",\n") + "\n}"
    }

    /// A number rounded to `places` decimals: a whole one without them.
    static func number(_ value: Double, places: Int) -> JSONValue {
        let scale = pow(10, Double(places))
        let rounded = (value * scale).rounded() / scale
        return rounded == rounded.rounded() ? .int(Int64(rounded)) : .double(rounded)
    }
}

extension String {
    /// The part between a prefix and a suffix, e.g. "wl0" in "NeMo/Intf/wl0:setWLANConfig"; nil without both, or with
    /// nothing between.
    func between(_ prefix: String, _ suffix: String) -> String? {
        guard hasPrefix(prefix), hasSuffix(suffix), count > prefix.count + suffix.count else { return nil }
        return String(dropFirst(prefix.count).dropLast(suffix.count))
    }
}
