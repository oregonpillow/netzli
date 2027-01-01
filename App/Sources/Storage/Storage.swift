import Foundation
import InternetBoxKit
import LiveMetrics
import os

/// Everything the app keeps (02 › The app): the router profiles, and a snapshot and the speed test results for each
/// router as JSON files in Application Support, the passwords and VPN configurations in the Keychain, and the settings
/// in UserDefaults. One type, so moving the data, e.g. into an App Group, is one change.
@MainActor
final class Storage {
    private static let logger = Logger(subsystem: "netzli", category: "storage")

    let directory: URL
    let defaults: UserDefaults
    let keychain: Keychain

    init(
        directory: URL = Storage.defaultDirectory, defaults: UserDefaults = .standard, keychain: Keychain = Keychain()
    ) {
        self.directory = directory
        self.defaults = defaults
        self.keychain = keychain
    }

    nonisolated static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Netzli", directoryHint: .isDirectory)
    }

    /// Deletes everything: profiles, snapshots, passwords, VPN configurations and settings. For UI tests that start
    /// afresh (`-reset`).
    func reset() {
        try? FileManager.default.removeItem(at: directory)
        keychain.deleteAll()
        for key in Key.allCases { defaults.removeObject(forKey: key.rawValue) }
    }

    // MARK: - Router profiles

    private var profilesURL: URL { directory.appending(path: "routers.json") }

    func loadProfiles() -> ProfilesFile {
        guard let file: ProfilesFile = read(profilesURL), file.version == ProfilesFile.currentVersion else {
            return ProfilesFile()
        }
        return file
    }

    func saveProfiles(_ file: ProfilesFile) {
        write(file, to: profilesURL)
    }

    // MARK: - Snapshots

    private func snapshotURL(_ serialNumber: String) -> URL {
        directory.appending(path: "snapshot-\(Self.fileName(serialNumber)).json")
    }

    /// The router's snapshot, or nil if there's none or it has another version.
    func loadSnapshot(serialNumber: String) -> Snapshot? {
        guard let snapshot: Snapshot = read(snapshotURL(serialNumber)), snapshot.version == Snapshot.currentVersion,
            snapshot.serialNumber == serialNumber
        else { return nil }
        return snapshot
    }

    /// Writes the snapshot, without secrets.
    func saveSnapshot(_ snapshot: Snapshot) {
        write(snapshot.withoutSecrets, to: snapshotURL(snapshot.serialNumber))
    }

    func deleteSnapshot(serialNumber: String) {
        try? FileManager.default.removeItem(at: snapshotURL(serialNumber))
    }

    // MARK: - Speed test results

    private func speedTestsURL(_ serialNumber: String) -> URL {
        directory.appending(path: "speedtests-\(Self.fileName(serialNumber)).json")
    }

    /// The router's speed test results, the newest first (01 › More, *Speed test*).
    func loadSpeedTests(serialNumber: String) -> [SpeedTestResult] {
        read(speedTestsURL(serialNumber)) ?? []
    }

    func saveSpeedTests(_ results: [SpeedTestResult], serialNumber: String) {
        write(results, to: speedTestsURL(serialNumber))
    }

    func deleteSpeedTests(serialNumber: String) {
        try? FileManager.default.removeItem(at: speedTestsURL(serialNumber))
    }

    // MARK: - Problem reports

    /// What went wrong lately, and Netzli's crashes (02 › Problem reports): without personal data.
    var problemsURL: URL { directory.appending(path: "problems.json") }
    var crashesURL: URL { directory.appending(path: "crashes.json") }

    // MARK: - Passwords

    func password(serialNumber: String) -> String? {
        keychain.string(.routerPassword, for: serialNumber)
    }

    func setPassword(_ password: String, serialNumber: String) throws {
        try keychain.set(password, as: .routerPassword, for: serialNumber)
    }

    func deletePassword(serialNumber: String) {
        keychain.delete(.routerPassword, for: serialNumber)
    }

    // MARK: - VPN configurations

    /// The router's VPN devices whose configuration this iPhone kept when it added them (07 › P3.8), with their public
    /// keys: without reading the configurations. Empty while the iPhone is locked.
    func vpnPublicKeys(serialNumber: String) -> [String: String] {
        let start = Self.vpnAccount(serialNumber, name: "")
        var keys: [String: String] = [:]
        for (account, key) in keychain.accounts(.vpnConfiguration) where account.hasPrefix(start) {
            keys[String(account.dropFirst(start.count))] = key
        }
        return keys
    }

    /// A VPN device's configuration: a secret, shown only after Face ID or the passcode (01 › *Secrets*).
    func vpnConfiguration(_ name: String, serialNumber: String) -> String? {
        keychain.string(.vpnConfiguration, for: Self.vpnAccount(serialNumber, name: name))
    }

    func setVPNConfiguration(_ configuration: String, publicKey: String, name: String, serialNumber: String) throws {
        try keychain.set(
            configuration, comment: publicKey, as: .vpnConfiguration, for: Self.vpnAccount(serialNumber, name: name))
    }

    func deleteVPNConfiguration(_ name: String, serialNumber: String) {
        keychain.delete(.vpnConfiguration, for: Self.vpnAccount(serialNumber, name: name))
    }

    /// Deletes every VPN configuration of the router, e.g. when it's removed from the app.
    func deleteVPNConfigurations(serialNumber: String) {
        for name in vpnPublicKeys(serialNumber: serialNumber).keys {
            deleteVPNConfiguration(name, serialNumber: serialNumber)
        }
    }

    /// "SN0000000001/Anna-iPhone": a VPN device's name has no "/" (`InternetBox.WireGuard.isClientName`).
    nonisolated static func vpnAccount(_ serialNumber: String, name: String) -> String {
        "\(serialNumber)/\(name)"
    }

    // MARK: - Settings

    enum Key: String, CaseIterable {
        case advancedMode = "advancedMode"
        case appLock = "appLock"
        case demo = "demo"
        case vpnTipShown = "vpnTipShown"
        case livePace = "livePace"
        case alerts = "alerts"
        case backgroundChecks = "backgroundChecks"
    }

    /// Advanced mode (01 › Settings): off by default.
    var advancedMode: Bool {
        get { defaults.bool(forKey: Key.advancedMode.rawValue) }
        set { defaults.set(newValue, forKey: Key.advancedMode.rawValue) }
    }

    /// App lock: Face ID or the passcode when the app opens. Off by default.
    var appLock: Bool {
        get { defaults.bool(forKey: Key.appLock.rawValue) }
        set { defaults.set(newValue, forKey: Key.appLock.rawValue) }
    }

    /// Whether the app is in demo mode: it stays there until the user leaves it.
    var demo: Bool {
        get { defaults.bool(forKey: Key.demo.rawValue) }
        set { defaults.set(newValue, forKey: Key.demo.rawValue) }
    }

    /// Whether Home showed its one-time tip about the VPN (01 › Onboarding).
    var vpnTipShown: Bool {
        get { defaults.bool(forKey: Key.vpnTipShown.rawValue) }
        set { defaults.set(newValue, forKey: Key.vpnTipShown.rawValue) }
    }

    /// How often Live reads (01 › Settings, *Live updates*): Normal by default.
    var livePace: LivePace {
        get { defaults.string(forKey: Key.livePace.rawValue).flatMap(LivePace.init(rawValue:)) ?? .normal }
        set { defaults.set(newValue.rawValue, forKey: Key.livePace.rawValue) }
    }

    /// The alerts that are on (06 › Alerts): none by default.
    var alerts: Set<AlertKind> {
        get { Set((defaults.stringArray(forKey: Key.alerts.rawValue) ?? []).compactMap(AlertKind.init(rawValue:))) }
        set { defaults.set(newValue.map(\.rawValue).sorted(), forKey: Key.alerts.rawValue) }
    }

    /// When background refresh ran lately (06 › Alerts): times and whether it reached the router, nothing else.
    var backgroundChecks: [BackgroundRefresh.Check] {
        get {
            defaults.data(forKey: Key.backgroundChecks.rawValue)
                .flatMap { try? JSONDecoder().decode([BackgroundRefresh.Check].self, from: $0) } ?? []
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.backgroundChecks.rawValue) }
    }

    // MARK: - Files

    /// A serial number as part of a file name: letters, digits, "-" and "_" only.
    nonisolated static func fileName(_ serialNumber: String) -> String {
        String(serialNumber.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" })
    }

    private func read<Value: Decodable>(_ url: URL) -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder.storage.decode(Value.self, from: data)
        } catch {
            Self.logger.notice("Ignoring \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            return nil
        }
    }

    private func write(_ value: some Encodable, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder.storage.encode(value)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Self.logger.error("Couldn't write \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
        }
    }
}

extension JSONEncoder {
    /// Dates keep their full precision: "New" badges compare them.
    static var storage: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var storage: JSONDecoder { JSONDecoder() }
}
