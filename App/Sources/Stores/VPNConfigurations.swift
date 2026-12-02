import Foundation
import InternetBoxKit
import os

/// The configurations of the VPN devices that this iPhone added (07 › P3.8, 01 › More, *Remote access*). The router
/// doesn't keep a VPN device's private key, so the app keeps the configuration it got, to show it again on the
/// device's screen. In the Keychain, for one router (`Storage`); in memory in the demo, as long as its router, and for
/// a router store without the app, e.g. in tests.
@MainActor
@Observable
final class VPNConfigurations {
    private static let logger = Logger(subsystem: "netzli", category: "vpn")

    /// The VPN devices with a configuration here, by name, with its public key, or "" without one. While the
    /// configuration works, that's the device's `WireGuardClient.publicKey`. Not secret.
    private(set) var publicKeys: [String: String] = [:]
    /// Counts the configurations kept, so a read knows which ones were kept after it started (`prune`).
    @ObservationIgnored private(set) var keptCount = 0

    @ObservationIgnored private let storage: Storage?
    @ObservationIgnored private let serialNumber: String
    /// The configurations, without storage.
    @ObservationIgnored private var memory: [String: String] = [:]
    /// When each configuration was kept, as `keptCount` then. Those kept before the app started have none.
    @ObservationIgnored private var keptAt: [String: Int] = [:]

    /// - Parameter storage: where the configurations are kept; nil keeps them in memory.
    init(storage: Storage?, serialNumber: String) {
        self.storage = storage
        self.serialNumber = serialNumber
        reload()
    }

    func has(_ name: String) -> Bool {
        publicKeys[name] != nil
    }

    /// Reads which configurations the Keychain has, e.g. when *Remote access* opens: it can't while the iPhone is
    /// locked.
    func reload() {
        guard let storage else { return }
        publicKeys = storage.vpnPublicKeys(serialNumber: serialNumber)
    }

    /// The configuration, a secret: only for the screen that shows it, after Face ID or the passcode.
    func configuration(of name: String) -> String? {
        guard let storage else { return memory[name] }
        return storage.vpnConfiguration(name, serialNumber: serialNumber)
    }

    /// Keeps a new VPN device's configuration, in place of one with the same name. False if the Keychain refused: the
    /// configuration then shows only once.
    @discardableResult
    func keep(_ configuration: String, for name: String) -> Bool {
        let publicKey = InternetBox.WireGuard.publicKey(ofConfiguration: configuration) ?? ""
        if let storage {
            do {
                try storage.setVPNConfiguration(
                    configuration, publicKey: publicKey, name: name, serialNumber: serialNumber)
            } catch {
                Self.logger.error("Couldn't keep a VPN configuration: \(error, privacy: .public)")
                return false
            }
        } else {
            memory[name] = configuration
        }
        keptCount += 1
        keptAt[name] = keptCount
        publicKeys[name] = publicKey
        return true
    }

    func delete(_ name: String) {
        storage?.deleteVPNConfiguration(name, serialNumber: serialNumber)
        memory[name] = nil
        keptAt[name] = nil
        publicKeys[name] = nil
    }

    /// After a read of the router's VPN devices, deletes the configurations that no longer work: those of devices that
    /// are gone, e.g. deleted in the web interface, and those whose key the router no longer has, e.g. after the web
    /// interface deleted the device and added it again (08, *Decided during implementation*). Only those kept before
    /// the read started: a device added meanwhile may not be in it.
    ///
    /// - Parameters:
    ///   - clients: the router's VPN devices, as it answered just now.
    ///   - count: `keptCount` when the read started.
    func prune(keeping clients: [WireGuardClient], keptBefore count: Int) {
        let onRouter = Dictionary(clients.map { ($0.alias, $0) }, uniquingKeysWith: { first, _ in first })
        let stale = publicKeys.filter { name, key in
            guard (keptAt[name] ?? 0) <= count else { return false }
            guard let client = onRouter[name] else { return true }
            // Without a key on either side, there's nothing to compare.
            guard let routerKey = client.publicKey, !key.isEmpty else { return false }
            return routerKey != key
        }
        for name in stale.keys { delete(name) }
    }
}
