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
        // A password given in the wrong shape mustn't show up in the message.
        let given = Secrets.isSecretKey(name) ? Secrets.hidden : values[name]?.jsonString() ?? "nothing"
        return .invalidInput("\(function): \(name) must be \(expected), got \(given).")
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

    /// A text, or a whole number as its digits, e.g. an access point's name or number.
    public func stringOrInt(_ name: String) throws -> String {
        switch value(name) {
        case .string(let text)?: text
        case .int(let number)?: String(number)
        default: throw wrong(name, "a whole number or text")
        }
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

    public func optionalInt(_ name: String) throws -> Int? {
        guard value(name) != nil else { return nil }
        return try int(name)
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

    /// A Wi-Fi radio's name: as in pyinternetbox, a number, or a text of digits, is the radio "wifi" and the number
    /// and "_bcm", an Internet Box 4's; anything else is the name, e.g. "rad6g0". (wifi.py: _radio_interface)
    public func radio(_ name: String) throws -> String {
        let id = try stringOrInt(name)
        let isNumber = !id.isEmpty && id.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
        return isNumber ? "wifi\(id)_bcm" : id
    }

    /// A Wi-Fi band, e.g. "2.4GHz".
    public func band(_ name: String) throws -> WiFiBand {
        let text = try string(name)
        guard let band = WiFiBand(rawValue: text) else {
            throw RouterError.invalidInput("The band must be “2.4GHz”, “5GHz” or “6GHz”, not “\(text)”.")
        }
        return band
    }

    public func optionalBand(_ name: String) throws -> WiFiBand? {
        guard value(name) != nil else { return nil }
        return try band(name)
    }

    /// A port or a range as text, e.g. "443" or "8000-8010": Python takes a number too, as `str(port)`. (firewall.py:
    /// set_port_forwarding)
    public func port(_ name: String) throws -> String {
        switch value(name) {
        case .string(let text)?: text
        case .int(let number)?: String(number)
        default: throw wrong(name, "a port such as 443, or a range such as “8000-8010”")
        }
    }

    public func optionalPort(_ name: String) throws -> String? {
        guard value(name) != nil else { return nil }
        return try port(name)
    }

    /// A Wi-Fi channel: a whole number, or "auto" for the router's choice. (wifi.py: set_channel)
    public func channel(_ name: String) throws -> WiFiChannel {
        switch value(name) {
        case .string("auto")?:
            return .automatic
        case .int(let number)?:
            if let whole = Int(exactly: number) { return .number(whole) }
        default:
            break
        }
        throw wrong(name, "a whole number or “auto”")
    }

    /// A list of texts, e.g. MAC addresses.
    public func stringList(_ name: String) throws -> [String] {
        guard let items = value(name)?.arrayValue else { throw wrong(name, "a list of texts") }
        return try items.map { item in
            guard let text = item.stringValue else { throw wrong(name, "a list of texts") }
            return text
        }
    }

    /// A file's bytes, given as base64 for Python's file path (02 › The API groups).
    public func base64(_ name: String) throws -> Data {
        guard let text = value(name)?.stringValue, let data = Data(base64Encoded: text) else {
            throw wrong(name, "a file's bytes as base64")
        }
        return data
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

    /// Schedule periods, `[{"begin", "end"}]`, with times in seconds since Monday 00:00 or like "Tue 07:30".
    /// (scheduler.py: _blocked_periods, _week_seconds)
    public func periods(_ name: String) throws -> [Schedule.Period] {
        guard let items = value(name)?.arrayValue else { throw wrong(name, "a list of periods") }
        return try items.map { item in
            guard let begin = item["begin"], let end = item["end"] else {
                throw wrong(name, "a list of periods, each with a begin and an end")
            }
            return Schedule.Period(
                begin: try InternetBox.Scheduler.weekSeconds(begin), end: try InternetBox.Scheduler.weekSeconds(end))
        }
    }

    /// Minutes for days of the week, e.g. `{"Sat": 240, "sunday": 300}`: a day is named by its first three letters.
    /// (mst.py: set)
    public func minutesByDay(_ name: String) throws -> [Weekday: Int]? {
        guard let value = value(name) else { return nil }
        guard let object = value.objectValue else { throw wrong(name, "minutes by day, e.g. {\"Sat\": 240}") }
        var minutes: [Weekday: Int] = [:]
        for key in object.keys.sorted() {
            let prefix = key.prefix(3)
            let routerKey = prefix.prefix(1).uppercased() + prefix.dropFirst().lowercased()
            guard let day = Weekday.allCases.first(where: { $0.routerKey == routerKey }) else {
                throw RouterError.invalidInput("“\(routerKey)” isn't a day. Use Mon, Tue, Wed, Thu, Fri, Sat or Sun.")
            }
            guard case .int(let number) = object[key], let whole = Int(exactly: number) else {
                throw wrong(name, "minutes by day, e.g. {\"Sat\": 240}")
            }
            minutes[day] = whole
        }
        return minutes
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
        "devices.block": { box, arguments in try await box.devices.block(mac: arguments.string("mac")).json },
        "devices.get": { box, arguments in
            try await box.devices.get(
                expression: arguments.optionalString("expression"), flags: arguments.optionalString("flags")
            ).json
        },
        "devices.info": { box, _ in try await box.devices.info().json },
        "devices.memory_status": { box, _ in try await box.devices.memoryStatus().json },
        "devices.network_xt": { box, _ in try await box.devices.networkXT().json },
        "devices.remove": { box, arguments in try await box.devices.remove(mac: arguments.string("mac")).json },
        "devices.rename": { box, arguments in
            try await box.devices.rename(key: arguments.string("key"), name: arguments.string("name")).json
        },
        "devices.set_type": { box, arguments in
            try await box.devices.setType(key: arguments.string("key"), deviceType: arguments.string("device_type"))
                .json
        },
        "devices.summary": { box, _ in try JSONValue(encoding: await box.devices.summary()) },
        "devices.unblock": { box, arguments in try await box.devices.unblock(mac: arguments.string("mac")).json },
        "devices.wake_on_lan": { box, arguments in
            try await box.devices.wakeOnLAN(mac: arguments.string("mac")).json
        },
        // dhcp
        "dhcp.add_static_lease": { box, arguments in
            let pool = try InternetBox.DHCP.Pool(checking: arguments.optionalString("pool") ?? "default")
            return try await box.dhcp.addStaticLease(
                mac: arguments.string("mac"), ip: arguments.string("ip"), pool: pool
            ).json
        },
        "dhcp.change_static_lease": { box, arguments in
            let pool = try InternetBox.DHCP.Pool(checking: arguments.optionalString("pool") ?? "default")
            return try await box.dhcp.changeStaticLease(
                mac: arguments.string("mac"), ip: arguments.string("ip"), pool: pool
            ).json
        },
        "dhcp.delete_static_lease": { box, arguments in
            let pool = try InternetBox.DHCP.Pool(checking: arguments.optionalString("pool") ?? "default")
            return try await box.dhcp.deleteStaticLease(mac: arguments.string("mac"), pool: pool).json
        },
        "dhcp.static_leases": { box, arguments in
            let pool = try InternetBox.DHCP.Pool(checking: arguments.optionalString("pool") ?? "default")
            return try await box.dhcp.staticLeases(pool: pool).json
        },
        // dns
        "dns.set_device_servers": { box, arguments in
            try await box.dns.setDeviceServers(arguments.stringList("servers")).json
        },
        "dns.set_device_servers_ipv6": { box, arguments in
            try await box.dns.setDeviceServersIPv6(arguments.stringList("servers")).json
        },
        "dns.user": { box, _ in try await box.dns.user().json },
        "dns.user_ipv6": { box, _ in try await box.dns.userIPv6().json },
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
        // firewall
        "firewall.delete_dmz": { box, _ in try await box.firewall.deleteDMZ().json },
        "firewall.delete_port_forwarding": { box, arguments in
            try await box.firewall.deletePortForwarding(name: arguments.string("name")).json
        },
        "firewall.dmz": { box, _ in try await box.firewall.dmz().json },
        "firewall.enable_port_forwarding": { box, arguments in
            try await box.firewall.enablePortForwarding(
                name: arguments.string("name"), enable: arguments.bool("enable", default: true)
            ).json
        },
        "firewall.ipv6_level": { box, _ in try await box.firewall.ipv6Level().json },
        "firewall.level": { box, _ in try await box.firewall.level().json },
        "firewall.port_forwarding": { box, _ in try await box.firewall.portForwarding().json },
        "firewall.set_dmz": { box, arguments in
            try await box.firewall.setDMZ(destinationIP: arguments.string("destination_ip")).json
        },
        "firewall.set_ipv6_level": { box, arguments in
            try await box.firewall.setIPv6Level(InternetBox.Firewall.IPv6Level(checking: arguments.string("level")))
                .json
        },
        "firewall.set_level": { box, arguments in
            try await box.firewall.setLevel(InternetBox.Firewall.Level(checking: arguments.string("level"))).json
        },
        "firewall.set_port_forwarding": { box, arguments in
            try await box.firewall.setPortForwarding(
                name: arguments.string("name"), destinationIP: arguments.string("destination_ip"),
                externalPort: arguments.port("external_port"), internalPort: arguments.optionalPort("internal_port"),
                protocol: InternetBox.Firewall.PortProtocol(
                    checking: arguments.optionalString("protocol") ?? InternetBox.Firewall.PortProtocol.both.rawValue),
                enabled: arguments.bool("enabled", default: true)
            ).json
        },
        "firewall.set_upnp_enabled": { box, arguments in
            try await box.firewall.setUPnPEnabled(arguments.bool("enable")).json
        },
        "firewall.status": { box, _ in try await box.firewall.status().json },
        // http_service
        "http_service.current_user": { box, _ in try await box.httpService.currentUser().json },
        // lan
        "lan.ethernet_port": { box, arguments in
            try await box.lan.ethernetPort(arguments.int("port", default: 4)).json
        },
        // led
        "led.set": { box, arguments in
            try await box.led.set(
                InternetBox.LED.Light(checking: arguments.string("type")),
                brightness: arguments.int("brightness", default: 100)
            ).json
        },
        "led.status": { box, arguments in
            try await box.led.status(InternetBox.LED.Light(checking: arguments.string("type"))).json
        },
        // mitigation
        "mitigation.status": { box, _ in try await box.mitigation.status().json },
        // mst
        "mst.config": { box, arguments in try await box.mst.config(id: arguments.string("id")).json },
        "mst.delete": { box, arguments in try await box.mst.delete(mac: arguments.string("mac")).json },
        "mst.get": { box, _ in try await box.mst.get().json },
        "mst.set": { box, arguments in
            try await box.mst.set(
                mac: arguments.string("mac"), enable: arguments.bool("enable", default: true),
                minutesPerDay: arguments.optionalInt("minutes_per_day"),
                allowedTime: arguments.minutesByDay("allowed_time")
            ).json
        },
        "mst.stats": { box, arguments in try await box.mst.stats(id: arguments.string("id")).json },
        "mst.status": { box, _ in try await box.mst.status().json },
        // nmc
        "nmc.backup": { box, _ in .string(String(decoding: try await box.nmc.backup(), as: UTF8.self)) },
        "nmc.ip_conflicts": { box, _ in try await box.nmc.ipConflicts().json },
        "nmc.lan_ip": { box, _ in try await box.nmc.lanIP().json },
        // Python's default reason; the app sends "Netzli".
        "nmc.reboot": { box, arguments in
            try await box.nmc.reboot(reason: arguments.optionalString("reason") ?? "pyinternetbox").json
        },
        "nmc.reboot_history": { box, _ in try await box.nmc.rebootHistory().json },
        "nmc.reboot_info": { box, _ in try await box.nmc.rebootInfo().json },
        "nmc.restore": { box, arguments in .string(try await box.nmc.restore(arguments.base64("file_base64"))) },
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
        "scheduler.enable_device_schedule": { box, arguments in
            try await box.scheduler.enableDeviceSchedule(
                mac: arguments.string("mac"), enable: arguments.bool("enable", default: true)
            ).json
        },
        "scheduler.enable_wifi_schedule": { box, arguments in
            try await box.scheduler.enableWiFiSchedule(enable: arguments.bool("enable", default: true)).json
        },
        "scheduler.override_device_schedule": { box, arguments in
            let access = try InternetBox.Scheduler.Access(checking: arguments.string("access"))
            return try await box.scheduler.overrideDeviceSchedule(
                mac: arguments.string("mac"), access: access,
                untilNextChange: arguments.bool("until_next_change", default: false)
            ).json
        },
        "scheduler.remove_device_schedule": { box, arguments in
            try await box.scheduler.removeDeviceSchedule(mac: arguments.string("mac")).json
        },
        "scheduler.remove_wifi_schedule": { box, _ in try await box.scheduler.removeWiFiSchedule().json },
        "scheduler.set_device_schedule": { box, arguments in
            try await box.scheduler.setDeviceSchedule(
                mac: arguments.string("mac"), blockedPeriods: arguments.periods("blocked_periods"),
                enable: arguments.bool("enable", default: true)
            ).json
        },
        "scheduler.set_wifi_schedule": { box, arguments in
            try await box.scheduler.setWiFiSchedule(
                offPeriods: arguments.periods("off_periods"), enable: arguments.bool("enable", default: true)
            ).json
        },
        "scheduler.wifi_schedule": { box, _ in try await box.scheduler.wifiSchedule().json },
        // speedtest
        "speedtest.start": { box, arguments in
            try await box.speedtest.start(
                origin: arguments.optionalString("origin") ?? "webui",
                waitForLANResult: arguments.bool("wait_for_lan_result", default: false)
            ).json
        },
        "speedtest.status": { box, _ in try await box.speedtest.status().json },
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
        "wifi.radio": { box, arguments in try await box.wifi.radio(arguments.radio("id")).json },
        "wifi.scan": { box, arguments in try await box.wifi.scan(arguments.radio("id")).json },
        "wifi.search_channel": { box, arguments in
            try await box.wifi.searchChannel(band: arguments.band("band")).json
        },
        "wifi.set_band_enabled": { box, arguments in
            try await box.wifi.setBandEnabled(arguments.band("band"), arguments.bool("enable")).json
        },
        "wifi.set_channel": { box, arguments in
            try await box.wifi.setChannel(
                band: arguments.band("band"), channel: arguments.channel("channel"),
                width: arguments.optionalString("bandwidth")
            ).json
        },
        "wifi.set_enabled": { box, arguments in try await box.wifi.setEnabled(arguments.bool("enable")).json },
        "wifi.set_guest_enabled": { box, arguments in
            try await box.wifi.setGuestEnabled(arguments.bool("enable"), hours: arguments.int("hours", default: 0)).json
        },
        "wifi.set_guest_network": { box, arguments in
            try await box.wifi.setGuestNetwork(
                ssid: arguments.optionalString("ssid"), password: arguments.optionalString("password")
            ).json
        },
        "wifi.set_network": { box, arguments in
            try await box.wifi.setNetwork(
                ssid: arguments.optionalString("ssid"), password: arguments.optionalString("password"),
                visible: arguments.optionalBool("visible"), band: arguments.optionalBand("band")
            ).json
        },
        "wifi.set_steering_enabled": { box, arguments in
            try await box.wifi.setSteeringEnabled(arguments.bool("enable")).json
        },
        "wifi.ssid": { box, _ in try await box.wifi.ssid().json },
        "wifi.station_stats": { box, arguments in
            // As in pyinternetbox, a number, or a text of digits, is the access point "wl" and the number.
            let id = try arguments.stringOrInt("id")
            let isNumber = !id.isEmpty && id.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
            return try await box.wifi.stationStats(accessPoint: isNumber ? "wl\(id)" : id).json
        },
        "wifi.status": { box, _ in try await box.wifi.status().json },
        "wifi.steering": { box, _ in try await box.wifi.steering().json },
        "wifi.summary": { box, _ in try JSONValue(encoding: await box.wifi.summary()) },
        // wireguard
        // The result of `wireguard.add_client` is a secret: the VPN device's configuration, with its private key.
        "wireguard.add_client": { box, arguments in
            try await box.wireguard.addClient(
                name: arguments.string("name"), endpoint: arguments.optionalString("endpoint"),
                intranetAccess: arguments.bool("intranet_access", default: true)
            ).json
        },
        "wireguard.app_status": { box, _ in try await box.wireguard.appStatus().json },
        "wireguard.client_status": { box, arguments in
            try await box.wireguard.clientStatus(alias: arguments.string("alias")).json
        },
        "wireguard.clients": { box, _ in try await box.wireguard.clients().json },
        "wireguard.delete_client": { box, arguments in
            try await box.wireguard.deleteClient(name: arguments.string("name")).json
        },
        "wireguard.server_status": { box, _ in try await box.wireguard.serverStatus().json },
        "wireguard.set_client": { box, arguments in
            try await box.wireguard.setClient(
                name: arguments.string("name"), enabled: arguments.optionalBool("enabled"),
                intranetAccess: arguments.optionalBool("intranet_access")
            ).json
        },
        "wireguard.set_server_enabled": { box, arguments in
            try await box.wireguard.setServerEnabled(arguments.bool("enable")).json
        },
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
