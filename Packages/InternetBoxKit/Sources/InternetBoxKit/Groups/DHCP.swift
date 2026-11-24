import Foundation

extension InternetBox {
    /// The router's DHCP server: the fixed IP addresses it reserves for devices (dhcp.py).
    public struct DHCP: Sendable {
        let connection: any RouterConnection

        /// A network the router gives addresses to.
        public enum Pool: String, Sendable, Hashable, Codable, CaseIterable {
            /// The home network.
            case `default`
            /// The guest Wi-Fi, 10.128.0.0/16.
            case guest

            /// The pool of Python's name, e.g. "guest". Throws `invalidInput` for another name. (dhcp.py: _pool)
            public init(checking name: String) throws {
                guard let pool = Pool(rawValue: name) else {
                    throw RouterError.invalidInput(
                        "The network must be “default” (the home network) or “guest” (the guest Wi-Fi), not “\(name)”.")
                }
                self = pool
            }
        }

        /// The fixed IP addresses reserved for devices (static DHCP leases), as `StaticLease`s.
        ///
        /// - Parameter pool: the home network (`default`) or the guest Wi-Fi.
        ///
        /// (dhcp.py: static_leases)
        public func staticLeases(pool: Pool = .default) async throws -> RouterAnswer {
            try await connection.call(.sysbus("DHCPv4/Server/Pool/\(pool.rawValue):getStaticLeases"))
        }
    }
}
