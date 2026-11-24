import Foundation

extension InternetBox {
    /// Dynamic DNS: a host name that follows the router's public IP address (dyndns.py).
    public struct DynDNS: Sendable {
        let connection: any RouterConnection

        /// The DynDNS host names set up on the router, with their service and state (`DynDNSHost`). The answer
        /// includes the service's password. (dyndns.py: hosts)
        public func hosts() async throws -> RouterAnswer {
            try await connection.call(.sysbus("DynDNS:getHosts"))
        }
    }
}
