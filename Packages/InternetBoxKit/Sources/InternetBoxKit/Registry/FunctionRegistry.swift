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
        "devices.network_xt": { box, _ in try await box.devices.networkXT().json },
        "devices.summary": { box, _ in try JSONValue(encoding: await box.devices.summary()) },
        // lan
        "lan.ethernet_port": { box, arguments in
            try await box.lan.ethernetPort(arguments.int("port", default: 4)).json
        },
        // nmc
        "nmc.status": { box, _ in try await box.nmc.status().json },
        "nmc.wan_status": { box, arguments in
            try await box.nmc.wanStatus(details: arguments.bool("details", default: false)).json
        },
        // sysbus
        "sysbus.mibs": { box, arguments in
            try await box.sysbus.mibs(
                flag: arguments.optionalString("flag") ?? InternetBox.Sysbus.internetInterfaces
            ).json
        },
        "sysbus.net_dev_stats": { box, arguments in
            try await box.sysbus.netDevStats(interface: arguments.optionalString("interface") ?? "veip0").json
        },
        // wifi
        "wifi.ssid": { box, _ in try await box.wifi.ssid().json },
        "wifi.status": { box, _ in try await box.wifi.status().json },
        "wifi.summary": { box, _ in try JSONValue(encoding: await box.wifi.summary()) },
        // wireguard
        "wireguard.app_status": { box, _ in try await box.wireguard.appStatus().json },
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
