import Foundation
import Testing

@testable import InternetBoxKit

/// A case of `Fixtures/golden-requests.json`: a function's arguments, the router's answers, and the requests
/// pyinternetbox sent (02 › Testing).
struct GoldenCase: Sendable, CustomTestStringConvertible {
    let name: String
    /// e.g. "wifi.set_guest_enabled".
    let function: String
    let arguments: [String: JSONValue]
    let answers: [ScriptedConnection.Answer]
    let calls: [JSONValue]
    /// What Python raised, or nil.
    let error: String?

    var testDescription: String { name }

    init(json: JSONValue) throws {
        guard let name = json["case"]?.stringValue, let group = json["group"]?.stringValue,
            let method = json["method"]?.stringValue, let calls = json["calls"]?.arrayValue,
            let answers = json["answers"]?.arrayValue
        else {
            throw RouterError.unexpectedAnswer("Not a golden case: \(json.jsonString().prefix(200))")
        }
        self.name = name
        function = "\(group).\(method)"
        arguments = json["arguments"]?.objectValue ?? [:]
        self.calls = calls
        error = json["error"]?.stringValue
        self.answers = try answers.map { answer in
            if let text = answer.stringValue { return .text(text) }
            guard let status = answer["http_status"]?.intValue, let body = answer["body"]?.stringValue else {
                throw RouterError.unexpectedAnswer("Not an answer: \(answer)")
            }
            return .failure(httpStatus: Int(status), body: body)
        }
    }

    /// Whether the router refused in one of the answers: an HTTP error, or reasons in the body. Then Swift may fail
    /// with the router's error where Python raised its own, e.g. `_set_wlan_mibs`'s ValueError for reasons that come
    /// with HTTP 200.
    var routerRefused: Bool {
        answers.contains { answer in
            switch answer {
            case .failure: true
            case .text(let text): !((try? RouterAnswer(data: Data(text.utf8)))?.errors.isEmpty ?? true)
            }
        }
    }
}

enum GoldenRequests {
    /// `Fixtures/golden-requests.json` at the repository's root, found from this file.
    static let fileURL = URL(filePath: #filePath)
        .deletingLastPathComponent()  // InternetBoxKitTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // InternetBoxKit
        .deletingLastPathComponent()  // Packages
        .deletingLastPathComponent()
        .appending(path: "Fixtures/golden-requests.json")

    static let document: JSONValue = {
        do {
            return try JSONValue(data: Data(contentsOf: fileURL))
        } catch {
            fatalError("Can't read \(fileURL.path): \(error)")
        }
    }()

    static let cases: [GoldenCase] = {
        do {
            return try (document["cases"]?.arrayValue ?? []).map(GoldenCase.init(json:))
        } catch {
            fatalError("Can't read the golden cases: \(error)")
        }
    }()

    /// The cases whose function is in `FunctionRegistry`.
    static var registered: [GoldenCase] {
        cases.filter { FunctionRegistry.functions[$0.function] != nil }
    }
}

@Suite("Golden requests")
struct GoldenRequestTests {
    /// The catalog's functions that `FunctionRegistry` doesn't have yet. Until P4 this list may shrink but never grow;
    /// in P4 it must become empty (07 › P0.9). Take a function off it in the change that registers it.
    static let notYetRegistered: Set<String> = [
        "devices.block", "devices.memory_status", "devices.remove", "devices.rename", "devices.set_type",
        "devices.unblock", "devices.wake_on_lan",
        "dhcp.add_static_lease", "dhcp.delete_static_lease", "dhcp.static_leases",
        "dns.set_device_servers", "dns.set_device_servers_ipv6", "dns.user", "dns.user_ipv6",
        "dyndns.hosts",
        "events.device_network", "events.ethernet_ports", "events.log", "events.open_channel", "events.poll",
        "events.subscribe", "events.unsubscribe",
        "firewall.delete_dmz", "firewall.delete_port_forwarding", "firewall.dmz", "firewall.ipv6_level",
        "firewall.level", "firewall.port_forwarding", "firewall.set_dmz", "firewall.set_ipv6_level",
        "firewall.set_level", "firewall.set_port_forwarding", "firewall.set_upnp_enabled", "firewall.status",
        "http_service.current_user",
        "led.set", "led.status",
        "mitigation.status",
        "mst.config", "mst.delete", "mst.get", "mst.set", "mst.stats", "mst.status",
        "nmc.backup", "nmc.ip_conflicts", "nmc.lan_ip", "nmc.reboot", "nmc.reboot_history", "nmc.reboot_info",
        "nmc.restore",
        "scheduler.complete_schedules", "scheduler.device_schedule", "scheduler.enable_device_schedule",
        "scheduler.enable_wifi_schedule", "scheduler.override_device_schedule", "scheduler.remove_device_schedule",
        "scheduler.remove_wifi_schedule", "scheduler.set_device_schedule", "scheduler.set_wifi_schedule",
        "scheduler.wifi_schedule",
        "speedtest.start", "speedtest.status",
        "sysbus.net_dev_stats", "sysbus.time", "sysbus.veip",
        "temperature.sensor",
        "wifi.activation_timer", "wifi.guest", "wifi.radio", "wifi.scan", "wifi.search_channel", "wifi.set_channel",
        "wifi.set_enabled", "wifi.set_guest_enabled", "wifi.set_guest_network", "wifi.set_network",
        "wifi.set_steering_enabled", "wifi.station_stats", "wifi.steering",
        "wireguard.add_client", "wireguard.client_status", "wireguard.clients", "wireguard.delete_client",
        "wireguard.server_status", "wireguard.set_client", "wireguard.set_server_enabled",
    ]

    @Test("Same requests as pyinternetbox", arguments: GoldenRequests.registered)
    func sameRequests(_ golden: GoldenCase) async throws {
        let connection = ScriptedConnection(answers: golden.answers)
        var thrown: (any Error)?
        do {
            _ = try await FunctionRegistry.call(
                golden.function, arguments: golden.arguments, on: InternetBox(connection: connection))
        } catch {
            thrown = error
        }
        let requests = await connection.requests.map { $0.json(includingAuth: true) }
        Self.compare(requests, golden.calls)

        switch (golden.error, thrown) {
        case (nil, nil):
            break
        case (nil, let error?):
            Issue.record("Python didn't fail, Swift threw: \(error)")
        case (let expected?, nil):
            Issue.record("Python failed, Swift didn't: \(expected)")
        case (let expected?, let error?):
            switch error as? RouterError {
            case .invalidInput:
                break
            case .rejected, .notAvailable, .notPermitted:
                #expect(
                    golden.routerRefused, "Swift failed with the router's error, but the router didn't refuse: \(error)"
                )
            default:
                Issue.record(
                    "Python failed with “\(expected)”, Swift with an error that isn't an input check: \(error)")
            }
        }
    }

    /// Records the first request that differs, readably.
    static func compare(_ sent: [JSONValue], _ expected: [JSONValue]) {
        for (index, (request, golden)) in zip(sent, expected).enumerated() where request != golden {
            Issue.record(
                "Request \(index + 1) differs.\nSwift:  \(request.jsonString())\nPython: \(golden.jsonString())")
            return
        }
        if sent.count != expected.count {
            Issue.record(
                "Swift sent \(sent.count) requests, Python \(expected.count).\nSwift:  \(sent.map { $0["path"] ?? .null })\nPython: \(expected.map { $0["path"] ?? .null })"
            )
        }
    }

    @Test("Every function in the app has golden cases")
    func everyFunctionHasCases() {
        let catalog = Set(FunctionCatalog.functions.map(\.name))
        let covered = Set(GoldenRequests.cases.map(\.function))
        #expect(catalog.subtracting(covered).sorted() == [], "in the catalog without golden cases")
        #expect(covered.subtracting(catalog).sorted() == [], "golden cases for functions that aren't in the app")
        #expect(GoldenRequests.document["pyinternetbox"]?.stringValue?.count == 40, "pyinternetbox's commit")
    }

    @Test("The registry has the catalog's functions, except those not registered yet")
    func registryMatchesCatalog() {
        let catalog = Set(FunctionCatalog.functions.map(\.name))
        let registered = FunctionRegistry.names
        #expect(registered.subtracting(catalog).sorted() == [], "registered, but not in the catalog")
        #expect(
            catalog.subtracting(registered).sorted() == Self.notYetRegistered.sorted(),
            "Update notYetRegistered: take off the functions you registered.")
    }

    @Test("Arguments a function doesn't have are an input error")
    func unknownArguments() async throws {
        let connection = ScriptedConnection(texts: [])
        let box = InternetBox(connection: connection)
        await #expect(throws: RouterError.self) {
            try await FunctionRegistry.call("lan.ethernet_port", arguments: ["prot": 3], on: box)
        }
        await #expect(throws: RouterError.self) {
            try await FunctionRegistry.call("lan.ethernet_port", arguments: ["port": "3"], on: box)
        }
        await #expect(throws: RouterError.self) {
            try await FunctionRegistry.call("wifi.nonexistent", on: box)
        }
        #expect(await connection.requests.isEmpty)
    }
}
