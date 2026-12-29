import Foundation

/// Replaces personal data in recorded router answers, so they can go into a public repository (07 › P0.5). The same
/// value gets the same stand-in everywhere, so the answers still fit together. `tools/anonymize.py` applies the same
/// rules, for `tools/capture_fixtures.py`; `Fixtures/anonymizer-sample.json` checks that both give the same result.
///
/// 1. Secrets, as `Secrets.hide` finds them: "<hidden>".
/// 2. Names of devices and networks: the values of `HostName`, `FriendlyName`, `UserFriendlyName`, `DeviceName`,
///    `DiscoveredDeviceName` and `SSID`; of `Name` and `Alias` in a device (an object whose `Key` is a MAC address or
///    holds a UUID, unlike the router's own interfaces, such as `{"Key": "lan"}`); of `Name` in a device's lists of
///    names and mDNS services (objects with `Source` or `ServiceName` inside a device); of `Alias` in a VPN client (an
///    object with a `PreSharedKey`); and the instance and host names in mDNS names, wherever they are ("Anna's iPhone"
///    in "Anna's iPhone._companion-link._tcp.local.", "Annas-iPhone" in "Annas-iPhone.local."). They become
///    "Network 1" (SSIDs) or "Device 1". The router's own names stay, since requests use them: those of its
///    interfaces, such as "lan", "guest" or a server's "default", and the names it gives devices itself, from its
///    defaults and its list of models: those in a device's `Names` with `Source` "default" or "dil", such as "Device"
///    (as in "Devices.Device.HGW"), also with the number the router adds to tell devices apart ("Device-11"). Serial
///    numbers (`SerialNumber`) become "SN0000000001", and the identifiers of Wi-Fi access points, which they send over
///    the air (`NASIdentifier`), "0000000000000001". In DynDNS hosts (objects with `service` and `hostname`), the
///    host name becomes "host1.example.net" and the user name "user1". Names of 2 characters or more are replaced
///    inside other text too, as whole words (not next to a letter or digit), also where characters other than
///    letters and digits are written as "_", as in mDNS record IDs ("PTR-Anna_s_iPhone__companion-link__tcp_local_"
///    becomes "PTR-Device_1__companion-link__tcp_local_"), except in values of `DeviceType`, `Type`, `Source`,
///    `Tags` and `DiscoverySource`. Names that are MAC or IP addresses are left to rules 4, 6 and 7.
/// 3. UUIDs, in values and keys: "00000000-0000-0000-0000-000000000001". Not the nil UUID.
/// 4. MAC addresses, in values and keys: "02:00:00:00:00:01", in the original's case and separator. Not
///    00:00:00:00:00:00 or FF:FF:FF:FF:FF:FF. Once found, a MAC address is also replaced where it's written without
///    separators or inside a longer string, e.g. a DHCP client ID "01:3c:22:fb:11:22:33".
/// 5. Email addresses: "user1@example.com".
/// 6. Public IPv4 addresses: "203.0.113.1". Private (RFC 1918), shared (100.64.0.0/10), loopback, link-local,
///    multicast and reserved addresses stay: they're the same in many homes and don't identify one. Values of keys
///    ending in `Version` aren't addresses, even when they look like one ("1.2.3.4").
/// 7. IPv6 addresses: global ones "2001:db8::1", unique local ones "fd00::1", link-local ones "fe80::1". They're
///    replaced whole: the last half of an address is often made from the device's MAC address.
/// 8. Public keys (keys ending in `PublicKey`): 32 bytes of the stand-in's number, in base64.
/// 9. User agents (values of `UserAgent`), which tell what apps a household uses: "Agent 1".
/// 10. Vendor data in Wi-Fi scans (values of `VendorIEs`): `[]`. Access points send it raw, and it can name a
///     neighbour's device, its maker, model and serial number.
///
/// Stand-ins are numbered in the order the values first appear, reading objects by their sorted keys, so they're
/// numbered the same way in Swift and Python.
public struct Anonymizer: Sendable {
    static let nameKeys: Set<String> = [
        "HostName", "FriendlyName", "UserFriendlyName", "DeviceName", "DiscoveredDeviceName", "SSID",
    ]
    static let keepTextKeys: Set<String> = ["DeviceType", "Type", "Source", "Tags", "DiscoverySource"]
    /// Where the router's own names for a device come from: its defaults and its list of models.
    static let routerSources: Set<String> = ["default", "dil"]

    private var names: [String: String] = [:]
    private var nameCounts: [String: Int] = [:]
    /// The names as whole words, longest first, so "Anna's iPhone 2" is replaced before "Anna's iPhone".
    private var namesInText: NSRegularExpression?
    /// The names written with "_" for each character other than a letter or digit, and the names.
    private var underscoredNames: [String: String] = [:]
    /// Upper-case MAC addresses with colons, and their numbers.
    private var macs: [String: Int] = [:]
    private var emails: [String: String] = [:]
    private var ipv4: [String: String] = [:]
    private var ipv6: [String: String] = [:]
    private var ipv6Counts: [String: Int] = [:]
    private var uuids: [String: String] = [:]
    private var publicKeys: [String: String] = [:]
    private var userAgents: [String: String] = [:]

    public init() {}

    /// The values it replaced: names, MAC and IP addresses, e-mail addresses, UUIDs, keys and user agents. A problem
    /// report's file checks that none is left anywhere (`Fixture.forReport()`). Not those that are stand-ins
    /// themselves, as in answers anonymized before, e.g. the demo's: "Device 3" can stand for another device now.
    var replacedValues: Set<String> {
        let originals = Set(names.keys).union(macs.keys).union(emails.keys).union(ipv4.keys).union(ipv6.keys)
            .union(uuids.keys).union(publicKeys.keys).union(userAgents.keys)
        let standIns = Set(names.values).union(emails.values).union(ipv4.values).union(ipv6.values)
            .union(uuids.values).union(publicKeys.values).union(userAgents.values)
            .union(macs.values.map { macStandIn(number: $0, separator: ":", lowercase: false) })
        return originals.subtracting(standIns)
    }

    /// Anonymizes recorded values together: names and MAC addresses found in one are replaced in all.
    public mutating func anonymize(_ values: [JSONValue]) -> [JSONValue] {
        for value in values { collect(value, inDevice: false) }
        let words = names.keys.filter { $0.unicodeScalars.count >= 2 }
            .sorted { first, second in
                let (a, b) = (first.unicodeScalars, second.unicodeScalars)
                return a.count != b.count ? a.count > b.count : a.lexicographicallyPrecedes(b)
            }
        if !words.isEmpty {
            let alternatives = words.map(Self.namePattern).joined(separator: "|")
            namesInText = try? NSRegularExpression(pattern: "(?<![0-9A-Za-z])(?:\(alternatives))(?![0-9A-Za-z])")
        }
        for word in words where underscoredNames[Self.underscored(word)] == nil {
            underscoredNames[Self.underscored(word)] = word
        }
        return values.map { transform(Secrets.hide($0), key: nil) }
    }

    static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(scalar) || ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar)
    }

    static func isHexDigit(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
    }

    /// Text with each character other than a letter or digit written as "_".
    static func underscored(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { isLetterOrDigit($0) ? $0 : "_" }))
    }

    /// A name, with each character other than a letter or digit also matching "_".
    static func namePattern(_ name: String) -> String {
        name.unicodeScalars.map { scalar in
            let escaped = NSRegularExpression.escapedPattern(for: String(scalar))
            return isLetterOrDigit(scalar) ? escaped : "(?:\(escaped)|_)"
        }
        .joined()
    }

    /// Keys in the order of their Unicode scalars, as Python's `sorted` orders them.
    static func sortedKeys(_ object: [String: JSONValue]) -> [String] {
        object.keys.sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) }
    }

    // MARK: - Collecting names and MAC addresses

    private mutating func collect(_ value: JSONValue, inDevice: Bool) {
        switch value {
        case .object(let object):
            let isDevice = Self.isDevice(object)
            let own = isDevice ? Self.routerNames(object) : []
            let hasName =
                isDevice
                || (inDevice && (object["Source"] != nil || object["ServiceName"] != nil) && !Self.isFromRouter(object))
            let hasAlias = isDevice || object.keys.contains { $0.lowercased() == "presharedkey" }
            let isDynDNSHost = object["service"] != nil && object["hostname"] != nil
            for key in Self.sortedKeys(object) {
                collectMACs(in: key)
                let child = object[key]!
                if let text = child.stringValue, !text.isEmpty {
                    if key == "SerialNumber" {
                        name(text, kind: "SN")
                    } else if key == "NASIdentifier" {
                        name(text, kind: "NAS")
                    } else if isDynDNSHost && (key == "hostname" || key == "username") {
                        name(text, kind: key == "hostname" ? "host" : "user")
                    } else if Self.nameKeys.contains(key)
                        || (!own.contains(text) && ((key == "Name" && hasName) || (key == "Alias" && hasAlias)))
                    {
                        name(text, kind: key == "SSID" ? "Network" : "Device")
                    }
                }
                collect(child, inDevice: inDevice || isDevice)
            }
        case .array(let array):
            for element in array { collect(element, inDevice: inDevice) }
        case .string(let string):
            collectMACs(in: string)
            if let instance = Self.wholeMatch(of: Self.mdnsInstancePattern, in: string)
                ?? Self.wholeMatch(of: Self.mdnsHostPattern, in: string)
            {
                name(instance, kind: "Device")
            }
        default:
            break
        }
    }

    /// An object whose `Key` is a MAC address or holds a UUID, as devices on the network have.
    static func isDevice(_ object: [String: JSONValue]) -> Bool {
        guard let key = object["Key"]?.stringValue else { return false }
        return isMAC(key) || !matches(of: uuidPattern, in: key).isEmpty
    }

    /// Whether an entry in a device's `Names` is one the router gives it itself, e.g.
    /// `{"Name": "Device", "Source": "default"}`.
    static func isFromRouter(_ object: [String: JSONValue]) -> Bool {
        guard let source = object["Source"]?.stringValue else { return false }
        return routerSources.contains(source)
    }

    /// The names the router gives a device itself, also with the number it adds to tell devices apart: "Device",
    /// "Device-11".
    static func routerNames(_ device: [String: JSONValue]) -> Set<String> {
        var names: Set<String> = []
        for entry in device["Names"]?.arrayValue ?? [] {
            guard let object = entry.objectValue, isFromRouter(object), let name = object["Name"]?.stringValue else {
                continue
            }
            names.insert(name)
            if let suffix = object["Suffix"]?.stringValue, !suffix.isEmpty {
                names.insert("\(name)-\(suffix)")
            }
        }
        return names
    }

    /// Whole values: "Anna's iPhone._companion-link._tcp.local." and "Annas-iPhone.local.", as mDNS records have
    /// them.
    static let mdnsInstancePattern = try! NSRegularExpression(
        pattern: "^([^._][^.]*)\\._[A-Za-z0-9-]+\\._(?:tcp|udp)\\.local\\.? *\\z")
    static let mdnsHostPattern = try! NSRegularExpression(pattern: "^([A-Za-z0-9][A-Za-z0-9_-]*)\\.local\\.? *\\z")

    /// The first group of a pattern that matches the whole text.
    static func wholeMatch(of pattern: NSRegularExpression, in text: String) -> String? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    private mutating func name(_ text: String, kind: String) {
        guard names[text] == nil, !text.contains(Secrets.hidden), !Self.isAddress(text) else { return }
        let count = (nameCounts[kind] ?? 0) + 1
        nameCounts[kind] = count
        names[text] =
            switch kind {
            case "SN": "SN" + String(format: "%010d", count)
            case "NAS": String(format: "%016X", count)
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
        if key == "VendorIEs" { return .array([]) }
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
            if key == "UserAgent", !string.isEmpty {
                return .string(userAgent(string))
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
                let (names, underscoredNames) = (names, underscoredNames)
                result = replace(namesInText, in: result) { _, match in
                    if let standIn = names[match] { return standIn }
                    guard let name = underscoredNames[Self.underscored(match)], let standIn = names[name] else {
                        return match
                    }
                    return Self.underscored(standIn)
                }
            }
        }
        result = replace(Self.uuidPattern, in: result) { this, match in this.uuid(match) }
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

    // MARK: - UUIDs

    static let uuidPattern = try! NSRegularExpression(
        pattern: "(?<![0-9A-Fa-f-])[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}(?![0-9A-Fa-f-])")

    private mutating func uuid(_ match: String) -> String {
        guard match.contains(where: { $0 != "0" && $0 != "-" }) else { return match }
        if let known = uuids[match.lowercased()] { return known }
        let standIn = "00000000-0000-0000-0000-" + String(format: "%012d", uuids.count + 1)
        uuids[match.lowercased()] = standIn
        return standIn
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
        // Any way of writing a MAC address has its 12 hexadecimal digits: most texts have fewer, and nothing to look for.
        guard string.utf8.lazy.filter(Self.isHexDigit).count >= 12 else { return string }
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

    // MARK: - User agents

    private mutating func userAgent(_ agent: String) -> String {
        if let known = userAgents[agent] { return known }
        let standIn = "Agent \(userAgents.count + 1)"
        userAgents[agent] = standIn
        return standIn
    }
}
