import Foundation

/// Hides secrets in JSON before it's shown or logged: a port of pyinternetbox's `hide_secrets` (02 › Security and
/// privacy).
public enum Secrets {
    public static let hidden = "<hidden>"

    /// The endings of secrets' keys, e.g. KeyPassPhrase, RadiusSecret, IPsecPreSharedKey, authPassword or SelfPIN.
    static let secretKeyEndings = [
        "password", "passphrase", "secret", "presharedkey", "psk", "privatekey", "wepkey", "r0khkey", "pin", "puk",
        "token",
    ]

    /// A copy with passwords, keys and other secrets replaced by "<hidden>". Secrets are recognised by their key.
    /// Empty values stay, so it's still visible that none is set, and so do Booleans such as UseSyncToken. A function
    /// whose whole result is a secret is labelled in the catalog instead (`CatalogFunction.secretResult`).
    public static func hide(_ value: JSONValue) -> JSONValue {
        switch value {
        case .object(let object):
            .object(
                Dictionary(
                    uniqueKeysWithValues: object.map { key, value in
                        (key, isSecret(key: key, value: value) ? .string(hidden) : hide(value))
                    }))
        case .array(let array):
            .array(array.map(hide))
        default:
            value
        }
    }

    /// Whether `key` names a secret, e.g. "KeyPassPhrase". Keys with spaces or dashes are text, not secrets' keys.
    public static func isSecretKey(_ key: String) -> Bool {
        guard key.unicodeScalars.allSatisfy(isWordCharacter) else { return false }
        let lowered = key.lowercased()
        return secretKeyEndings.contains { lowered.hasSuffix($0) }
    }

    static func isSecret(key: String, value: JSONValue) -> Bool {
        guard isSecretKey(key) else { return false }
        switch value {
        case .bool, .null: return false
        case .string(let text): return !text.isEmpty
        case .array(let array): return !array.isEmpty
        case .object(let object): return !object.isEmpty
        default: return true
        }
    }

    private static func isWordCharacter(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }
}
