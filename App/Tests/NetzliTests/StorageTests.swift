import DemoRouter
import Foundation
import InternetBoxKit
import LiveMetrics
import Security
import Testing

@testable import Netzli

/// 07 › P1.1: what the app keeps, behind `Storage` (02 › The app, *Security and privacy*).
@MainActor
@Suite("Storage")
struct StorageTests {
    @Test("Router profiles are kept; a file of another version is thrown away")
    func profiles() throws {
        let test = TestStorage()
        defer { test.remove() }
        let storage = test.storage
        #expect(storage.loadProfiles().profiles.isEmpty)

        var profile = RouterProfile(
            serialNumber: "SN0000000001", name: "Home", address: try RouterAddress("192.168.1.1"))
        profile.model = "IB4-00"
        profile.thisDeviceMAC = "02:00:00:00:00:07"
        profile.seenDevices = ["02:00:00:00:00:01": Date(timeIntervalSince1970: 1_800_000_000.123)]
        profile.pin = CertificatePin(publicKeySHA256: "c2hhMjU2")
        storage.saveProfiles(ProfilesFile(activeSerial: profile.serialNumber, profiles: [profile]))

        let loaded = storage.loadProfiles()
        #expect(loaded.activeSerial == "SN0000000001")
        #expect(loaded.profiles == [profile], "dates keep their full precision")

        let url = storage.directory.appending(path: "routers.json")
        let text = try String(contentsOf: url, encoding: .utf8)
        try text.replacingOccurrences(of: "\"version\":1", with: "\"version\":99").write(
            to: url, atomically: true, encoding: .utf8)
        #expect(storage.loadProfiles().profiles.isEmpty)
    }

    @Test("A snapshot is kept without the Wi-Fi passwords, and without the VPN devices' keys")
    func snapshot() async throws {
        let test = TestStorage()
        defer { test.remove() }
        let storage = test.storage
        let box = InternetBox(connection: try DemoRouter.household())
        let wifi = try await box.wifi.summary()
        #expect(wifi.networks.contains { $0.password != nil })
        let clients = WireGuardClient.list(in: try await box.wireguard.clients().body)
        #expect(clients.contains { $0.publicKey != nil })

        var snapshot = Snapshot(serialNumber: "SN0000000001")
        snapshot.wifi = Cached(value: wifi, updated: .now)
        snapshot.devices = Cached(value: try await box.devices.summary(), updated: .now)
        snapshot.vpnClients = Cached(value: clients, updated: .now)
        storage.saveSnapshot(snapshot)

        let loaded = try #require(storage.loadSnapshot(serialNumber: "SN0000000001"))
        #expect(loaded.devices?.value == snapshot.devices?.value)
        #expect(loaded.wifi?.value.networks.map(\.ssid) == wifi.networks.map(\.ssid))
        #expect(loaded.wifi?.value.networks.allSatisfy { $0.password == nil } == true)
        #expect(loaded.vpnClients?.value.map(\.alias) == clients.map(\.alias))
        #expect(loaded.vpnClients?.value.allSatisfy { $0.publicKey == nil } == true)
        let file = try String(
            contentsOf: storage.directory.appending(path: "snapshot-SN0000000001.json"), encoding: .utf8)
        #expect(!file.contains("Sonnenblume-42"))
        #expect(!file.contains("publicKey"))

        #expect(storage.loadSnapshot(serialNumber: "SN0000000002") == nil)
        storage.deleteSnapshot(serialNumber: "SN0000000001")
        #expect(storage.loadSnapshot(serialNumber: "SN0000000001") == nil)
    }

    @Test("Passwords are in the Keychain, one for each router")
    func passwords() throws {
        let test = TestStorage()
        defer { test.remove() }
        let storage = test.storage
        #expect(storage.password(serialNumber: "SN1") == nil)
        try storage.setPassword("first", serialNumber: "SN1")
        try storage.setPassword("other", serialNumber: "SN2")
        try storage.setPassword("second", serialNumber: "SN1")
        #expect(storage.password(serialNumber: "SN1") == "second")
        #expect(storage.password(serialNumber: "SN2") == "other")
        storage.deletePassword(serialNumber: "SN1")
        #expect(storage.password(serialNumber: "SN1") == nil)
        #expect(storage.password(serialNumber: "SN2") == "other")
    }

    @Test("Settings are off, and Live's pace Normal, until changed; -reset deletes everything")
    func settingsAndReset() throws {
        let test = TestStorage()
        defer { test.remove() }
        let storage = test.storage
        #expect(!storage.advancedMode && !storage.appLock && !storage.demo && !storage.vpnTipShown)
        #expect(storage.livePace == .normal)
        storage.advancedMode = true
        storage.appLock = true
        storage.demo = true
        storage.vpnTipShown = true
        storage.livePace = .gentle
        try storage.setPassword("secret", serialNumber: "SN1")
        storage.saveProfiles(
            ProfilesFile(profiles: [RouterProfile(serialNumber: "SN1", name: "Home", address: .standard)]))
        storage.saveSnapshot(Snapshot(serialNumber: "SN1"))

        let again = Storage(directory: storage.directory, defaults: storage.defaults, keychain: storage.keychain)
        #expect(again.advancedMode && again.appLock && again.demo && again.vpnTipShown)
        #expect(again.livePace == .gentle)

        storage.reset()
        #expect(!storage.advancedMode && !storage.appLock && !storage.demo && !storage.vpnTipShown)
        #expect(storage.livePace == .normal)
        #expect(storage.password(serialNumber: "SN1") == nil)
        #expect(storage.loadProfiles().profiles.isEmpty)
        #expect(storage.loadSnapshot(serialNumber: "SN1") == nil)
    }

    @Test("A serial number in a file name has only letters, digits, - and _")
    func fileName() {
        #expect(Storage.fileName("SN-0000_01") == "SN-0000_01")
        #expect(Storage.fileName("../a b/c") == "___a_b_c")
    }

    @Test("VPN configurations are kept in the Keychain, for each router and VPN device, and go with the router")
    func vpnConfigurations() throws {
        let test = TestStorage()
        defer { test.remove() }
        let storage = test.storage
        let serial = "SN0000000001"
        #expect(storage.vpnPublicKeys(serialNumber: serial).isEmpty)
        try storage.setVPNConfiguration("[Interface] A", publicKey: "key-a", name: "Anna-iPhone", serialNumber: serial)
        try storage.setVPNConfiguration("[Interface] T", publicKey: "key-t", name: "Thomas", serialNumber: serial)
        try storage.setVPNConfiguration(
            "[Interface] other", publicKey: "key-o", name: "Anna-iPhone", serialNumber: "SN0000000002")
        try storage.setPassword("secret", serialNumber: serial)
        #expect(storage.vpnPublicKeys(serialNumber: serial) == ["Anna-iPhone": "key-a", "Thomas": "key-t"])
        #expect(storage.vpnConfiguration("Anna-iPhone", serialNumber: serial) == "[Interface] A")
        #expect(storage.vpnConfiguration("Anna-iPhone", serialNumber: "SN0000000002") == "[Interface] other")
        #expect(storage.password(serialNumber: serial) == "secret", "the password is another item")

        // On this iPhone only, and only while it's unlocked; the password also after the first unlock.
        let vpn = try #require(Self.attributes(storage.keychain, .vpnConfiguration, account: "\(serial)/Anna-iPhone"))
        #expect(vpn[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        #expect(vpn[kSecAttrSynchronizable as String] as? Bool != true)
        let password = try #require(Self.attributes(storage.keychain, .routerPassword, account: serial))
        #expect(
            password[kSecAttrAccessible as String] as? String
                == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)

        try storage.setVPNConfiguration("[Interface] B", publicKey: "key-b", name: "Anna-iPhone", serialNumber: serial)
        #expect(storage.vpnConfiguration("Anna-iPhone", serialNumber: serial) == "[Interface] B", "in its place")
        #expect(storage.vpnPublicKeys(serialNumber: serial)["Anna-iPhone"] == "key-b")
        storage.deleteVPNConfiguration("Thomas", serialNumber: serial)
        #expect(storage.vpnPublicKeys(serialNumber: serial) == ["Anna-iPhone": "key-b"])

        // Removing the router from the app. Nothing answers at this address: the router isn't asked anything.
        let profile = RouterProfile(serialNumber: serial, name: "Home", address: try RouterAddress("127.0.0.1:1"))
        storage.saveProfiles(ProfilesFile(activeSerial: serial, profiles: [profile]))
        let app = AppModel(storage: storage)
        let router = try #require(app.router)
        defer { router.stop() }
        #expect(router.more.vpnConfigurations.publicKeys == ["Anna-iPhone": "key-b"])
        app.remove(serial)
        #expect(storage.vpnPublicKeys(serialNumber: serial).isEmpty)
        let other = storage.vpnPublicKeys(serialNumber: "SN0000000002")
        #expect(other == ["Anna-iPhone": "key-o"], "another router's stay")

        storage.reset()
        #expect(storage.vpnPublicKeys(serialNumber: "SN0000000002").isEmpty)
    }

    /// What the Keychain says about an item, without its secret.
    static func attributes(_ keychain: Keychain, _ kind: Keychain.Kind, account: String) -> [String: Any]? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychain.service(kind),
            kSecAttrAccount as String: account, kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? [String: Any]
    }

    @Test("Speed test results are kept for each router, and go with it")
    func speedTests() throws {
        let test = TestStorage()
        defer { test.remove() }
        let storage = test.storage
        let serial = "SN0000000001"
        let result = SpeedTestResult(
            date: Date(timeIntervalSince1970: 1_800_000_000.5), pingMs: 1.5, downloadMbps: 940, uploadMbps: 910,
            finished: [.download, .upload])
        #expect(storage.loadSpeedTests(serialNumber: serial).isEmpty)
        storage.saveSpeedTests([result], serialNumber: serial)
        #expect(storage.loadSpeedTests(serialNumber: serial) == [result], "dates keep their full precision")
        #expect(storage.loadSpeedTests(serialNumber: "SN0000000002").isEmpty)

        // Nothing answers at this address, and there's no password: the router isn't asked anything.
        let profile = RouterProfile(serialNumber: serial, name: "Home", address: try RouterAddress("127.0.0.1:1"))
        storage.saveProfiles(ProfilesFile(activeSerial: serial, profiles: [profile]))
        let app = AppModel(storage: storage)
        let router = try #require(app.router)
        defer { router.stop() }
        #expect(router.speedTest.results == [result])
        router.speedTest.delete(result)
        #expect(storage.loadSpeedTests(serialNumber: serial).isEmpty)

        storage.saveSpeedTests([result], serialNumber: serial)
        app.remove(serial)
        #expect(storage.loadSpeedTests(serialNumber: serial).isEmpty)
    }
}

/// "New" badges (01 › Devices): devices first seen since the list was last shown.
@Suite("New devices")
struct NewDevicesTests {
    @Test("A router's first list isn't all new; devices seen later are")
    func record() {
        var profile = RouterProfile(serialNumber: "SN1", name: "Home", address: .standard)
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        NewDevices.record(["A", "B"], in: &profile, now: first)
        #expect(profile.seenDevices == ["A": .distantPast, "B": .distantPast])
        #expect(profile.deviceListShown == first)
        #expect(NewDevices.new(in: profile, since: profile.deviceListShown).isEmpty)

        let later = first.addingTimeInterval(3600)
        NewDevices.record(["A", "B", "C"], in: &profile, now: later)
        #expect(profile.seenDevices["C"] == later)
        #expect(NewDevices.new(in: profile, since: first) == ["C"])
        #expect(NewDevices.new(in: profile, since: later).isEmpty, "seen when the list was shown: not new any more")

        NewDevices.record(["C"], in: &profile, now: later.addingTimeInterval(60))
        #expect(profile.seenDevices["C"] == later, "the first time it was seen stays")
    }
}
