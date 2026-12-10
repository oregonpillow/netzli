import Foundation

extension InternetBox {
    /// The firewall: its levels, UPnP, port forwarding and the DMZ (firewall.py). Custom rules, IPv6 pinholes and the
    /// rest are left out (05).
    public struct Firewall: Sendable {
        let connection: any RouterConnection

        /// The IPv4 firewall level. The router's web page sets it together with the IPv6 level, as one mode
        /// (`FirewallMode`, 03).
        public enum Level: String, Sendable, Hashable, Codable, CaseIterable {
            /// "Off" on the router's web page.
            case low = "Low"
            /// "Standard" on the router's web page ("Balanced" in pyinternetbox).
            case medium = "Medium"
            /// "Strict" on the router's web page.
            case high = "High"
            /// The custom rules, which the app leaves out (05).
            case custom = "Custom"

            /// The level of Python's name, e.g. "High". Throws `invalidInput` for another name.
            public init(checking name: String) throws {
                guard let level = Level(rawValue: name) else {
                    throw RouterError.invalidInput(
                        "The IPv4 firewall level must be “Low”, “Medium”, “High” or “Custom”, not “\(name)”.")
                }
                self = level
            }
        }

        /// The IPv6 firewall level (`Level`).
        public enum IPv6Level: String, Sendable, Hashable, Codable, CaseIterable {
            /// "Off" on the router's web page.
            case off = "Off"
            /// "Standard" on the router's web page ("Balanced" in pyinternetbox).
            case medium = "Medium"
            /// "Strict" on the router's web page.
            case high = "High"
            /// The custom rules, which the app leaves out (05).
            case custom = "Custom"

            /// The level of Python's name, e.g. "High". Throws `invalidInput` for another name.
            public init(checking name: String) throws {
                guard let level = IPv6Level(rawValue: name) else {
                    throw RouterError.invalidInput(
                        "The IPv6 firewall level must be “Off”, “Medium”, “High” or “Custom”, not “\(name)”.")
                }
                self = level
            }
        }

        /// What a port forwarding rule forwards. (firewall.py: _PROTOCOLS)
        public enum PortProtocol: String, Sendable, Hashable, Codable, CaseIterable {
            case tcp, udp, both

            /// As the router keeps it in a rule's `Protocol`: "6", "17", or "6,17" for both.
            public var routerValue: String {
                switch self {
                case .tcp: "6"
                case .udp: "17"
                case .both: "6,17"
                }
            }

            /// The protocol of Python's name, e.g. "tcp". Throws `invalidInput` for another name.
            /// (firewall.py: set_port_forwarding)
            public init(checking name: String) throws {
                guard let value = PortProtocol(rawValue: name) else {
                    throw RouterError.invalidInput("The protocol must be “tcp”, “udp” or “both”, not “\(name)”.")
                }
                self = value
            }
        }

        /// The firewall's state, with whether devices may open ports themselves with UPnP (`FirewallStatus`).
        /// (firewall.py: status)
        public func status() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:get"))
        }

        /// Turns UPnP port forwarding on or off, like the UPnP switch in the web UI's port forwarding settings.
        ///
        /// With UPnP on, devices such as game consoles open ports to the internet themselves.
        ///
        /// - Parameter enable: true to turn UPnP on, false to turn it off.
        ///
        /// (firewall.py: set_upnp_enabled)
        @discardableResult
        public func setUPnPEnabled(_ enable: Bool) async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:set", ["UpnpPortForwardingEnable": .bool(enable)]))
        }

        /// The DMZ host, by its ID (`DMZHost`): "webui" for the one set in the web UI or with
        /// `setDMZ(destinationIP:)`. Empty without one. (firewall.py: dmz)
        public func dmz() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:getDMZ"))
        }

        /// Exposes a device to the internet (DMZ host).
        ///
        /// Incoming connections that no port forwarding rule matches go to this device instead of being blocked. Only
        /// use it for a device that is safe to expose directly to the internet.
        ///
        /// - Parameter destinationIP: the device's address on the home network, e.g. "192.168.1.20".
        /// - Returns: the router's answer, with the DMZ host's ID, "webui".
        ///
        /// (firewall.py: set_dmz)
        @discardableResult
        public func setDMZ(destinationIP: String) async throws -> RouterAnswer {
            try await connection.call(
                .sysbus(
                    "Firewall:setDMZ",
                    [
                        "id": "webui", "sourceInterface": "data", "destinationIPAddress": .string(destinationIP),
                        "enable": true,
                    ]))
        }

        /// Removes the DMZ host set in the web UI or with `setDMZ(destinationIP:)`. (firewall.py: delete_dmz)
        @discardableResult
        public func deleteDMZ() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:deleteDMZ", ["id": "webui"]))
        }

        /// The IPv4 firewall level, e.g. "High" (`Level`). (firewall.py: level)
        public func level() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:getFirewallLevel"))
        }

        /// Sets the IPv4 firewall level.
        ///
        /// The router's web page sets the IPv4 and the IPv6 level together, as one mode: `FirewallMode` has the levels
        /// of each (03).
        ///
        /// - Parameter level: "Low" (Off in the web UI), "Medium" (Balanced), "High" (Strict) or "Custom" (custom
        ///   rules).
        ///
        /// (firewall.py: set_level)
        @discardableResult
        public func setLevel(_ level: Level) async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:setFirewallLevel", ["level": .string(level.rawValue)]))
        }

        /// The IPv6 firewall level, e.g. "High" (`IPv6Level`): the router's web page shows its mode by this level.
        /// (firewall.py: ipv6_level)
        public func ipv6Level() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:getFirewallIPv6Level"))
        }

        /// Sets the IPv6 firewall level (`setLevel(_:)`).
        ///
        /// - Parameter level: "Off", "Medium" (Balanced in the web UI), "High" (Strict) or "Custom" (custom rules).
        ///
        /// (firewall.py: set_ipv6_level)
        @discardableResult
        public func setIPv6Level(_ level: IPv6Level) async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:setFirewallIPv6Level", ["level": .string(level.rawValue)]))
        }

        /// The port forwarding rules by ID, e.g. "webui_minecraft" (`PortForwardingRule`): those made in the web UI
        /// ("Origin" "webui"), those devices opened themselves with UPnP ("upnp"), and the router's own ("internal"),
        /// which the web UI doesn't show. (firewall.py: port_forwarding)
        public func portForwarding() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:getPortForwarding"))
        }

        /// Adds a port forwarding rule, or updates the rule with this name.
        ///
        /// The rule shows up in the web UI like rules created there, with the ID `webui_<name>`.
        ///
        /// - Parameters:
        ///   - name: the rule's name, e.g. "minecraft".
        ///   - destinationIP: the address of the device to forward to on the home network, e.g. "192.168.1.20".
        ///   - externalPort: the port on the internet side, e.g. "25565", or a range such as "8000-8010".
        ///   - internalPort: the port on the device; nil or "" for the same as `externalPort`. For a range of
        ///     external ports, the same range, or a single port to send the whole range to it.
        ///   - protocol: TCP, UDP or both.
        ///   - enabled: whether the rule is on.
        /// - Returns: the router's answer, whose `status` is the rule's ID, e.g. "webui_minecraft". `portForwarding()`
        ///   has the stored rule.
        ///
        /// Throws `invalidInput` if `internalPort` is a range other than `externalPort`, or if the rule would send the
        /// UDP port of the router's VPN server to a device while the server is on. The router doesn't reliably refuse
        /// that, and the server or the rule may stop working. (firewall.py: set_port_forwarding)
        @discardableResult
        public func setPortForwarding(
            name: String, destinationIP: String, externalPort: String, internalPort: String? = nil,
            protocol portProtocol: PortProtocol = .both, enabled: Bool = true
        ) async throws -> RouterAnswer {
            let internalPort = internalPort.flatMap { $0.isEmpty ? nil : $0 } ?? externalPort
            if internalPort.contains("-"), internalPort != externalPort {
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "Forward a range of ports to one port on the device, or to the same range, not to “\(internalPort)”.",
                        bundle: .module)
                )
            }
            if enabled, portProtocol != .tcp {
                try await checkWireGuardPort(.string(externalPort))
            }
            let result = try await connection.call(
                .sysbus(
                    "Firewall:setPortForwarding",
                    [
                        "id": .string(name), "description": .string(name), "persistent": true, "origin": "webui",
                        "sourceInterface": "data", "sourcePrefix": "", "enable": .bool(enabled),
                        "protocol": .string(portProtocol.routerValue), "destinationIPAddress": .string(destinationIP),
                        "externalPort": .string(externalPort), "internalPort": .string(internalPort),
                    ]))
            try await commit()
            return result
        }

        /// Turns a port forwarding rule on or off, like its switch in the web UI.
        ///
        /// The rule keeps its other settings. As in the web UI, this also works for ports that devices opened
        /// themselves with UPnP. Rules the web UI doesn't show, e.g. the router's own, are refused.
        ///
        /// - Parameters:
        ///   - name: the rule's name, or its ID as in `portForwarding()`, e.g. "webui_minecraft".
        ///   - enable: true to turn the rule on, false to turn it off.
        /// - Returns: the router's answer, with the stored rule.
        ///
        /// Throws `invalidInput` if there's no such rule, the web UI doesn't show it, or turning it on would send the
        /// UDP port of the router's VPN server to a device while the server is on. (firewall.py:
        /// enable_port_forwarding)
        @discardableResult
        public func enablePortForwarding(name: String, enable: Bool = true) async throws -> RouterAnswer {
            let (id, rule) = try await portForwardingRule(named: name)
            if enable, Self.protocols(of: rule).contains("17") {
                try await checkWireGuardPort(rule["ExternalPort"])
            }
            var parameters: [String: JSONValue] = [
                "id": .string(id),
                "description": Self.truthy(rule["Description"]) ?? "",
                "persistent": true,
                "origin": rule["Origin"] ?? .null,
                "sourceInterface": Self.truthy(rule["SourceInterface"]) ?? "data",
                "sourcePrefix": Self.truthy(rule["SourcePrefix"]) ?? "",
                "enable": .bool(enable),
                "protocol": rule["Protocol"] ?? .null,
                "destinationIPAddress": rule["DestinationIPAddress"] ?? .null,
                "internalPort": rule["InternalPort"] ?? .null,
                "externalPort": rule["ExternalPort"] ?? .null,
            ]
            if rule["Origin"] == "upnp" {
                // Like the web UI.
                parameters["sourcePrefix"] = ""
                parameters["UPnPV1Compat"] = true
            }
            let result = try await connection.call(.sysbus("Firewall:setPortForwarding", parameters))
            try await commit()
            return result
        }

        /// Deletes a port forwarding rule made in the web UI or with `setPortForwarding`.
        ///
        /// - Parameter name: the rule's name, or its ID as in `portForwarding()`, e.g. "webui_minecraft".
        ///
        /// (firewall.py: delete_port_forwarding)
        @discardableResult
        public func deletePortForwarding(name: String) async throws -> RouterAnswer {
            let result = try await connection.call(
                .sysbus("Firewall:deletePortForwarding", ["id": .string(name), "origin": "webui"]))
            try await commit()
            return result
        }

        /// Applies saved rule changes, as the web UI does after changing a rule. (firewall.py: _commit)
        func commit() async throws {
            _ = try await connection.call(.sysbus("Firewall:commit"))
        }

        /// The rule the web UI shows with this name or ID, as (ID, rule): the ID, then "webui_" and the name, then the
        /// name. (firewall.py: _port_forwarding_named)
        func portForwardingRule(named name: String) async throws -> (id: String, rule: JSONValue) {
            let found = try await portForwarding().status.flatMap { $0.isTruthy ? $0.objectValue : nil } ?? [:]
            let shown = found.keys.sorted().filter { ["webui", "upnp"].contains(found[$0]?["Origin"]?.stringValue) }
            for id in [name, "webui_\(name)"] where shown.contains(id) {
                return (id, found[id] ?? .null)
            }
            let named = shown.filter { found[$0]?["Description"] == .string(name) }
            if named.count > 1 {
                let ids = named.map { "“\($0)”" }.joined(separator: ", ")
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "Several port forwarding rules are called “\(name)”. Give the ID of one of them: \(ids).",
                        bundle: .module))
            }
            guard let id = named.first else {
                if let rule = found[name] {
                    let origin = rule["Origin"]?.stringValue ?? "none"
                    throw RouterError.invalidInput(
                        String(
                            localized:
                                "The router's web page doesn't show the port forwarding rule “\(name)”: it wasn't made there or by a device itself (its origin is “\(origin)”).",
                            bundle: .module)
                    )
                }
                let names = shown.map { "“\(Self.name(of: found[$0] ?? .null, id: $0))”" }.joined(separator: ", ")
                throw RouterError.invalidInput(
                    names.isEmpty
                        ? String(
                            localized: "There's no port forwarding rule called “\(name)”. There are no rules.",
                            bundle: .module)
                        : String(
                            localized: "There's no port forwarding rule called “\(name)”. The rules are: \(names).",
                            bundle: .module))
            }
            return (id, found[id] ?? .null)
        }

        /// Throws `invalidInput` if the router's VPN server is on and uses a UDP port in `externalPort`, a port or a
        /// range such as "8000-8010".
        ///
        /// The router doesn't reliably refuse a port forwarding rule for that port. With one, turning the server on
        /// sometimes works without an error, and the server only takes the port once the device's connections end.
        /// The web UI sometimes says "Unknown Error" then. (firewall.py: _check_wireguard_port)
        func checkWireGuardPort(_ externalPort: JSONValue?) async throws {
            // The router refuses a port that isn't one.
            guard let ports = Self.ports(externalPort) else { return }
            let servers: [String: JSONValue]
            do {
                let wireguard = WireGuard(connection: connection)
                let apps = try await wireguard.appStatus().status.flatMap { $0.isTruthy ? $0.objectValue : nil } ?? [:]
                guard apps.values.contains(where: { $0["Enable"]?.isTruthy == true }) else { return }
                servers =
                    try await wireguard.serverStatus().status.flatMap { $0.isTruthy ? $0.objectValue : nil } ?? [:]
            } catch RouterError.notAvailable(_) {
                // A router without WireGuard.
                return
            }
            for key in servers.keys.sorted() {
                guard let server = servers[key], server["Enable"]?.isTruthy == true,
                    case .int(let port)? = server["ListenPort"], ports.contains(Int(clamping: port))
                else { continue }
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "The VPN is on and needs UDP port \(String(port)), so port forwarding can't send it to a device. Forward only TCP, or another port, or turn off the VPN first.",
                        bundle: .module)
                )
            }
        }

        /// Why a port or a range isn't one, e.g. "80-" (`ports(in:)`).
        public enum PortProblem: Error, Sendable, Hashable {
            /// Not a number such as 443, or a range such as 8000-8010.
            case notAPort
            /// Outside 1 to 65535.
            case outOfRange
            /// A range that doesn't go from a lower to a higher port.
            case backwards
        }

        /// A port, e.g. "443", or a range, e.g. "8000-8010", as its first and last port; or why it isn't one.
        /// (firewall.py: _port_range)
        public static func ports(in port: String) -> Result<ClosedRange<Int>, PortProblem> {
            let text = port.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let match = text.wholeMatch(of: /(\d{1,5})(?:\s*-\s*(\d{1,5}))?/.asciiOnlyDigits()),
                let first = Int(match.1), let last = Int(match.2 ?? match.1)
            else { return .failure(.notAPort) }
            guard (1...65535).contains(first), (1...65535).contains(last) else { return .failure(.outOfRange) }
            guard match.2 == nil || last > first else { return .failure(.backwards) }
            return .success(first...last)
        }

        /// A port, e.g. "443", or a range, e.g. "8000-8010", as its first and last port. Throws `invalidInput` for
        /// anything else, and for ports outside 1 to 65535. (firewall.py: _port_range)
        public static func portRange(_ port: String) throws -> ClosedRange<Int> {
            switch ports(in: port) {
            case .success(let range):
                return range
            case .failure(.notAPort):
                throw RouterError.invalidInput(
                    String(
                        localized: "A port must be a number such as 443, or a range such as 8000-8010, not “\(port)”.",
                        bundle: .module))
            case .failure(.outOfRange):
                throw RouterError.invalidInput(
                    String(localized: "Ports must be between 1 and 65535, not “\(port)”.", bundle: .module))
            case .failure(.backwards):
                throw RouterError.invalidInput(
                    String(
                        localized: "A range of ports must go from a lower to a higher port, not “\(port)”.",
                        bundle: .module))
            }
        }

        /// A rule's port or range, e.g. "ExternalPort", or nil if it isn't one. (firewall.py: _ports)
        static func ports(_ port: JSONValue?) -> ClosedRange<Int>? {
            let text: String
            switch port {
            case .string(let value)?: text = value
            case .int(let value)?: text = String(value)
            default: return nil
            }
            return try? portRange(text)
        }

        /// Whether a port forwarding rule is on and sends this UDP port from the internet to a device. (firewall.py:
        /// _forwards_udp)
        static func forwardsUDP(_ rule: JSONValue, port: Int) -> Bool {
            guard rule["Enable"]?.isTruthy == true, protocols(of: rule).contains("17"),
                let ports = ports(rule["ExternalPort"])
            else { return false }
            return ports.contains(port)
        }

        /// Why the router's VPN server can't have UDP `port`: the port forwarding `rules` that send it to a device.
        /// (firewall.py: _wireguard_port_taken)
        static func wireGuardPortTaken(_ rules: [JSONValue], port: Int) -> String {
            let found = rules.map { rule in
                let ruleName = name(of: rule, id: rule["Id"]?.stringValue ?? "?")
                let destination = rule["DestinationIPAddress"]?.stringValue ?? "?"
                return rule["Origin"] == "upnp"
                    ? String(
                        localized: "“\(ruleName)” to \(destination), which the device opened itself with UPnP",
                        bundle: .module)
                    : String(localized: "“\(ruleName)” to \(destination)", bundle: .module)
            }.joined(separator: "; ")
            var message =
                rules.count > 1
                ? String(
                    localized:
                        "The VPN needs UDP port \(String(port)), but port forwarding sends it to a device: \(found). The router doesn't reliably refuse this: the VPN or the rules may stop working without an error. Turn the rules off first.",
                    bundle: .module)
                : String(
                    localized:
                        "The VPN needs UDP port \(String(port)), but port forwarding sends it to a device: \(found). The router doesn't reliably refuse this: the VPN or the rule may stop working without an error. Turn the rule off first.",
                    bundle: .module)
            if rules.contains(where: { $0["Origin"] == "upnp" }) {
                message +=
                    " "
                    + String(
                        localized: "A device that opened the port itself may open it again while UPnP is on.",
                        bundle: .module)
            }
            return message
        }

        /// A rule's protocols, e.g. ["6", "17"] for TCP and UDP: as Python's `str(Protocol).split(",")`.
        static func protocols(of rule: JSONValue) -> [String] {
            switch rule["Protocol"] {
            case .string(let text)?: text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            case .int(let number)?: [String(number)]
            default: []
            }
        }

        /// A rule's name in messages: its description, or its ID.
        static func name(of rule: JSONValue, id: String) -> String {
            truthy(rule["Description"])?.stringValue ?? id
        }

        /// The value, unless Python would take it as false, e.g. "" or null: as Python's `value or default`.
        private static func truthy(_ value: JSONValue?) -> JSONValue? {
            value.flatMap { $0.isTruthy ? $0 : nil }
        }
    }
}
