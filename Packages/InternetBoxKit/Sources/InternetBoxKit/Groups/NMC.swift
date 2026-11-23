import Foundation

extension InternetBox {
    /// The router's network configuration: internet connection, restarts, backups (nmc.py).
    public struct NMC: Sendable {
        let connection: any RouterConnection

        /// The router's network status, e.g. `ActiveWANInterface`. Works without the password. (nmc.py: status)
        public func status() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC:get").withoutLogin())
        }

        /// The internet connection's status: link type and state, protocol and connection state.
        ///
        /// - Parameter details: also get the public IPv4 and IPv6 addresses, the delegated IPv6 prefix, the gateway
        ///   and the provider's DNS servers. Needs the password; without it, the router answers with the basics only.
        ///
        /// (nmc.py: wan_status)
        public func wanStatus(details: Bool = false) async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC:getWANStatus").withoutLogin(!details))
        }
    }
}
