import Foundation

/// The router's address as `https://host[:port]`: a port of pyinternetbox's `normalize_hostname`.
///
/// A missing scheme becomes https, http becomes https, and any path is dropped. Plain HTTP is only for a router that
/// refuses HTTPS, e.g. an Internet Box 2: `Discovery.probe` finds that out (pyinternetbox 0.9.0, `_choose_scheme`).
public struct RouterAddress: Sendable, Hashable, Codable, CustomStringConvertible {
    /// The name the router's certificate is for, and the address that finds it on its own network.
    public static let routerName = "internetbox.swisscom.ch"
    public static let standard = RouterAddress(host: routerName, port: nil)

    /// The host without brackets, e.g. "internetbox.swisscom.ch", "192.168.1.1" or "fe80::1".
    public let host: String
    public let port: Int?
    /// Plain HTTP rather than HTTPS, for a router that refuses HTTPS but answers HTTP, as an Internet Box 2 does: the
    /// password then crosses the home network unencrypted. False for a router saved before there was this.
    public let isPlainHTTP: Bool

    public init(_ text: String) throws {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.contains("://") { raw = "https://" + raw }
        guard let components = URLComponents(string: raw), let scheme = components.scheme?.lowercased() else {
            throw RouterError.invalidInput(
                String(localized: "“\(text)” isn't an address. Enter e.g. 192.168.1.1.", bundle: .module))
        }
        var host = (components.host ?? "").lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        var port = components.port
        switch scheme {
        case "https":
            break
        case "http":
            if port == 80 { port = nil }
        default:
            throw RouterError.invalidInput(
                String(localized: "The router's address must start with https://, not \(scheme)://.", bundle: .module))
        }
        guard !host.isEmpty else {
            throw RouterError.invalidInput(
                String(localized: "“\(text)” isn't an address. Enter e.g. 192.168.1.1.", bundle: .module))
        }
        self.init(host: host, port: port)
    }

    init(host: String, port: Int?, isPlainHTTP: Bool = false) {
        self.host = host
        self.port = port
        self.isPlainHTTP = isPlainHTTP
    }

    enum CodingKeys: String, CodingKey {
        case host, port, isPlainHTTP
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decodeIfPresent(Int.self, forKey: .port)
        isPlainHTTP = try container.decodeIfPresent(Bool.self, forKey: .isPlainHTTP) ?? false
    }

    /// The same router over plain HTTP, on HTTP's port: for a router that refuses HTTPS (`Discovery.probe`). Only at an
    /// IP address with HTTPS's own port, as iOS allows plain HTTP only on the local network (`NSAllowsLocalNetworking`),
    /// and a router named `internetbox.swisscom.ch` would need HTTPS for its name anyway. Nil otherwise.
    public var plainHTTP: RouterAddress? {
        guard !isPlainHTTP, port == nil, isIPAddress else { return nil }
        return RouterAddress(host: host, port: nil, isPlainHTTP: true)
    }

    /// "https://host[:port]", or "http://host" for plain HTTP.
    public var url: String {
        let shown = host.contains(":") ? "[\(host)]" : host
        let scheme = isPlainHTTP ? "http" : "https"
        return port.map { "\(scheme)://\(shown):\($0)" } ?? "\(scheme)://\(shown)"
    }

    public var description: String { url }

    /// Whether the host is an IPv4 or IPv6 address rather than a name.
    public var isIPAddress: Bool {
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, host, &v4) == 1 || inet_pton(AF_INET6, host, &v6) == 1
    }

    func url(path: String) -> URL? {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        return URL(string: url + encoded)
    }
}
