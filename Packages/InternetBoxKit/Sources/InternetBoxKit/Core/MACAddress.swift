import Foundation

/// MAC addresses in the router's format (helpers.py: normalize_mac).
public enum MACAddress {
    /// The address upper case and colon-separated, e.g. "AA:BB:CC:DD:EE:FF", from any of the common notations:
    /// "aa:bb:cc:dd:ee:ff", "AA-BB-CC-DD-EE-FF", "aabb.ccdd.eeff" and "aabbccddeeff". Throws `invalidInput` for
    /// anything else.
    public static func normalized(_ mac: String) throws -> String {
        let separators = Set(":.-".unicodeScalars)
        let digits = mac.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.filter {
            !separators.contains($0)
        }
        guard digits.count == 12, digits.allSatisfy(\.properties.isASCIIHexDigit) else {
            throw RouterError.invalidInput(
                String(localized: "“\(mac)” isn't a MAC address. Write it like AA:BB:CC:DD:EE:FF.", bundle: .module))
        }
        let characters = Array(String(String.UnicodeScalarView(digits)).uppercased())
        return stride(from: 0, to: 12, by: 2).map { String(characters[$0..<$0 + 2]) }.joined(separator: ":")
    }

    /// Whether `text` is a MAC address in any of those notations.
    public static func isValid(_ text: String) -> Bool {
        (try? normalized(text)) != nil
    }
}
