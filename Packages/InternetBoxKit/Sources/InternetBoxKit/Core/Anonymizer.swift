import Foundation

/// Replaces personal data in recorded router answers, so they can go into a public repository (07 › P0.5). The same
/// value gets the same stand-in everywhere, so the answers still fit together. `tools/anonymize.py` applies the same
/// rules, for `tools/capture_fixtures.py`; `Fixtures/anonymizer-sample.json` checks that both give the same result.
///
/// 1. Secrets, as `Secrets.hide` finds them: "<hidden>".
/// 2. Names of devices and networks: the values of `HostName`, `FriendlyName`, `UserFriendlyName`, `DeviceName`,
///    `SSID` and `Alias`, and of `Name` in a device (an object with a MAC address in `Key`, `PhysAddress` or
///    `MACAddress`) and in a device's list of names (objects with `Source` inside a device). They become "Network 1"
///    (SSIDs) or "Device 1". Serial
///    numbers (`SerialNumber`) become "SN0000000001". In DynDNS hosts (objects with `service` and `hostname`), the
///    host name becomes "host1.example.net" and the user name "user1". Names of 2 characters or more are replaced
///    inside other text too, as whole words (not next to a letter or digit), except in values of `DeviceType`,
///    `Type`, `Source`, `Tags` and `DiscoverySource`. Names that are MAC or IP addresses are left to rules 3, 5 and 6.
/// 3. MAC addresses, in values and keys: "02:00:00:00:00:01", in the original's case and separator. Not
///    00:00:00:00:00:00 or FF:FF:FF:FF:FF:FF. Once found, a MAC address is also replaced where it's written without
///    separators or inside a longer string, e.g. a DHCP client ID "01:3c:22:fb:11:22:33".
/// 4. Email addresses: "user1@example.com".
/// 5. Public IPv4 addresses: "203.0.113.1". Private (RFC 1918), shared (100.64.0.0/10), loopback, link-local,
///    multicast and reserved addresses stay: they're the same in many homes and don't identify one. Values of keys
///    ending in `Version` aren't addresses, even when they look like one ("1.2.3.4").
/// 6. IPv6 addresses: global ones "2001:db8::1", unique local ones "fd00::1", link-local ones "fe80::1". They're
///    replaced whole: the last half of an address is often made from the device's MAC address.
/// 7. Public keys (keys ending in `PublicKey`): 32 bytes of the stand-in's number, in base64.
///
/// Stand-ins are numbered in the order the values first appear, reading objects by their sorted keys, so they're
/// numbered the same way in Swift and Python.
public struct Anonymizer: Sendable {
    static let nameKeys: Set<String> = ["HostName", "FriendlyName", "UserFriendlyName", "DeviceName", "SSID", "Alias"]
    static let macKeys = ["Key", "PhysAddress", "MACAddress"]
    static let keepTextKeys: Set<String> = ["DeviceType", "Type", "Source", "Tags", "DiscoverySource"]

    private var names: [String: String] = [:]
    private var nameCounts: [String: Int] = [:]
    /// The names as whole words, longest first, so "Anna's iPhone 2" is replaced before "Anna's iPhone".
    private var namesInText: NSRegularExpression?
    /// Upper-case MAC addresses with colons, and their numbers.
    private var macs: [String: Int] = [:]
    private var emails: [String: String] = [:]
    private var ipv4: [String: String] = [:]
    private var ipv6: [String: String] = [:]
    private var ipv6Counts: [String: Int] = [:]
    private var publicKeys: [String: String] = [:]

    public init() {}

    /// Anonymizes recorded values together: names and MAC addresses found in one are replaced in all.
    public mutating func anonymize(_ values: [JSONValue]) -> [JSONValue] {
        for value in values { collect(value, inDevice: false) }
        let words = names.keys.filter { $0.unicodeScalars.count >= 2 }
            .sorted { first, second in
                let (a, b) = (first.unicodeScalars, second.unicodeScalars)
                return a.count != b.count ? a.count > b.count : a.lexicographicallyPrecedes(b)
            }
        if !words.isEmpty {
            let alternatives = words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            namesInText = try? NSRegularExpression(pattern: "(?<![0-9A-Za-z])(?:\(alternatives))(?![0-9A-Za-z])")
        }
        return values.map { transform(Secrets.hide($0), key: nil) }
    }

    /// Keys in the order of their Unicode scalars, as Python's `sorted` orders them.
    static func sortedKeys(_ object: [String: JSONValue]) -> [String] {
        object.keys.sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) }
    }

    // MARK: - Collecting names and MAC addresses

    private mutating func collect(_ value: JSONValue, inDevice: Bool) {
        switch value {
        case .object(let object):
            let isDevice = Self.macKeys.contains { object[$0]?.stringValue.map(Self.isMAC) ?? false }
            let hasName = isDevice || (inDevice && object["Source"] != nil)
            let isDynDNSHost = object["service"] != nil && object["hostname"] != nil
            for key in Self.sortedKeys(object) {
                collectMACs(in: key)
                let child = object[key]!
                if let text = child.stringValue, !text.isEmpty {
                    if key == "SerialNumber" {
                        name(text, kind: "SN")
                    } else if isDynDNSHost && (key == "hostname" || key == "username") {
                        name(text, kind: key == "hostname" ? "host" : "user")
                    } else if Self.nameKeys.contains(key) || (key == "Name" && hasName) {
                        name(text, kind: key == "SSID" ? "Network" : "Device")
                    }
                }
                collect(child, inDevice: inDevice || isDevice)
            }
        case .array(let array):
            for element in array { collect(element, inDevice: inDevice) }
        case .string(let string):
            collectMACs(in: string)
        default:
            break
        }
    }

    private mutating func name(_ text: String, kind: String) {
        guard names[text] == nil, !text.contains(Secrets.hidden), !Self.isAddress(text) else { return }
        let count = (nameCounts[kind] ?? 0) + 1
        nameCounts[kind] = count
        names[text] =
            switch kind {
            case "SN": "SN" + String(format: "%010d", count)
            case "host": "host\(count).example.net"
            case "user": "user\(count)"
            default: "\(kind) \(count)"
            }
    }

    private mutating func collectMACs(in string: String) {
        for match in Self.matches(of: Self.macPattern, in: string) {
            let normalized = match.uppercased().replacingOccurrences(of: "-", with: ":")
            guard normalized != "00:00:00:00:00:00", normalized != "FF:FF:FF:FF:FF:FF", macs[normalized] == nil else {
                continue
            }
            macs[normalized] = macs.count + 1
        }
    }

    // MARK: - Transforming

    private mutating func transform(_ value: JSONValue, key: String?) -> JSONValue {
        switch value {
        case .object(let object):
            var result: [String: JSONValue] = [:]
            for key in Self.sortedKeys(object) {
                let newKey = text(key, key: nil)
                result[newKey] = transform(object[key]!, key: key)
            }
            return .object(result)
        case .array(let array):
            return .array(array.map { transform($0, key: key) })
        case .string(let string):
            if let key, key.lowercased().hasSuffix("publickey"), !string.isEmpty, string != Secrets.hidden {
                return .string(publicKey(string))
            }
            return .string(text(string, key: key))
        default:
            return value
        }
    }

    private mutating func text(_ string: String, key: String?) -> String {
        var result = string
        if !(key.map(Self.keepTextKeys.contains) ?? false) {
            if let standIn = names[string] { return standIn }
            if let namesInText {
                let names = names
                result = replace(namesInText, in: result) { _, match in names[match] ?? match }
            }
        }
        result = replace(Self.macPattern, in: result) { this, match in this.mac(match) }
        result = replaceKnownMACs(in: result)
        result = replace(Self.emailPattern, in: result) { this, match in this.email(match) }
        if !(key?.hasSuffix("Version") ?? false) {
            result = replace(Self.ipv4Pattern, in: result) { this, match in this.ipv4(match) }
        }
        result = replace(Self.ipv6Pattern, in: result) { this, match in this.ipv6(match) }
        return result
    }

    static func matches(of pattern: NSRegularExpression, in string: String) -> [String] {
        pattern.matches(in: string, range: NSRange(string.startIndex..., in: string)).compactMap { match in
            Range(match.range, in: string).map { String(string[$0]) }
        }
    }

    private mutating func replace(
        _ pattern: NSRegularExpression, in string: String, with standIn: (inout Anonymizer, String) -> String
    ) -> String {
        let matches = pattern.matches(in: string, range: NSRange(string.startIndex..., in: string))
        guard !matches.isEmpty else { return string }
        var result = ""
        var last = string.startIndex
        for match in matches {
            guard let range = Range(match.range, in: string) else { continue }
            result += string[last..<range.lowerBound]
            result += standIn(&self, String(string[range]))
            last = range.upperBound
        }
        return result + string[last...]
    }

    // MARK: - MAC addresses

    static let macPattern = try! NSRegularExpression(
        pattern: "(?<![0-9A-Fa-f])(?<![0-9A-Fa-f][:-])[0-9A-Fa-f]{2}([:-])[0-9A-Fa-f]{2}(?:\\1[0-9A-Fa-f]{2}){4}"
            + "(?![0-9A-Fa-f])(?![:-][0-9A-Fa-f])")

    static func isMAC(_ text: String) -> Bool {
        macPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.range.length == text.utf16.count
    }

    /// Whether the whole text is a MAC, IPv4 or IPv6 address.
    static func isAddress(_ text: String) -> Bool {
        var address = in6_addr()
        return isMAC(text) || isPublicIPv4(text) != nil || inet_pton(AF_INET6, text, &address) == 1
    }

    private func macStandIn(number: Int, separator: String, lowercase: Bool) -> String {
        let standIn = [
            "02", "00", "00", "00", String(format: "%02X", (number >> 8) & 0xFF), String(format: "%02X", number & 0xFF),
        ]
        .joined(separator: separator)
        return lowercase ? standIn.lowercased() : standIn
    }

    private mutating func mac(_ match: String) -> String {
        let normalized = match.uppercased().replacingOccurrences(of: "-", with: ":")
        guard normalized != "00:00:00:00:00:00", normalized != "FF:FF:FF:FF:FF:FF" else { return match }
        let number = macs[normalized] ?? macs.count + 1
        macs[normalized] = number
        return macStandIn(
            number: number, separator: match.contains("-") ? "-" : ":",
            lowercase: match.contains(where: \.isLowercase))
    }

    /// Known MAC addresses written another way: without separators, or inside a longer string.
    private func replaceKnownMACs(in string: String) -> String {
        var result = string
        for (mac, number) in macs.sorted(by: { $0.value < $1.value }) {
            let pairs = mac.split(separator: ":")
            for separator in [":", "-", ""] {
                let form = pairs.joined(separator: separator)
                var output = ""
                var rest = result[...]
                while let range = rest.range(of: form, options: [.caseInsensitive, .literal]) {
                    output += rest[..<range.lowerBound]
                    output += macStandIn(
                        number: number, separator: separator, lowercase: rest[range].contains(where: \.isLowercase))
                    rest = rest[range.upperBound...]
                }
                result = output + rest
            }
        }
        return result
    }

    // MARK: - Email addresses

    static let emailPattern = try! NSRegularExpression(pattern: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}")

    private mutating func email(_ match: String) -> String {
        if let known = emails[match.lowercased()] { return known }
        let standIn = "user\(emails.count + 1)@example.com"
        emails[match.lowercased()] = standIn
        return standIn
    }

    // MARK: - IP addresses

    static let ipv4Pattern = try! NSRegularExpression(
        pattern: "(?<![0-9A-Za-z.])[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}(?![0-9A-Za-z])(?!\\.[0-9])")

    /// Whether a dotted address is public, i.e. could identify a home. Nil if it isn't an address: four numbers up to
    /// 255, without leading zeros.
    static func isPublicIPv4(_ text: String) -> Bool? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let isNumber = { (part: Substring) in
            (1...3).contains(part.count) && part.allSatisfy { ("0"..."9").contains($0) }
                && (part == "0" || !part.hasPrefix("0"))
        }
        guard parts.count == 4, parts.allSatisfy(isNumber) else { return nil }
        let octets = parts.compactMap { UInt8($0) }
        guard octets.count == 4 else { return nil }
        let (a, b, c) = (octets[0], octets[1], octets[2])
        let local =
            a == 0 || a == 10 || a == 127 || a >= 224 || (a == 100 && (64...127).contains(b))
            || (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
            || (a == 192 && b == 0 && c == 0) || (a == 198 && (18...19).contains(b))
        let documentation =
            (a == 192 && b == 0 && c == 2) || (a == 198 && b == 51 && c == 100) || (a == 203 && b == 0 && c == 113)
        return !local && !documentation
    }

    private mutating func ipv4(_ match: String) -> String {
        guard Self.isPublicIPv4(match) == true else { return match }
        if let known = ipv4[match] { return known }
        let number = ipv4.count + 1
        let standIn = number <= 254 ? "203.0.113.\(number)" : "198.51.100.\((number - 254) % 254 + 1)"
        ipv4[match] = standIn
        return standIn
    }

    static let ipv6Pattern = try! NSRegularExpression(
        pattern: "(?<![0-9A-Za-z:.])[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}(?![0-9A-Za-z:.])")

    private mutating func ipv6(_ match: String) -> String {
        var address = in6_addr()
        guard inet_pton(AF_INET6, match, &address) == 1 else { return match }
        let bytes = withUnsafeBytes(of: &address) { Array($0) }
        let kind: String
        switch (bytes[0], bytes[1]) {
        case (0x20, 0x01) where bytes[2] == 0x0D && bytes[3] == 0xB8: return match
        case (0x20...0x3F, _): kind = "2001:db8::"
        case (0xFC...0xFD, _): kind = "fd00::"
        case (0xFE, 0x80...0xBF): kind = "fe80::"
        default: return match
        }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count))
        let canonical = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        if let known = ipv6[canonical] { return known }
        let number = (ipv6Counts[kind] ?? 0) + 1
        ipv6Counts[kind] = number
        let standIn = kind + String(number, radix: 16)
        ipv6[canonical] = standIn
        return standIn
    }

    // MARK: - Public keys

    private mutating func publicKey(_ key: String) -> String {
        if let known = publicKeys[key] { return known }
        let number = publicKeys.count + 1
        let standIn = Data(repeating: UInt8(number % 256), count: 32).base64EncodedString()
        publicKeys[key] = standIn
        return standIn
    }
}
