import Foundation

extension InternetBox {
    /// The WireGuard VPN server and its clients (wireguard.py).
    public struct WireGuard: Sendable {
        let connection: any RouterConnection

        /// Whether WireGuard is available, and its state. (wireguard.py: app_status)
        public func appStatus() async throws -> RouterAnswer {
            try await connection.call(.sysbus("WireGuard:_get"))
        }
    }
}
