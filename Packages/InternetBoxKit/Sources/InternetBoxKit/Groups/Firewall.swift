import Foundation

extension InternetBox {
    /// The firewall and port forwarding (firewall.py). So far only what the VPN needs: the port forwarding rules, and
    /// turning one on or off.
    public struct Firewall: Sendable {
        let connection: any RouterConnection

        /// The port forwarding rules by ID, e.g. "webui_minecraft" (`PortForwardingRule`): those made in the web UI
        /// ("Origin" "webui"), those devices opened themselves with UPnP ("upnp"), and the router's own ("internal"),
        /// which the web UI doesn't show. (firewall.py: port_forwarding)
        public func portForwarding() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Firewall:getPortForwarding"))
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
                    "Several port forwarding rules are called “\(name)”. Give the ID of one of them: \(ids).")
            }
            guard let id = named.first else {
                if let rule = found[name] {
                    let origin = rule["Origin"]?.stringValue ?? "none"
                    throw RouterError.invalidInput(
                        "The router's web page doesn't show the port forwarding rule “\(name)”: it wasn't made there or by a device itself (its origin is “\(origin)”)."
                    )
                }
                let names = shown.map { "“\(Self.name(of: found[$0] ?? .null, id: $0))”" }.joined(separator: ", ")
                throw RouterError.invalidInput(
                    "There's no port forwarding rule called “\(name)”. The rules are: \(names.isEmpty ? "none" : names)."
                )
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
                    "The VPN is on and needs UDP port \(port), so port forwarding can't send it to a device. Forward only TCP, or another port, or turn off the VPN first."
                )
            }
        }

        /// A port, e.g. "443", or a range, e.g. "8000-8010", as its first and last port. Throws `invalidInput` for
        /// anything else, and for ports outside 1 to 65535. (firewall.py: _port_range)
        static func portRange(_ port: String) throws -> ClosedRange<Int> {
            let text = port.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let match = text.wholeMatch(of: /(\d{1,5})(?:\s*-\s*(\d{1,5}))?/.asciiOnlyDigits()),
                let first = Int(match.1), let last = Int(match.2 ?? match.1)
            else {
                throw RouterError.invalidInput(
                    "A port must be a number such as 443, or a range such as 8000-8010, not “\(port)”.")
            }
            guard (1...65535).contains(first), (1...65535).contains(last) else {
                throw RouterError.invalidInput("Ports must be between 1 and 65535, not “\(port)”.")
            }
            guard match.2 == nil || last > first else {
                throw RouterError.invalidInput("A range of ports must go from a lower to a higher port, not “\(port)”.")
            }
            return first...last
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
                let opened = rule["Origin"] == "upnp" ? ", which the device opened itself with UPnP" : ""
                let destination = rule["DestinationIPAddress"]?.stringValue ?? "?"
                return "“\(name(of: rule, id: rule["Id"]?.stringValue ?? "?"))” to \(destination)\(opened)"
            }
            let upnp =
                rules.contains { $0["Origin"] == "upnp" }
                ? " A device that opened the port itself may open it again while UPnP is on." : ""
            let turnOff = rules.count > 1 ? "Turn the rules off first." : "Turn the rule off first."
            return
                "The VPN needs UDP port \(port), but port forwarding sends it to a device: \(found.joined(separator: "; ")). The router doesn't reliably refuse this: the VPN or the rule may stop working without an error. \(turnOff)\(upnp)"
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
