import Foundation

/// A function's arguments as JSON, with Python's names and shapes, as golden-requests.json and `ibox-probe call` give
/// them (02 › The API groups). A shape that can't be converted is `invalidInput`.
public struct Arguments: Sendable {
    public let values: [String: JSONValue]
    let function: String

    public init(_ values: [String: JSONValue], function: String) {
        self.values = values
        self.function = function
    }

    private func value(_ name: String) -> JSONValue? {
        guard let value = values[name], !value.isNull else { return nil }
        return value
    }

    private func wrong(_ name: String, _ expected: String) -> RouterError {
        .invalidInput("\(function): \(name) must be \(expected), got \(values[name]?.jsonString() ?? "nothing").")
    }

    public func string(_ name: String) throws -> String {
        guard let text = value(name)?.stringValue else { throw wrong(name, "text") }
        return text
    }

    public func optionalString(_ name: String) throws -> String? {
        guard let value = value(name) else { return nil }
        guard let text = value.stringValue else { throw wrong(name, "text or null") }
        return text
    }

    public func int(_ name: String, default fallback: Int? = nil) throws -> Int {
        guard let value = value(name) else {
            if let fallback { return fallback }
            throw wrong(name, "a whole number")
        }
        guard case .int(let number) = value, let result = Int(exactly: number) else {
            throw wrong(name, "a whole number")
        }
        return result
    }

    public func bool(_ name: String, default fallback: Bool? = nil) throws -> Bool {
        guard let value = value(name) else {
            if let fallback { return fallback }
            throw wrong(name, "true or false")
        }
        guard case .bool(let flag) = value else { throw wrong(name, "true or false") }
        return flag
    }

    public func optionalBool(_ name: String) throws -> Bool? {
        guard let value = value(name) else { return nil }
        guard case .bool(let flag) = value else { throw wrong(name, "true, false or null") }
        return flag
    }

    /// The raw JSON, for arguments that are lists or objects.
    public func json(_ name: String) -> JSONValue? {
        value(name)
    }

    /// A list of texts, e.g. MAC addresses.
    public func stringList(_ name: String) throws -> [String] {
        guard let items = value(name)?.arrayValue else { throw wrong(name, "a list of texts") }
        return try items.map { item in
            guard let text = item.stringValue else { throw wrong(name, "a list of texts") }
            return text
        }
    }

    public func optionalStringList(_ name: String) throws -> [String]? {
        guard value(name) != nil else { return nil }
        return try stringList(name)
    }

    /// A list of objects, e.g. event subscriptions.
    public func objectList(_ name: String) throws -> [JSONValue] {
        guard let items = value(name)?.arrayValue, items.allSatisfy({ $0.objectValue != nil }) else {
            throw wrong(name, "a list of objects")
        }
        return items
    }
}

/// Maps each function's name to its Swift function (02 › The API groups). The golden tests and `ibox-probe call` go
/// through it. A test compares it with `FunctionCatalog`: from P4 on, it must have exactly the catalog's functions.
public enum FunctionRegistry {
    /// A function: its arguments in, its result as JSON out. Raw functions give the router's whole answer; typed ones
    /// their value, encoded.
    public typealias Function = @Sendable (InternetBox, Arguments) async throws -> JSONValue

    public static let functions: [String: Function] = [
        // devices
        "devices.get": { box, arguments in
            try await box.devices.get(
                expression: arguments.optionalString("expression"), flags: arguments.optionalString("flags")
            ).json
        },
        "devices.info": { box, _ in try await box.devices.info().json },
        "devices.memory_status": { box, _ in try await box.devices.memoryStatus().json },
        "devices.network_xt": { box, _ in try await box.devices.networkXT().json },
        "devices.summary": { box, _ in try JSONValue(encoding: await box.devices.summary()) },
        // dhcp
        "dhcp.static_leases": { box, arguments in
            let pool = try InternetBox.DHCP.Pool(checking: arguments.optionalString("pool") ?? "default")
            return try await box.dhcp.staticLeases(pool: pool).json
        },
        // dyndns
        "dyndns.hosts": { box, _ in try await box.dyndns.hosts().json },
        // events
        "events.device_network": { box, arguments in
            try await box.events.deviceNetwork(macs: arguments.stringList("macs")).json
        },
        "events.ethernet_ports": { box, arguments in
            try await box.events.ethernetPorts(arguments.optionalStringList("ports")).json
        },
        "events.log": { box, arguments in try await box.events.log(mac: arguments.string("mac")).json },
        "events.open_channel": { box, arguments in
            try await box.events.openChannel(events: arguments.objectList("events")).json
        },
        "events.poll": { box, arguments in try await box.events.poll(id: arguments.int("id")).json },
        "events.subscribe": { box, arguments in
            try await box.events.subscribe(events: arguments.objectList("events"), id: arguments.int("id")).json
        },
        "events.unsubscribe": { box, arguments in
            try await box.events.unsubscribe(events: arguments.objectList("events"), id: arguments.int("id")).json
        },
        // http_service
        "http_service.current_user": { box, _ in try await box.httpService.currentUser().json },
        // lan
        "lan.ethernet_port": { box, arguments in
            try await box.lan.ethernetPort(arguments.int("port", default: 4)).json
        },
        // led
        "led.status": { box, arguments in
            try await box.led.status(InternetBox.LED.Light(checking: arguments.string("type"))).json
        },
        // mitigation
        "mitigation.status": { box, _ in try await box.mitigation.status().json },
        // mst
        "mst.config": { box, arguments in try await box.mst.config(id: arguments.string("id")).json },
        "mst.get": { box, _ in try await box.mst.get().json },
        "mst.stats": { box, arguments in try await box.mst.stats(id: arguments.string("id")).json },
        "mst.status": { box, _ in try await box.mst.status().json },
        // nmc
        "nmc.ip_conflicts": { box, _ in try await box.nmc.ipConflicts().json },
        "nmc.lan_ip": { box, _ in try await box.nmc.lanIP().json },
        "nmc.reboot_history": { box, _ in try await box.nmc.rebootHistory().json },
        "nmc.reboot_info": { box, _ in try await box.nmc.rebootInfo().json },
        "nmc.status": { box, _ in try await box.nmc.status().json },
        "nmc.wan_status": { box, arguments in
            try await box.nmc.wanStatus(details: arguments.bool("details", default: false)).json
        },
        // scheduler
        "scheduler.complete_schedules": { box, arguments in
            try await box.scheduler.completeSchedules(type: arguments.optionalString("schedule_type") ?? "WLAN").json
        },
        "scheduler.device_schedule": { box, arguments in
            try await box.scheduler.deviceSchedule(mac: arguments.string("mac")).json
        },
        "scheduler.wifi_schedule": { box, _ in try await box.scheduler.wifiSchedule().json },
        // sysbus
        "sysbus.mibs": { box, arguments in
            try await box.sysbus.mibs(
                flag: arguments.optionalString("flag") ?? InternetBox.Sysbus.internetInterfaces
            ).json
        },
        "sysbus.net_dev_stats": { box, arguments in
            try await box.sysbus.netDevStats(interface: arguments.optionalString("interface") ?? "veip0").json
        },
        "sysbus.time": { box, _ in try await box.sysbus.time().json },
        "sysbus.veip": { box, _ in try await box.sysbus.veip().json },
        // temperature
        "temperature.sensor": { box, _ in try await box.temperature.sensor().json },
        // wifi
        "wifi.activation_timer": { box, _ in try await box.wifi.activationTimer().json },
        "wifi.guest": { box, _ in try await box.wifi.guest().json },
        "wifi.radio": { box, arguments in try await box.wifi.radio(id: arguments.int("id")).json },
        "wifi.ssid": { box, _ in try await box.wifi.ssid().json },
        "wifi.station_stats": { box, arguments in try await box.wifi.stationStats(id: arguments.int("id")).json },
        "wifi.status": { box, _ in try await box.wifi.status().json },
        "wifi.summary": { box, _ in try JSONValue(encoding: await box.wifi.summary()) },
        // wireguard
        "wireguard.app_status": { box, _ in try await box.wireguard.appStatus().json },
        "wireguard.client_status": { box, arguments in
            try await box.wireguard.clientStatus(alias: arguments.string("alias")).json
        },
        "wireguard.clients": { box, _ in try await box.wireguard.clients().json },
        "wireguard.server_status": { box, _ in try await box.wireguard.serverStatus().json },
    ]

    public static var names: Set<String> { Set(functions.keys) }

    /// Calls a function by its name with Python's argument names, e.g. `call("lan.ethernet_port", ["port": 3])`.
    /// Arguments the function doesn't have are `invalidInput`.
    public static func call(
        _ name: String, arguments: [String: JSONValue] = [:], on box: InternetBox
    ) async throws -> JSONValue {
        guard let function = functions[name] else {
            throw RouterError.invalidInput("\(name) isn't a function of the app.")
        }
        if let catalog = FunctionCatalog.function(named: name) {
            // Python's file paths are the file's bytes here, as base64 (02 › The API groups).
            let known = catalog.parameters.map { $0.name == "path" ? "file_base64" : $0.name }
            if let unknown = arguments.keys.sorted().first(where: { !known.contains($0) }) {
                let expected = known.isEmpty ? "none" : known.joined(separator: ", ")
                throw RouterError.invalidInput("\(name) has no argument \(unknown). Its arguments: \(expected).")
            }
        }
        return try await function(box, Arguments(arguments, function: name))
    }
}
