import Foundation

/// The router's answers for a problem report (01 › *Reporting a problem*, 02 › Problem reports): a recording made
/// safe to post where everyone can read it.
extension Fixture {
    /// The functions whose answers hold the settings the household made: only their shape goes into a report, and
    /// every `wireguard.*` function's.
    public static let shapeOnly: Set<String> = [
        "dns.user", "dns.user_ipv6", "firewall.dmz", "firewall.port_forwarding", "dhcp.static_leases", "dyndns.hosts",
        "http_service.current_user", "scheduler.complete_schedules", "scheduler.wifi_schedule", "mst.get",
    ]

    public static func isShapeOnly(_ function: String) -> Bool {
        shapeOnly.contains(function) || function.hasPrefix("wireguard.")
    }

    static let removed = "<removed>"
    /// For a date and time: when something happened can tell when someone was home.
    static let someTime = "2000-01-01T00:00:00Z"

    /// The recording made safe to post, in this order:
    ///
    /// 1. Secrets hidden (`Secrets.hide`), and personal data replaced, as for the fixtures (`Anonymizer`).
    /// 2. Private IPv4 addresses replaced too, each by one of `192.0.2.0/24`, the same one everywhere.
    /// 3. When things happened, and traffic: dates and times become 2000-01-01, and counts of bytes and packets,
    ///    connection times and devices' data used 0.
    /// 4. The answers of the functions with the household's own settings (`shapeOnly`) reduced to their shape: each
    ///    value one of its type (`"…"`, `0`, `false`), and the keys of lists by name, e.g. rules by their names, as
    ///    `key1`, `key2`… They're marked `"source": "shape"`.
    /// 5. Last, anything still in it that looks personal becomes `"<removed>"`: a MAC address, an IPv4 address
    ///    outside the stand-ins' ranges, an IPv6 address outside `2001:db8::/32`, an e-mail address, a UUID, or any
    ///    value the `Anonymizer` replaced, e.g. the serial number or a device's name, as a whole word, except in the
    ///    router's words for kinds of devices (`Anonymizer.keepTextKeys`), which it leaves too.
    public func forReport() -> Fixture {
        var anonymizer = Anonymizer()
        var safe = anonymized(with: &anonymizer)
        var addresses = PrivateAddresses()
        let leftovers = Leftovers(originals: anonymizer.replacedValues)
        safe.entries = safe.entries.compactMap { entry in
            var json = addresses.replace(in: entry.json)
            if var object = json.objectValue {
                object["answer"] = object["answer"].map { Self.withoutActivity($0, key: nil, inUsage: false) }
                if Self.isShapeOnly(entry.function) {
                    object["answer"] = object["answer"].map { Self.shape($0) }
                    if let error = entry.error {
                        object["error"] =
                            Failure(
                                httpStatus: error.httpStatus,
                                reasons: error.reasons.map { RouterReason(code: $0.code, description: "…") }
                            ).json
                    }
                    object["source"] = "shape"
                }
                json = .object(object)
            }
            var cleaned = leftovers.remove(from: json, key: nil)
            // Ours, not the router's: they stay as they are.
            if var object = cleaned.objectValue {
                object["function"] = .string(entry.function)
                if let source = json["source"] { object["source"] = source }
                cleaned = .object(object)
            }
            return try? Entry(json: cleaned)
        }
        return safe
    }

    // MARK: - Private addresses

    /// Private IPv4 addresses and their stand-ins, in `192.0.2.0/24`.
    struct PrivateAddresses {
        private var standIns: [String: String] = [:]

        /// 10/8, 172.16/12, 192.168/16, 169.254/16 and 100.64/10: the Anonymizer keeps them, as they're the same
        /// in many homes, but a report has none.
        static func isPrivate(_ text: String) -> Bool {
            guard Anonymizer.isPublicIPv4(text) == false else { return false }
            let octets = text.split(separator: ".").compactMap { UInt8($0) }
            guard octets.count == 4 else { return false }
            let (a, b) = (octets[0], octets[1])
            return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
                || (a == 169 && b == 254) || (a == 100 && (64...127).contains(b))
        }

        mutating func replace(in value: JSONValue, key: String? = nil) -> JSONValue {
            switch value {
            case .object(let object):
                var result: [String: JSONValue] = [:]
                for key in Anonymizer.sortedKeys(object) {
                    result[text(key, key: nil)] = replace(in: object[key]!, key: key)
                }
                return .object(result)
            case .array(let array):
                return .array(array.map { replace(in: $0, key: key) })
            case .string(let string):
                return .string(text(string, key: key))
            default:
                return value
            }
        }

        private mutating func text(_ string: String, key: String?) -> String {
            guard !(key?.hasSuffix("Version") ?? false) else { return string }
            let matches = Anonymizer.ipv4Pattern.matches(in: string, range: NSRange(string.startIndex..., in: string))
            guard !matches.isEmpty else { return string }
            var result = ""
            var last = string.startIndex
            for match in matches {
                guard let range = Range(match.range, in: string) else { continue }
                result += string[last..<range.lowerBound]
                let address = String(string[range])
                result += Self.isPrivate(address) ? standIn(for: address) : address
                last = range.upperBound
            }
            return result + string[last...]
        }

        private mutating func standIn(for address: String) -> String {
            if let known = standIns[address] { return known }
            let standIn = "192.0.2.\(standIns.count % 254 + 1)"
            standIns[address] = standIn
            return standIn
        }
    }

    // MARK: - Activity

    /// Counts of traffic and connection times, by key: what a household did, and when.
    static func isActivity(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return lowered.contains("bytes") || lowered.contains("packets") || lowered.hasSuffix("connectionduration")
            || lowered == "inactive"
    }

    /// Dates and times as 2000-01-01, and traffic and connection times as 0; and devices' data used (`Bandwidth`, 04 ›
    /// Sources, S13). The router's "never", 0001-01-01, stays.
    static func withoutActivity(_ value: JSONValue, key: String?, inUsage: Bool) -> JSONValue {
        switch value {
        case .object(let object):
            return .object(
                object.reduce(into: [:]) { result, item in
                    result[item.key] = withoutActivity(
                        item.value, key: item.key, inUsage: inUsage || item.key == "Bandwidth")
                })
        case .array(let array):
            return .array(array.map { withoutActivity($0, key: key, inUsage: inUsage) })
        case .string(let string):
            return isDateTime(string) && !string.hasPrefix("0001-") ? .string(someTime) : value
        case .int, .double:
            return inUsage || key.map(isActivity) == true ? .int(0) : value
        default:
            return value
        }
    }

    /// e.g. "2026-12-29T08:39:48Z".
    static func isDateTime(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars.prefix(16))
        guard scalars.count == 16 else { return false }
        let digits = [0, 1, 2, 3, 5, 6, 8, 9, 11, 12, 14, 15]
        return digits.allSatisfy { ("0"..."9").contains(scalars[$0]) } && scalars[4] == "-" && scalars[7] == "-"
            && scalars[10] == "T" && scalars[13] == ":"
    }

    // MARK: - Shape

    /// Keys that are the answer's frame, kept even where the keys around them are names.
    static let frameKeys: Set<String> = ["status", "data", "errors", "result", "scheduleInfo", "parameters"]

    /// The value's shape: each value one of its type, and keys that may be names replaced.
    static func shape(_ value: JSONValue) -> JSONValue {
        switch value {
        case .object(let object):
            // A list by name, e.g. rules or clients by their names: every value is an object or a list.
            let isList = object.values.allSatisfy { $0.objectValue != nil || $0.arrayValue != nil }
            var result: [String: JSONValue] = [:]
            var number = 0
            for key in Anonymizer.sortedKeys(object) {
                var newKey = key
                if !frameKeys.contains(key) && (isList || !isFieldName(key)) {
                    number += 1
                    newKey = "key\(number)"
                }
                result[newKey] = shape(object[key]!)
            }
            return .object(result)
        case .array(let array):
            return .array(array.map(shape))
        case .string: return "…"
        case .int, .double: return 0
        case .bool: return false
        case .null: return .null
        }
    }

    /// A field's name as the router writes them, e.g. "ExternalPort" or "enable": letters and digits, up to 40.
    static func isFieldName(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first, key.unicodeScalars.count <= 40 else { return false }
        return Anonymizer.isLetterOrDigit(first) && !("0"..."9").contains(first)
            && key.unicodeScalars.allSatisfy(Anonymizer.isLetterOrDigit)
    }

    // MARK: - The last check

    /// What still looks personal after the rest: it becomes "<removed>", or a key "<removed 1>".
    struct Leftovers {
        /// The values the Anonymizer replaced, of 3 characters or more, as whole words in a text, in any case: a
        /// device called "Max" doesn't take MaxBitRate with it.
        let originals: NSRegularExpression?

        init(originals: Set<String>) {
            let words = originals.filter { $0.count >= 3 }.sorted {
                $0.count != $1.count ? $0.count > $1.count : $0 < $1
            }
            let alternatives = words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            self.originals =
                words.isEmpty
                ? nil
                : try? NSRegularExpression(
                    pattern: "(?<![\\p{L}\\p{N}])(?:\(alternatives))(?![\\p{L}\\p{N}])", options: .caseInsensitive)
        }

        func remove(from value: JSONValue, key: String?) -> JSONValue {
            switch value {
            case .object(let object):
                var result: [String: JSONValue] = [:]
                var number = 0
                for key in Anonymizer.sortedKeys(object) {
                    var newKey = key
                    if isPersonal(key, key: nil) {
                        number += 1
                        newKey = "\(removed) \(number)"
                    }
                    result[newKey] = remove(from: object[key]!, key: key)
                }
                return .object(result)
            case .array(let array):
                return .array(array.map { remove(from: $0, key: key) })
            case .string(let string):
                return isPersonal(string, key: key) ? .string(removed) : value
            default:
                return value
            }
        }

        func isPersonal(_ text: String, key: String?) -> Bool {
            guard !text.isEmpty, text != Secrets.hidden, text != removed else { return false }
            // Not in the router's words for kinds of devices, as the Anonymizer leaves them: "iPhone" as a name and a type.
            if let originals, !(key.map(Anonymizer.keepTextKeys.contains) ?? false),
                originals.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
            {
                return true
            }
            let found = { (pattern: NSRegularExpression) in Anonymizer.matches(of: pattern, in: text) }
            if found(Anonymizer.macPattern).contains(where: { !Self.isStandInMAC($0) }) { return true }
            if !(key?.hasSuffix("Version") ?? false),
                found(Anonymizer.ipv4Pattern).contains(where: { !Self.isSafeIPv4($0) })
            {
                return true
            }
            if found(Anonymizer.ipv6Pattern).contains(where: { !Self.isSafeIPv6($0) }) { return true }
            if found(Anonymizer.emailPattern).contains(where: { !$0.lowercased().hasSuffix("@example.com") }) {
                return true
            }
            return found(Anonymizer.uuidPattern).contains { !$0.hasPrefix("00000000-0000-0000-0000-") }
        }

        /// 02:00:00:00:…, the Anonymizer's; and 00:00:00:00:00:00 and FF:FF:FF:FF:FF:FF.
        static func isStandInMAC(_ mac: String) -> Bool {
            let normalized = mac.uppercased().replacingOccurrences(of: "-", with: ":")
            return normalized.hasPrefix("02:00:00:00:") || normalized == "00:00:00:00:00:00"
                || normalized == "FF:FF:FF:FF:FF:FF"
        }

        /// The stand-ins' ranges (192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24), 0.0.0.0, loopback, multicast, and
        /// masks; and what isn't an address.
        static func isSafeIPv4(_ text: String) -> Bool {
            guard Anonymizer.isPublicIPv4(text) != nil else { return true }
            let octets = text.split(separator: ".").compactMap { UInt8($0) }
            let (a, b, c) = (octets[0], octets[1], octets[2])
            return (a == 192 && b == 0 && c == 2) || (a == 198 && b == 51 && c == 100)
                || (a == 203 && b == 0 && c == 113)
                || text == "0.0.0.0" || a == 127 || a >= 224
        }

        /// `2001:db8::/32`, the Anonymizer's `fd00::1` and `fe80::1`, `::`, `::1` and multicast; and what isn't an
        /// address.
        static func isSafeIPv6(_ text: String) -> Bool {
            var address = in6_addr()
            guard inet_pton(AF_INET6, text, &address) == 1 else { return true }
            let bytes = withUnsafeBytes(of: &address) { Array($0) }
            if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8 { return true }
            if bytes[0] == 0xFF { return true }
            let isStandIn = bytes[2..<14].allSatisfy { $0 == 0 }
            switch (bytes[0], bytes[1]) {
            case (0xFD, 0x00), (0xFE, 0x80): return isStandIn
            case (0x00, 0x00): return isStandIn && bytes[14] == 0 && bytes[15] <= 1
            default: return false
            }
        }
    }
}
