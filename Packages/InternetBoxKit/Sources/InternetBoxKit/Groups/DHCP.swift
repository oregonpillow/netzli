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

        /// Reserves an IP address for a device (a static DHCP lease).
        ///
        /// The device gets the address the next time it renews its lease, e.g. when it reconnects. In the guest pool,
        /// the router refuses an address outside its network (10.128.0.0/16) and the router's own. A reservation for a
        /// device the router doesn't know yet adds the device to the device list (`Devices.get`). The router refuses
        /// another address for a device that has a reservation ("Lease is already static") and keeps the one it has:
        /// `changeStaticLease(mac:ip:pool:)` changes it. It also refuses an address another device's lease holds ("IP
        /// address already reserved for other lease"), even one that neither `staticLeases(pool:)` nor `Devices.get`
        /// shows.
        ///
        /// - Parameters:
        ///   - mac: the device's MAC address, e.g. "AA:BB:CC:DD:EE:FF".
        ///   - ip: an IPv4 address in the pool's network, e.g. "192.168.1.20", or "10.128.0.20" for the guest Wi-Fi.
        ///   - pool: the home network (`default`) or the guest Wi-Fi.
        ///
        /// (dhcp.py: add_static_lease)
        @discardableResult
        public func addStaticLease(mac: String, ip: String, pool: Pool = .default) async throws -> RouterAnswer {
            let mac = try MACAddress.normalized(mac)
            return try await connection.call(
                .sysbus(
                    "DHCPv4/Server/Pool/\(pool.rawValue):addStaticLease",
                    ["MACAddress": .string(mac), "IPAddress": .string(ip)]))
        }

        /// Changes the IP address reserved for a device (a static DHCP lease).
        ///
        /// The router changes the reservation in place; the web UI deletes it and adds a new one instead. The device
        /// gets the address the next time it renews its lease, e.g. when it reconnects. An address another device's
        /// lease holds may be refused, as with `addStaticLease(mac:ip:pool:)` (seen once, as "Invalid parameter value").
        ///
        /// - Parameters:
        ///   - mac: the device's MAC address, e.g. "AA:BB:CC:DD:EE:FF".
        ///   - ip: the new IPv4 address, in the pool's network (`addStaticLease(mac:ip:pool:)`).
        ///   - pool: the home network (`default`) or the guest Wi-Fi.
        ///
        /// Throws `invalidInput` if the device has no fixed IP address in the pool: `addStaticLease(mac:ip:pool:)`
        /// gives it one. (dhcp.py: change_static_lease)
        @discardableResult
        public func changeStaticLease(mac: String, ip: String, pool: Pool = .default) async throws -> RouterAnswer {
            let mac = try MACAddress.normalized(mac)
            guard try await Self.reserved(staticLeases(pool: pool)).contains(mac) else {
                throw RouterError.invalidInput(
                    pool == .guest
                        ? String(
                            localized: "\(mac) has no fixed IP address on the guest Wi-Fi. Set one first.",
                            bundle: .module)
                        : String(
                            localized: "\(mac) has no fixed IP address on the home network. Set one first.",
                            bundle: .module))
            }
            return try await connection.call(
                .sysbus(
                    "DHCPv4/Server/Pool/\(pool.rawValue):setStaticLease",
                    ["MACAddress": .string(mac), "IPAddress": .string(ip)]))
        }

        /// Removes a device's fixed IP address (a static DHCP lease).
        ///
        /// The device's lease can stay on the address. Until it runs out or the router restarts, the router refuses the
        /// address to other devices: the leases don't outlast a restart (`PersistentLeases` is false on an Internet Box
        /// 4).
        ///
        /// - Parameters:
        ///   - mac: the device's MAC address.
        ///   - pool: the home network (`default`) or the guest Wi-Fi.
        ///
        /// (dhcp.py: delete_static_lease)
        @discardableResult
        public func deleteStaticLease(mac: String, pool: Pool = .default) async throws -> RouterAnswer {
            let mac = try MACAddress.normalized(mac)
            return try await connection.call(
                .sysbus("DHCPv4/Server/Pool/\(pool.rawValue):deleteStaticLease", ["MACAddress": .string(mac)]))
        }

        /// The MAC addresses, in upper case, with a fixed IP address in `staticLeases(pool:)`'s answer. The router
        /// writes them in lower case. (dhcp.py: _reserved)
        static func reserved(_ leases: RouterAnswer) -> Set<String> {
            let list = leases.status.flatMap { $0.isTruthy ? $0.arrayValue : nil } ?? []
            return Set(
                list.compactMap { lease in
                    guard let mac = lease["MACAddress"], mac.isTruthy else { return nil }
                    return mac.stringValue?.uppercased()
                })
        }
    }
}
