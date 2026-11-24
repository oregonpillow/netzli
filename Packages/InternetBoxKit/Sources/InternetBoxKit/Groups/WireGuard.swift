import Foundation

extension InternetBox {
    /// The WireGuard VPN server and its clients (wireguard.py).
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

        /// The VPN's clients: name (`Alias`), on or off, whether they may reach devices at home (`IntranetAccess`) and
        /// their address in the VPN (`WireGuardClient`). (wireguard.py: clients)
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
    }
}
