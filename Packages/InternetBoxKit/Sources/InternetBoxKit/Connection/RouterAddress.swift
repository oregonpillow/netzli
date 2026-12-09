import Foundation

/// The router's address as `https://host[:port]`: a port of pyinternetbox's `normalize_hostname`.
///
/// A missing scheme becomes https, http becomes https (the router doesn't serve the API over HTTP), and any path is
/// dropped.
public struct RouterAddress: Sendable, Hashable, Codable, CustomStringConvertible {
    /// The name the router's certificate is for, and the address that finds it on its own network.
    public static let routerName = "internetbox.swisscom.ch"
    public static let standard = RouterAddress(host: routerName, port: nil)

    /// The host without brackets, e.g. "internetbox.swisscom.ch", "192.168.1.1" or "fe80::1".
    public let host: String
    public let port: Int?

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

    init(host: String, port: Int?) {
        self.host = host
        self.port = port
    }

    /// "https://host[:port]".
    public var url: String {
        let shown = host.contains(":") ? "[\(host)]" : host
        return port.map { "https://\(shown):\($0)" } ?? "https://\(shown)"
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
