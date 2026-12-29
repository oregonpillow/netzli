import Foundation

/// Asks a router for everything the app reads, for a problem report's file (01 › *Reporting a problem*, 02 › Problem
/// reports): a port of `tools/capture_fixtures.py`'s plan. Every read function 05 puts in the app, with its default
/// arguments; `nmc.wan_status` with its details; each kind of schedule, DHCP pool and LED; and each radio, access point
/// and Ethernet port the capabilities name. It only reads.
///
/// Left out: `nmc.backup`, whose result is secret; the event channels and `events.log`, which tells when devices came
/// and went; and the settings of single devices and VPN clients, which need a device's address or a client's name.
public enum RouterRecording {
    /// The read functions it doesn't call, and why.
    public static let leftOut: [String: String] = [
        "nmc.backup": "its result is secret",
        "events.open_channel": "it opens an event channel",
        "events.poll": "it reads an event channel",
        "events.subscribe": "it changes an event channel",
        "events.unsubscribe": "it changes an event channel",
        "events.device_network": "it opens an event channel",
        "events.ethernet_ports": "it opens an event channel",
        "events.log": "it tells when devices came and went",
        "scheduler.device_schedule": "it's a single device's",
        "mst.config": "it's a single device's",
        "mst.stats": "it's a single device's",
        "wireguard.client_status": "it's a single VPN device's",
    ]

    /// Sent for each kind of LED, pool and schedule (led.py, dhcp.py, scheduler.py).
    static let ledTypes = ["Status", "Wireless"]
    static let dhcpPools = ["default", "guest"]
    static let scheduleTypes = ["WLAN", "ToD"]
    /// At most this many requests at a time, as the app's connection sends them (02 › Session).
    static let atOnce = 3

    /// A function to call, with its arguments in Python's names.
    public struct Call: Sendable, Hashable {
        public var function: String
        public var arguments: [String: JSONValue]

        public init(_ function: String, _ arguments: [String: JSONValue] = [:]) {
            self.function = function
            self.arguments = arguments
        }
    }

    /// What it calls, in order: known before the first call, so the screen can count (01 › *Reporting a problem*).
    public static func plan(capabilities: Capabilities?) -> [Call] {
        var calls = FunctionCatalog.functions
            .filter {
                $0.action == .read && leftOut[$0.name] == nil && $0.parameters.allSatisfy { $0.defaultValue != nil }
            }
            .map { Call($0.name) }
        calls.append(Call("nmc.wan_status", ["details": true]))
        calls += scheduleTypes.map { Call("scheduler.complete_schedules", ["schedule_type": .string($0)]) }
        calls += dhcpPools.map { Call("dhcp.static_leases", ["pool": .string($0)]) }
        calls += ledTypes.map { Call("led.status", ["type": .string($0)]) }
        guard let capabilities else { return unique(calls) }

        // By number on an Internet Box 4 (wifi0_bcm, wl0), as capture_fixtures.py sends them; by name on others.
        let radios = Set(capabilities.accessPoints.compactMap(\.radio)).sorted()
        calls += radios.map { Call("wifi.radio", ["id": numbered($0, pattern: "wifi", suffix: "_bcm")]) }
        let accessPoints = capabilities.accessPoints.map(\.name).sorted()
        calls += accessPoints.map { Call("wifi.station_stats", ["id": numbered($0, pattern: "wl", suffix: "")]) }
        let interfaces = ["veip0", "bridge"] + [capabilities.line.interface].compactMap { $0 } + accessPoints
        calls += interfaces.map { Call("sysbus.net_dev_stats", ["interface": .string($0)]) }
        calls += capabilities.ethernetPorts.compactMap { port in
            Int(port.dropFirst(3)).map { Call("lan.ethernet_port", ["port": JSONValue($0)]) }
        }
        return unique(calls)
    }

    /// The router's answers to the plan's calls, as a fixture: what the connection sent and got back, each request
    /// once. A function the router refuses is there with its error. Fails if the router can't be reached any more,
    /// or refuses the login.
    ///
    /// - Parameter progress: called after each call, with how many are done and how many there are.
    public static func record(
        _ connection: any RouterConnection, capabilities: Capabilities?, model: String, firmware: String,
        recordedBy: String? = nil, now: Date = .now,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> Fixture {
        let calls = plan(capabilities: capabilities)
        var results = [[Fixture.Entry]](repeating: [], count: calls.count)
        try await withThrowingTaskGroup(of: (Int, [Fixture.Entry]).self) { group in
            var next = 0
            var done = 0
            func start() {
                guard next < calls.count else { return }
                let index = next
                next += 1
                group.addTask { (index, try await record(calls[index], on: connection)) }
            }
            for _ in 0..<atOnce { start() }
            while let (index, entries) = try await group.next() {
                results[index] = entries
                done += 1
                await progress(done, calls.count)
                start()
            }
        }
        var seen = Set<JSONValue>()
        let entries = results.joined().filter { seen.insert($0.call).inserted }
        return Fixture(
            model: model, firmware: firmware, date: now.formatted(.iso8601.year().month().day()),
            recordedBy: recordedBy, entries: Array(entries))
    }

    /// One call's requests and answers. The router's refusals are answers; losing it, or the login, ends the
    /// recording.
    static func record(_ call: Call, on connection: any RouterConnection) async throws -> [Fixture.Entry] {
        try Task.checkCancellation()
        let recording = RecordingConnection(connection)
        do {
            _ = try await FunctionRegistry.call(
                call.function, arguments: call.arguments, on: InternetBox(connection: recording))
        } catch let error as RouterError {
            switch error {
            case .unreachable, .certificate, .wrongPassword, .loginBlocked: throw error
            case .notPermitted, .notAvailable, .rejected, .invalidInput, .unexpectedAnswer: break
            }
        }
        return Fixture.entries(from: await recording.entries, function: call.function, arguments: call.arguments)
    }

    /// "wifi0_bcm" as 0, "wl1" as 1: what capture_fixtures.py sends; anything else as its name.
    private static func numbered(_ name: String, pattern prefix: String, suffix: String) -> JSONValue {
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return .string(name) }
        let digits = name.dropFirst(prefix.count).dropLast(suffix.count)
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let number = Int(digits) else { return .string(name) }
        return JSONValue(number)
    }

    private static func unique(_ calls: [Call]) -> [Call] {
        var seen = Set<Call>()
        return calls.filter { seen.insert($0).inserted }
    }
}
