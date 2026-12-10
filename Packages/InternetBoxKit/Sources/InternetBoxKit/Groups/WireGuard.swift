import CryptoKit
import Foundation

extension InternetBox {
    /// The WireGuard VPN server and its clients (wireguard.py). The app calls the clients "VPN devices".
    public struct WireGuard: Sendable {
        let connection: any RouterConnection

        /// Whether WireGuard is available, and its state. (wireguard.py: app_status)
        public func appStatus() async throws -> RouterAnswer {
            try await connection.call(.sysbus("WireGuard:_get"))
        }

        /// The VPN server: on or off, its port and its addresses (`WireGuardServer`). (wireguard.py: server_status)
        public func serverStatus() async throws -> RouterAnswer {
            try await connection.call(.sysbus("WireGuard/Server:_get"))
        }

        /// The VPN's clients: name (`Alias`), on or off, whether they may reach devices at home (`IntranetAccess`), their
        /// address in the VPN and the public key of their configuration (`WireGuardClient`).
        ///
        /// The router keeps only the public key of the private key in a client's configuration, not the private key. So
        /// a configuration kept elsewhere belongs to the client of that name only while the two keys match: a client
        /// deleted and added again, e.g. in the web UI, has another key. Its `PreSharedKey` is a secret.
        /// (wireguard.py: clients)
        public func clients() async throws -> RouterAnswer {
            try await connection.call(.sysbus("WireGuard/Server/default/Client:_get"))
        }

        /// A client's connection: whether it's connected, since when, and the data sent and received
        /// (`WireGuardClientStatus`). "Not found" means there's no client of that name.
        ///
        /// - Parameter alias: the client's name.
        ///
        /// (wireguard.py: client_status)
        public func clientStatus(alias: String) async throws -> RouterAnswer {
            try await connection.call(.sysbus("WireGuard/Server/default/Client/\(alias)/InfoStats:_get"))
        }

        /// Turns the VPN server on or off, like the WireGuard switch in the web UI's VPN settings.
        ///
        /// While it's on, the router accepts WireGuard connections from the internet on its UDP port, `ListenPort` in
        /// `serverStatus()` (51820 on an Internet Box 4). Turning it off disconnects the VPN devices. Like the web UI,
        /// turning it on creates the server first if the router doesn't have one yet.
        ///
        /// A port forwarding rule for that port can't be on at the same time, and the router doesn't reliably refuse
        /// it. With such a rule, turning the server on has been seen to work without an error, the server taking the
        /// port only once the device's connections ended, and the web UI sometimes says "Unknown Error". So turning
        /// the server on is refused while such a rule is on: `Firewall.enablePortForwarding(name:enable:)` turns the
        /// rule off first.
        ///
        /// Throws `invalidInput` if WireGuard is turned off on the router as a whole, or a port forwarding rule that's
        /// on sends the server's UDP port to a device. Nothing is changed then. (wireguard.py: set_server_enabled)
        @discardableResult
        public func setServerEnabled(_ enable: Bool) async throws -> RouterAnswer {
            try await checkAvailable()
            if enable {
                try await checkPort()
                try await ensureServer()
            }
            return try await connection.call(
                .sysbus("WireGuard/Server/default:_set", ["parameters": ["Enable": .bool(enable)]]))
        }

        /// Adds a VPN device and gets its configuration, like adding a WireGuard account in the web UI.
        ///
        /// The configuration goes into the WireGuard app on the phone or computer, as a file or a QR code. **It's a
        /// secret** (`secretResult` in the catalog): it holds the device's private key, which the router doesn't keep.
        /// Never log it, or store it anywhere but the Keychain. Its public key is then the device's `PublicKey` in
        /// `clients()` (`publicKey(ofConfiguration:)`). The device can only connect while the server is on
        /// (`setServerEnabled(_:)`): unlike the web UI, this doesn't turn the server on, but like the web UI it creates
        /// the server if the router has none yet.
        ///
        /// - Parameters:
        ///   - name: 3 to 16 letters, digits, - or _, starting with a letter, e.g. "phone".
        ///   - endpoint: where the device finds the router: its public IP address, or a DynDNS host name pointing to
        ///     it (`DynDNS.hosts()`). nil: the current public IPv4 address, which may change.
        ///   - intranetAccess: whether the device may reach the devices at home, not only the internet.
        /// - Returns: the router's answer, with the configuration as "status", e.g. `{"status": "[Interface]\n…"}`.
        ///
        /// Throws `invalidInput` if the name is wrong or taken, there's no endpoint, or the router doesn't return the
        /// configuration. A VPN device added before the error is deleted again. (wireguard.py: add_client)
        public func addClient(
            name: String, endpoint: String? = nil, intranetAccess: Bool = true
        ) async throws
            -> RouterAnswer
        {
            guard Self.isClientName(name) else {
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "The VPN device's name must be 3 to 16 letters, digits, - or _, starting with a letter, not “\(name)”.",
                        bundle: .module)
                )
            }
            if let endpoint, !Self.isEndpoint(endpoint) {
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "Where the VPN device finds the router must be an IPv4 address or a host name such as “myhome.ddns.net”, not “\(endpoint)”.",
                        bundle: .module)
                )
            }
            try await checkAvailable()
            if try await clientsByName()[name] != nil {
                throw RouterError.invalidInput(
                    String(localized: "There's already a VPN device named “\(name)”.", bundle: .module))
            }
            let nmc = NMC(connection: connection)
            let lanIP = try await nmc.lanIP().data?["Address"]?.stringValue
            let chosen: String
            if let endpoint {
                chosen = endpoint
            } else {
                let address = try await nmc.wanStatus(details: true).data?["IPAddress"]?.stringValue
                guard let address, !address.isEmpty, address != "0.0.0.0" else {
                    throw RouterError.invalidInput(
                        String(
                            localized:
                                "The router has no public IPv4 address. Enter an address where the VPN device can reach it, e.g. a DynDNS host name.",
                            bundle: .module)
                    )
                }
                chosen = address
            }
            try await ensureServer()
            // The web UI keeps the endpoint and the router's LAN address in ExtraData, and warns when the endpoint
            // changes.
            _ = try await connection.call(
                .sysbus(
                    "WireGuard/Server/default/Client:_add",
                    ["parameters": ["Alias": .string(name), "ExtraData": .string("\(chosen);\(lanIP ?? "")")]]))
            let answer: RouterAnswer
            let configuration: String
            do {
                _ = try await connection.call(
                    .sysbus(
                        "WireGuard/Server/default/Client/\(name):_set",
                        ["parameters": ["Enable": true, "IntranetAccess": .bool(intranetAccess)]]))
                answer = try await connection.call(
                    .sysbus("WireGuard/Server/default/Client/\(name):GeneratePrivateKeyAndGetQRConfig"))
                guard let text = answer.status?.stringValue, text.contains("[Interface]") else {
                    throw RouterError.invalidInput(
                        String(localized: "The router didn't return the VPN device's configuration.", bundle: .module))
                }
                configuration = text
            } catch {
                _ = try? await connection.call(.sysbus("WireGuard/Server/default/Client/\(name):_del"))
                throw error
            }
            // The router writes its public IPv4 address as the endpoint; the web UI puts the chosen one in its place.
            var replaced = configuration
            if let match = configuration.firstMatch(of: /Endpoint = \d+\.\d+\.\d+\.\d+/.asciiOnlyDigits()) {
                replaced.replaceSubrange(match.range, with: "Endpoint = \(chosen)")
            }
            var json = answer.json.objectValue ?? [:]
            json["status"] = .string(replaced)
            return RouterAnswer(json: .object(json))
        }

        /// Turns a VPN device on or off, or changes whether it may reach the devices at home.
        ///
        /// - Parameters:
        ///   - name: the VPN device's name (`Alias` in `clients()`).
        ///   - enabled: false stops the device from connecting. nil: unchanged.
        ///   - intranetAccess: whether the device may reach the devices at home, not only the internet. nil: unchanged.
        ///
        /// Throws `invalidInput` if there's nothing to change, or no VPN device of that name.
        /// (wireguard.py: set_client)
        @discardableResult
        public func setClient(
            name: String, enabled: Bool? = nil, intranetAccess: Bool? = nil
        ) async throws
            -> RouterAnswer
        {
            var changes: [String: JSONValue] = [:]
            if let enabled { changes["Enable"] = .bool(enabled) }
            if let intranetAccess { changes["IntranetAccess"] = .bool(intranetAccess) }
            if changes.isEmpty {
                throw RouterError.invalidInput(
                    "Nothing to change: give whether it's on or whether it may reach devices at home.")
            }
            _ = try await client(named: name)
            return try await connection.call(
                .sysbus("WireGuard/Server/default/Client/\(name):_set", ["parameters": .object(changes)]))
        }

        /// Deletes a VPN device. Its configuration stops working.
        ///
        /// - Parameter name: the VPN device's name (`Alias` in `clients()`).
        ///
        /// Throws `invalidInput` if there's no VPN device of that name. (wireguard.py: delete_client)
        @discardableResult
        public func deleteClient(name: String) async throws -> RouterAnswer {
            _ = try await client(named: name)
            return try await connection.call(.sysbus("WireGuard/Server/default/Client/\(name):_del"))
        }

        /// The clients by name. (wireguard.py: _clients)
        func clientsByName() async throws -> [String: JSONValue] {
            let found = try await clients().status.flatMap { $0.isTruthy ? $0.objectValue : nil } ?? [:]
            var clients: [String: JSONValue] = [:]
            for key in found.keys.sorted() {
                guard let client = found[key], let alias = client["Alias"], alias.isTruthy, let name = alias.stringValue
                else { continue }
                clients[name] = client
            }
            return clients
        }

        /// (wireguard.py: _client)
        func client(named name: String) async throws -> JSONValue {
            let clients = try await clientsByName()
            guard let client = clients[name] else {
                let names = clients.keys.sorted().map { "“\($0)”" }.joined(separator: ", ")
                throw RouterError.invalidInput(
                    names.isEmpty
                        ? String(
                            localized: "There's no VPN device named “\(name)”. There are no VPN devices.",
                            bundle: .module)
                        : String(
                            localized: "There's no VPN device named “\(name)”. The VPN devices are: \(names).",
                            bundle: .module))
            }
            return client
        }

        /// (wireguard.py: _server_names)
        func serverNames() async throws -> [String] {
            let servers = try await serverStatus().status.flatMap { $0.isTruthy ? $0.objectValue : nil } ?? [:]
            return servers.keys.sorted().compactMap { key in
                guard let alias = servers[key]?["Alias"], alias.isTruthy else { return nil }
                return alias.stringValue
            }
        }

        /// The server named "default", which the other functions use, or nil if the router has none yet.
        /// (wireguard.py: _server)
        func server() async throws -> JSONValue? {
            let servers = try await serverStatus().status.flatMap { $0.isTruthy ? $0.objectValue : nil } ?? [:]
            return servers.keys.sorted().lazy.compactMap { servers[$0] }.first { $0["Alias"] == "default" }
        }

        /// Throws `invalidInput` if a port forwarding rule that's on sends the server's UDP port to a device. The port
        /// is the server's `ListenPort`, or the Internet Box 4's, 51820, for a server the router hasn't made yet.
        /// (wireguard.py: _check_port)
        func checkPort() async throws {
            let listenPort = try await server()?["ListenPort"]
            let port = listenPort.flatMap { $0.isTruthy ? $0.intValue : nil }.map { Int(clamping: $0) } ?? 51820
            let firewall = Firewall(connection: connection)
            let rules = try await firewall.portForwarding().status.flatMap { $0.isTruthy ? $0.objectValue : nil } ?? [:]
            let taken = rules.keys.sorted().compactMap { rules[$0] }.filter { Firewall.forwardsUDP($0, port: port) }
            if !taken.isEmpty {
                throw RouterError.invalidInput(Firewall.wireGuardPortTaken(taken, port: port))
            }
        }

        /// Creates the VPN server if the router has none yet, like the web UI the first time the VPN is used.
        ///
        /// The router allows only one server and names it itself: it refuses a second one ("duplicate keys"), with or
        /// without a name, port or subnet. The other functions use the server named "default", the name the Internet
        /// Box 4 gives it. (wireguard.py: _ensure_server)
        func ensureServer() async throws {
            var names = try await serverNames()
            if names.isEmpty {
                _ = try await connection.call(.sysbus("WireGuard/Server:_add"))
                names = try await serverNames()
            }
            if !names.contains("default") {
                let found = names.map { "“\($0)”" }.joined(separator: ", ")
                throw RouterError.invalidInput(
                    found.isEmpty
                        ? String(
                            localized: "Netzli uses the VPN server named “default”, but the router has no VPN servers.",
                            bundle: .module)
                        : String(
                            localized:
                                "Netzli uses the VPN server named “default”, but the router's servers are: \(found).",
                            bundle: .module))
            }
        }

        /// Throws `invalidInput` if WireGuard is turned off on this router: the web UI then doesn't offer it.
        /// (wireguard.py: _check_available)
        func checkAvailable() async throws {
            let status = try await appStatus().status.flatMap { $0.isTruthy ? $0.objectValue : nil } ?? [:]
            if !status.values.contains(where: { $0["Enable"]?.isTruthy == true }) {
                throw RouterError.invalidInput(
                    String(localized: "WireGuard is turned off on this router, so it has no VPN.", bundle: .module))
            }
        }

        /// Whether `name` can name a VPN device: 3 to 16 letters, digits, - or _, starting with a letter.
        public static func isClientName(_ name: String) -> Bool {
            name.wholeMatch(of: /[a-zA-Z][a-zA-Z0-9_-]{2,15}/) != nil
        }

        /// Whether `endpoint` can be where a VPN device finds the router: an IPv4 address or a host name.
        public static func isEndpoint(_ endpoint: String) -> Bool {
            endpoint.wholeMatch(of: /[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?/) != nil
        }

        /// The public key that goes with a VPN device's configuration (`addClient(name:endpoint:intranetAccess:)`):
        /// the key of its `PrivateKey`, in base 64, as the router keeps it for the device (`PublicKey` in `clients()`).
        /// A configuration kept since then belongs to the router's VPN device of that name only while the two are the
        /// same: after the web UI deleted the device and added it again, the router has another key. nil without a
        /// private key of 32 bytes. Never log the configuration: it's a secret.
        public static func publicKey(ofConfiguration configuration: String) -> String? {
            for line in configuration.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "=", maxSplits: 1)
                guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "privatekey"
                else { continue }
                return publicKey(ofPrivateKey: parts[1].trimmingCharacters(in: .whitespaces))
            }
            return nil
        }

        /// The public key of a WireGuard private key (X25519), both in base 64. nil if it isn't 32 bytes.
        public static func publicKey(ofPrivateKey privateKey: String) -> String? {
            guard let data = Data(base64Encoded: privateKey), data.count == 32,
                let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
            else { return nil }
            return key.publicKey.rawRepresentation.base64EncodedString()
        }
    }
}
