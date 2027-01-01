import CResolv
import Foundation

/// An IPv4 address, as a number in host byte order.
public struct IPv4Address: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public let value: UInt32

    public init(_ value: UInt32) {
        self.value = value
    }

    /// From dotted text, e.g. "192.168.1.1". Like Python's `ipaddress`: four numbers up to 255, without leading
    /// zeros, which some systems read as octal. (`inet_pton` on Apple's systems accepts them.)
    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard (1...3).contains(part.count), part.allSatisfy({ ("0"..."9").contains($0) }),
                part == "0" || part.first != "0", let byte = UInt8(part)
            else { return nil }
            value = value << 8 | UInt32(byte)
        }
        self.value = value
    }

    init(_ address: in_addr) {
        value = UInt32(bigEndian: address.s_addr)
    }

    public var description: String {
        [24, 16, 8, 0].map { String((value >> $0) & 0xFF) }.joined(separator: ".")
    }

    /// In one of the private ranges of RFC 1918: 10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16.
    public var isPrivate: Bool {
        value >> 24 == 10 || value >> 20 == 0xAC1 || value >> 16 == 0xC0A8
    }

    public static func < (lhs: IPv4Address, rhs: IPv4Address) -> Bool { lhs.value < rhs.value }
}

/// The network the phone is on: its IPv4 address and netmask.
public struct LocalNetwork: Sendable, Hashable, Codable {
    public let address: IPv4Address
    public let netmask: IPv4Address

    public init(address: IPv4Address, netmask: IPv4Address) {
        self.address = address
        self.netmask = netmask
    }

    /// The phone's network (02 › This iPhone): the first of `en0`, `en1`, … with an IPv4 address that isn't link-local.
    /// That's `en0`, the Wi-Fi, on an iPhone or iPad on Wi-Fi; a cable's otherwise, e.g. an iPad's USB-C Ethernet
    /// adapter, or a Mac's, where the app runs as an iPad app or in the simulator, and `en0` may be its Wi-Fi, off.
    public static func current() -> LocalNetwork? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: [(number: Int, network: LocalNetwork)] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = entry.pointee
            let name = String(cString: item.ifa_name)
            guard name.hasPrefix("en"), let number = Int(name.dropFirst(2)), let address = item.ifa_addr,
                address.pointee.sa_family == UInt8(AF_INET), let netmask = item.ifa_netmask
            else { continue }
            let network = LocalNetwork(address: ipv4(address), netmask: ipv4(netmask))
            if network.address.value >> 16 != 0xA9FE { found.append((number, network)) }
        }
        return found.min { $0.number < $1.number }?.network
    }

    /// The IPv4 address of an interface, from `getifaddrs`, e.g. `en0`.
    public static func current(interface: String) -> LocalNetwork? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = entry.pointee
            guard String(cString: item.ifa_name) == interface, let address = item.ifa_addr,
                address.pointee.sa_family == UInt8(AF_INET), let netmask = item.ifa_netmask
            else { continue }
            return LocalNetwork(address: ipv4(address), netmask: ipv4(netmask))
        }
        return nil
    }

    private static func ipv4(_ address: UnsafeMutablePointer<sockaddr>) -> IPv4Address {
        address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { IPv4Address($0.pointee.sin_addr) }
    }

    /// The netmask's length, e.g. 24 for 255.255.255.0.
    public var prefixLength: Int { netmask.value.nonzeroBitCount }

    public var networkAddress: IPv4Address { IPv4Address(address.value & netmask.value) }
    public var broadcastAddress: IPv4Address { IPv4Address(address.value | ~netmask.value) }

    public func contains(_ other: IPv4Address) -> Bool {
        other.value & netmask.value == networkAddress.value
    }
}

/// Finds the router (02 › Discovery): first by its name, `internetbox.swisscom.ch`, which the router's DNS answers
/// with its address; then at the addresses routers usually have on the phone's network. A host is an Internet Box when
/// `DeviceInfo:get` answers, without the password, with a manufacturer, model, serial number and firmware.
public enum Discovery {
    /// How long to wait for each address.
    public static let probeTimeout: Duration = .seconds(3)

    /// What an address answered.
    public enum ProbeResult: Sendable, Hashable {
        /// An Internet Box answered: over plain HTTP if it refused HTTPS, e.g. an Internet Box 2.
        case internetBox(DeviceInfo, overPlainHTTP: Bool = false)
        /// Something answered with a certificate that can't be checked: the app shows its details and asks "Trust
        /// this router?" (02 › TLS).
        case untrustedCertificate(CertificateDetails)
        /// No answer, or not an Internet Box's.
        case nothing

        /// Where the router answered, when `asked` was asked: its plain HTTP address if it answered over HTTP.
        public func address(asked: RouterAddress) -> RouterAddress {
            guard case .internetBox(_, true) = self else { return asked }
            return asked.plainHTTP ?? asked
        }
    }

    public typealias Probe = @Sendable (RouterAddress) async -> ProbeResult

    public struct Found: Sendable, Hashable {
        public let address: RouterAddress
        public let info: DeviceInfo
    }

    public struct Outcome: Sendable, Hashable {
        /// The router, or nil: then the app asks for the address (01 › Onboarding, *Enter address*).
        public var found: Found?
        /// Addresses that answered with a certificate that can't be checked.
        public var untrusted: [CertificateDetails]
    }

    /// Looks for the router: `internetbox.swisscom.ch` first, then the `candidates` all at once.
    public static func find(
        network: LocalNetwork? = LocalNetwork.current(),
        dnsServers: [String] = Discovery.dnsServers(),
        probe: @escaping Probe = { await Discovery.probe($0) }
    ) async -> Outcome {
        var untrusted: [CertificateDetails] = []
        switch await probe(.standard) {
        case .internetBox(let info, _): return Outcome(found: Found(address: .standard, info: info), untrusted: [])
        case .untrustedCertificate(let details): untrusted.append(details)
        case .nothing: break
        }
        let candidates = candidates(network: network, dnsServers: dnsServers)
        let results = await withTaskGroup(of: (Int, ProbeResult).self) { group in
            for (index, address) in candidates.enumerated() {
                group.addTask { (index, await probe(address)) }
            }
            var results: [Int: ProbeResult] = [:]
            for await (index, result) in group { results[index] = result }
            return results
        }
        var found: Found?
        for (index, address) in candidates.enumerated() {
            switch results[index] {
            case .internetBox(let info, _):
                found = found ?? Found(address: results[index]?.address(asked: address) ?? address, info: info)
            case .untrustedCertificate(let details): untrusted.append(details)
            case .nothing, nil: break
            }
        }
        return Outcome(found: found, untrusted: found == nil ? untrusted : [])
    }

    /// Where the router with `serialNumber` answers among the `candidates`, all asked at once: its home address, once
    /// it was found elsewhere, e.g. by its name. Nil if it answers at none of them.
    public static func homeAddress(
        of serialNumber: String,
        network: LocalNetwork? = LocalNetwork.current(),
        dnsServers: [String] = Discovery.dnsServers(),
        probe: @escaping Probe = { await Discovery.probe($0) }
    ) async -> RouterAddress? {
        await withTaskGroup(of: RouterAddress?.self) { group in
            for address in candidates(network: network, dnsServers: dnsServers) {
                group.addTask {
                    let result = await probe(address)
                    guard case .internetBox(let info, _) = result, info.serialNumber == serialNumber else { return nil }
                    return result.address(asked: address)
                }
            }
            for await address in group {
                guard let address else { continue }
                group.cancelAll()
                return address
            }
            return nil
        }
    }

    /// The addresses to try when `internetbox.swisscom.ch` doesn't answer, e.g. because the phone uses a Pi-hole: the
    /// first and last address of the phone's network (192.168.1.1 is Swisscom's default; the tested box is at
    /// 192.168.0.254), the same in the phone's /24 when the network is larger, and the DNS servers that have a private
    /// address. Never the phone's own address.
    public static func candidates(network: LocalNetwork?, dnsServers: [String]) -> [RouterAddress] {
        var addresses: [IPv4Address] = []
        if let network, (8...30).contains(network.prefixLength) {
            addresses += [
                IPv4Address(network.networkAddress.value + 1), IPv4Address(network.broadcastAddress.value - 1),
            ]
            if network.prefixLength < 24 {
                let block = network.address.value & 0xFFFF_FF00
                addresses += [IPv4Address(block + 1), IPv4Address(block + 254)]
            }
        }
        addresses += dnsServers.compactMap(IPv4Address.init).filter(\.isPrivate)
        var seen: Set<IPv4Address> = []
        return
            addresses
            .filter { $0 != network?.address && seen.insert($0).inserted }
            .map { RouterAddress(host: $0.description, port: nil) }
    }

    /// The IPv4 DNS servers the phone uses, from the resolver's configuration.
    public static func dnsServers() -> [String] {
        let state = UnsafeMutableRawPointer.allocate(
            byteCount: MemoryLayout<__res_9_state>.size, alignment: MemoryLayout<__res_9_state>.alignment)
        state.initializeMemory(as: UInt8.self, repeating: 0, count: MemoryLayout<__res_9_state>.size)
        defer { state.deallocate() }
        let resolver = state.assumingMemoryBound(to: __res_9_state.self)
        guard res_9_ninit(resolver) == 0 else { return [] }
        defer { res_9_ndestroy(resolver) }
        var servers = [res_9_sockaddr_union](repeating: res_9_sockaddr_union(), count: 8)
        let count = Int(res_9_getservers(resolver, &servers, Int32(servers.count)))
        return servers.prefix(max(0, count)).compactMap { server in
            var server = server
            return withUnsafeBytes(of: &server) { bytes -> String? in
                let address = bytes.load(as: sockaddr_in.self)
                guard address.sin_family == UInt8(AF_INET) else { return nil }
                return IPv4Address(address.sin_addr).description
            }
        }
    }

    /// Asks `address` for `DeviceInfo:get`, without the password, for up to 3 s (`timeout`, longer in tests). A router
    /// that refuses HTTPS is asked again over plain HTTP, as pyinternetbox 0.9.0 does for an Internet Box 2, which
    /// serves only HTTP: only a refused connection, not a timeout, and only at an IP address (`RouterAddress.plainHTTP`).
    ///
    /// - Parameter allowsPlainHTTP: false for a router saved with HTTPS: it keeps it, as anyone on the network could
    ///   refuse HTTPS and answer over HTTP in its name.
    public static func probe(
        _ address: RouterAddress, pin: CertificatePin? = nil, allowsPlainHTTP: Bool = true,
        configuration: URLSessionConfiguration = .ephemeral, timeout: Duration = probeTimeout
    ) async -> ProbeResult {
        configuration.timeoutIntervalForResource = timeout.seconds + 1
        let connection = HTTPRouterConnection(address: address, password: nil, pin: pin, configuration: configuration)
        var call = InternetBox.Devices.infoCall
        call.timeout = timeout
        do {
            let info = DeviceInfo(json: try await connection.call(call).body)
            return info.isInternetBox ? .internetBox(info, overPlainHTTP: address.isPlainHTTP) : .nothing
        } catch RouterError.certificate {
            return await connection.lastCertificateFailure.map(ProbeResult.untrustedCertificate) ?? .nothing
        } catch RouterError.unreachable(let underlying) {
            guard allowsPlainHTTP, isRefused(underlying), let plain = address.plainHTTP else { return .nothing }
            return await probe(plain, configuration: configuration, timeout: timeout)
        } catch {
            return .nothing
        }
    }

    /// Whether nothing listens on the port: the router answered, but refused the connection, e.g. HTTPS's on an
    /// Internet Box 2 (pyinternetbox's `connection_refused`).
    static func isRefused(_ error: any Error) -> Bool {
        (error as? URLError)?.code == .cannotConnectToHost
    }

    /// Where a saved router is when a call to it fails with `unreachable` (02 › Discovery).
    public enum Presence: Sendable, Hashable {
        /// It answers `DeviceInfo:get`: it's there, but too busy for the call. Try again with backoff (01 › *Router
        /// busy*).
        case busy
        /// Another Internet Box answers at its address (01 › *A different router*).
        case differentRouter(DeviceInfo)
        /// Nothing answers (01 › *Not at home*).
        case notHere
    }

    /// Asks the router's address for `DeviceInfo:get` (no password, 3 s) and compares the serial number.
    public static func presence(
        of serialNumber: String, at address: RouterAddress, probe: Probe = { await Discovery.probe($0) }
    ) async -> Presence {
        guard case .internetBox(let info, _) = await probe(address) else { return .notHere }
        return info.serialNumber == serialNumber ? .busy : .differentRouter(info)
    }
}
