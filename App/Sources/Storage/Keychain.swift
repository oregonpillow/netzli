import Foundation
import Security

/// What the app keeps in the Keychain (02 › Security and privacy): generic passwords on this iPhone only, so they don't
/// move to another iPhone or to iCloud. Each kind has a service of its own, e.g. `netzli.router`.
struct Keychain: Sendable {
    enum Kind: CaseIterable, Sendable {
        /// A router's password, by serial number: readable after the first unlock, so actions and background refresh
        /// can log in while the iPhone is locked (06).
        case routerPassword
        /// A VPN device's configuration, by "<serial number>/<name>" (07 › P3.8): readable only while the iPhone is
        /// unlocked. Its comment is its public key, which isn't secret.
        case vpnConfiguration

        var service: String {
            switch self {
            case .routerPassword: "router"
            case .vpnConfiguration: "vpn"
            }
        }

        var accessible: CFString {
            switch self {
            case .routerPassword: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            case .vpnConfiguration: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            }
        }
    }

    /// The start of the services' names: tests and previews have their own.
    var prefix = "netzli"

    func service(_ kind: Kind) -> String {
        "\(prefix).\(kind.service)"
    }

    /// The secret, or nil if there's none, or it can't be read now, e.g. while the iPhone is locked.
    func string(_ kind: Kind, for account: String) -> String? {
        var query = baseQuery(kind, account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Keeps a secret, in place of the one there was.
    ///
    /// - Parameter comment: what isn't secret, e.g. a VPN configuration's public key. nil: unchanged.
    func set(_ string: String, comment: String? = nil, as kind: Kind, for account: String) throws {
        var update: [String: Any] = [
            kSecValueData as String: Data(string.utf8),
            kSecAttrAccessible as String: kind.accessible,
        ]
        if let comment { update[kSecAttrComment as String] = comment }
        var status = SecItemUpdate(baseQuery(kind, account) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery(kind, account)
            add.merge(update) { $1 }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func delete(_ kind: Kind, for account: String) {
        SecItemDelete(baseQuery(kind, account) as CFDictionary)
    }

    /// The accounts with a secret of this kind, and their comments: without reading the secrets. Empty if they can't
    /// be read now, e.g. VPN configurations while the iPhone is locked.
    func accounts(_ kind: Kind) -> [String: String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(kind),
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let items = result as? [[String: Any]]
        else { return [:] }
        var accounts: [String: String] = [:]
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String else { continue }
            accounts[account] = item[kSecAttrComment as String] as? String ?? ""
        }
        return accounts
    }

    /// Deletes every secret of every kind: for UI tests that start afresh (`-reset`).
    func deleteAll() {
        for kind in Kind.allCases {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service(kind),
            ]
            SecItemDelete(query as CFDictionary)
        }
    }

    private func baseQuery(_ kind: Kind, _ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(kind),
            kSecAttrAccount as String: account,
        ]
    }
}

struct KeychainError: Error, CustomStringConvertible {
    var status: OSStatus

    var description: String {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
        return "Keychain error \(status): \(message)"
    }
}
