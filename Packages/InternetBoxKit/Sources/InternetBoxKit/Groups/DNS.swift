import Foundation

extension InternetBox {
    /// The DNS servers the router gives devices on the home network, for IPv4 and IPv6 (dns.py). The servers the
    /// router itself asks, its cache and its counters are left out (05).
    public struct DNS: Sendable {
        let connection: any RouterConnection

        /// An IP version, whose addresses the servers must have.
        public enum Version: Int, Sendable, Hashable, CaseIterable {
            case ipv4 = 4
            case ipv6 = 6
        }

        /// The DNS servers the router gives devices (IPv4), as one text, e.g. "1.1.1.1,9.9.9.9" (`DeviceDNSServers`).
        /// Empty: the router itself. (dns.py: user)
        public func user() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/DHCPv4/DNSServers/User:get"))
        }

        /// Sets the DNS servers the router gives devices on the home network, like the DNS fields in the web UI's DHCP
        /// settings, e.g. a Pi-hole.
        ///
        /// Devices ask these servers instead of the router once they renew their address, e.g. when they reconnect.
        ///
        /// - Parameter servers: up to 2 IPv4 addresses, e.g. ["1.1.1.1", "9.9.9.9"]. An empty list gives devices the
        ///   router again (the default).
        /// - Throws: `invalidInput` for more than 2 servers, or one that isn't an IPv4 address (`checkedServers`).
        ///
        /// (dns.py: set_device_servers)
        @discardableResult
        public func setDeviceServers(_ servers: [String]) async throws -> RouterAnswer {
            let joined = try Self.checkedServers(servers, version: .ipv4)
            return try await connection.call(
                .sysbus("NMC/DHCPv4/DNSServers/User:set", ["DNSServers": .string(joined)]))
        }

        /// The IPv6 DNS servers the router gives devices (`DeviceDNSServers`). Empty: the router itself.
        /// (dns.py: user_ipv6)
        public func userIPv6() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/DHCPv6/DNSServers/User:get"))
        }

        /// Sets the IPv6 DNS servers the router gives devices on the home network, like the DNS fields in the web UI's
        /// IPv6 settings.
        ///
        /// - Parameter servers: up to 2 IPv6 addresses, e.g. ["2606:4700:4700::1111"]. An empty list gives devices the
        ///   router again (the default).
        /// - Throws: `invalidInput` for more than 2 servers, or one that isn't an IPv6 address (`checkedServers`).
        ///
        /// (dns.py: set_device_servers_ipv6)
        @discardableResult
        public func setDeviceServersIPv6(_ servers: [String]) async throws -> RouterAnswer {
            let joined = try Self.checkedServers(servers, version: .ipv6)
            return try await connection.call(
                .sysbus("NMC/DHCPv6/DNSServers/User:set", ["DNSServers": .string(joined)]))
        }

        /// The servers as the router keeps them, e.g. "1.1.1.1,9.9.9.9", after checking them like the web UI's two
        /// fields: at most 2, each an address of the version, without spaces around it. IPv6 addresses are written in
        /// their short form, e.g. "2620:fe::fe". (dns.py: _join_servers)
        public static func checkedServers(_ servers: [String], version: Version) throws -> String {
            guard servers.count <= 2 else {
                throw RouterError.invalidInput(
                    String(localized: "Give at most 2 DNS servers, not \(servers.count).", bundle: .module))
            }
            return try servers.map { try checkedServer($0, version: version) }.joined(separator: ",")
        }

        /// One server, as the router keeps it (`checkedServers`).
        public static func checkedServer(_ server: String, version: Version) throws -> String {
            let text = server.trimmingCharacters(in: .whitespacesAndNewlines)
            let address: String? =
                switch version {
                case .ipv4: IPv4Address(text)?.description
                case .ipv6: IPv6Address.compressed(text)
                }
            guard let address else {
                throw RouterError.invalidInput(
                    String(localized: "“\(server)” isn't an IPv\(version.rawValue) address.", bundle: .module))
            }
            return address
        }
    }
}

/// IPv6 addresses in their short form, as Python's `ipaddress` writes them.
enum IPv6Address {
    /// e.g. "2606:4700:4700::1111" for "2606:4700:4700:0:0:0:0:1111": lower case, without leading zeros, and the
    /// longest run of two or more zero groups, the first of equal ones, as "::". nil if it isn't an IPv6 address, or
    /// has a zone, e.g. "fe80::1%en0", which Python accepts but devices elsewhere can't use.
    static func compressed(_ text: String) -> String? {
        var bytes = in6_addr()
        guard !text.contains("%"), inet_pton(AF_INET6, text, &bytes) == 1 else { return nil }
        let groups = withUnsafeBytes(of: bytes) { raw in
            (0..<8).map { UInt16(raw[2 * $0]) << 8 | UInt16(raw[2 * $0 + 1]) }
        }
        var best = (start: -1, length: 0)
        var start = -1
        for index in 0...8 {
            if index < 8, groups[index] == 0 {
                if start < 0 { start = index }
            } else if start >= 0 {
                if index - start > best.length { best = (start, index - start) }
                start = -1
            }
        }
        let hex = groups.map { String($0, radix: 16) }
        guard best.length > 1 else { return hex.joined(separator: ":") }
        let head = hex[..<best.start].joined(separator: ":")
        let tail = hex[(best.start + best.length)...].joined(separator: ":")
        return "\(head)::\(tail)"
    }
}
