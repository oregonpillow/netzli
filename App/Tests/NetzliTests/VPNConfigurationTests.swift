import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// The configurations of the VPN devices that this iPhone added (07 › P3.8, 01 › More, *Remote access*).
@MainActor
@Suite("VPN configurations")
struct VPNConfigurationTests {
    /// RFC 7748 § 6.1: Alice's private key and its public key.
    static let privateKey = "dwdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LCo="
    static let publicKey = "hSDwCYkwp1R0i33ctD73Wg2/Og0mOBr066SpjqqbTmo="
    static let configuration =
        "[Interface]\nPrivateKey = \(privateKey)\nAddress = 10.0.1.9/32\n\n"
        + "[Peer]\nPublicKey = AwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwM=\nEndpoint = muellers.example.net:51820\n"

    static func client(_ name: String, key: String?) -> WireGuardClient {
        var json: [String: JSONValue] = ["Alias": .string(name), "Enable": true, "PublicKey": ""]
        if let key { json["PublicKey"] = .string(key) }
        return WireGuardClient(alias: name, json: .object(json))
    }

    @Test(
        "Kept with its public key, shown and deleted: in the Keychain for a router, in memory without storage",
        arguments: [true, false])
    func keep(inKeychain: Bool) throws {
        let test = TestStorage()
        defer { test.remove() }
        let serial = "SN0000000001"
        let configurations = VPNConfigurations(storage: inKeychain ? test.storage : nil, serialNumber: serial)
        #expect(configurations.publicKeys.isEmpty)
        #expect(configurations.keep(Self.configuration, for: "Lena-iPad"))
        #expect(configurations.has("Lena-iPad") && !configurations.has("Anna-iPhone"))
        #expect(configurations.publicKeys == ["Lena-iPad": Self.publicKey])
        #expect(configurations.configuration(of: "Lena-iPad") == Self.configuration)
        #expect(test.storage.vpnPublicKeys(serialNumber: serial).count == (inKeychain ? 1 : 0))
        if inKeychain {
            // As the app finds them when it starts again; another router has its own.
            let again = VPNConfigurations(storage: test.storage, serialNumber: serial)
            #expect(again.publicKeys == configurations.publicKeys)
            #expect(VPNConfigurations(storage: test.storage, serialNumber: "SN0000000002").publicKeys.isEmpty)
        }

        configurations.delete("Lena-iPad")
        #expect(!configurations.has("Lena-iPad"))
        #expect(configurations.configuration(of: "Lena-iPad") == nil)
        #expect(test.storage.vpnPublicKeys(serialNumber: serial).isEmpty)
    }

    @Test("After a read: gone from the router, or with another key, it's deleted; one kept since the read began stays")
    func prune() {
        let configurations = VPNConfigurations(storage: nil, serialNumber: "SN0000000001")
        for name in ["Anna-iPhone", "Thomas-Laptop", "Lena-iPad", "Noah"] {
            configurations.keep(Self.configuration, for: name)
        }
        let readStarted = configurations.keptCount
        configurations.keep(Self.configuration, for: "Max")
        let clients = [
            Self.client("Anna-iPhone", key: Self.publicKey),
            // Deleted in the web interface and added again: its key is another.
            Self.client("Thomas-Laptop", key: "AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE="),
            // No key to compare.
            Self.client("Noah", key: nil),
        ]
        configurations.prune(keeping: clients, keptBefore: readStarted)
        #expect(Set(configurations.publicKeys.keys) == ["Anna-iPhone", "Noah", "Max"])

        configurations.prune(keeping: clients, keptBefore: configurations.keptCount)
        #expect(Set(configurations.publicKeys.keys) == ["Anna-iPhone", "Noah"], "Max isn't on the router")
    }

    @Test("The demo: a VPN device added here keeps its configuration, with the router's key, until it's deleted")
    func addAndDelete() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadRemoteAccess()
        let change = AddVPNDeviceSheet.change(name: "Lena-iPad", endpoint: nil, reachesHome: true)
        let text = try #require(await home.changes.perform(change).result?.status?.stringValue)
        #expect(more.vpnConfigurations.keep(text, for: "Lena-iPad"))
        await more.loadRemoteAccess()
        #expect(more.vpnConfigurations.has("Lena-iPad"), "the router has its key")
        #expect(more.vpnConfigurations.configuration(of: "Lena-iPad") == text)

        let (_, deleted) = await home.perform(DeleteVPNClientButton.change("Lena-iPad"))
        #expect(deleted.result != nil)
        #expect(!more.vpnConfigurations.has("Lena-iPad"), "read back without it")
    }

    @Test("The demo: a configuration whose key the router doesn't have is deleted when the VPN devices are read")
    func otherKey() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        // Anna's iPhone was added in the web interface: the router has another key for it.
        more.vpnConfigurations.keep(Self.configuration, for: "Anna-iPhone")
        await more.loadRemoteAccess()
        #expect(more.vpnClients.value?.contains { $0.alias == "Anna-iPhone" } == true)
        #expect(!more.vpnConfigurations.has("Anna-iPhone"))
    }

    @Test("The demo keeps Thomas's laptop's configuration, in memory, as this iPhone added it; Anna's iPhone has none")
    func demo() async throws {
        let test = TestStorage()
        defer { test.remove() }
        let app = AppModel(storage: test.storage, launch: LaunchOptions(arguments: ["Netzli", "-demo"]))
        try await LiveStoreTests.wait("demo", until: { app.router != nil })
        let router = try #require(app.router)
        defer { router.stop() }
        let configurations = router.more.vpnConfigurations
        #expect(configurations.has("Thomas-Laptop") && !configurations.has("Anna-iPhone"))
        await router.more.loadRemoteAccess()
        #expect(configurations.has("Thomas-Laptop"), "the router has its key")
        let thomas = router.more.vpnClients.value?.first { $0.alias == "Thomas-Laptop" }
        let text = try #require(configurations.configuration(of: "Thomas-Laptop"))
        #expect(InternetBox.WireGuard.publicKey(ofConfiguration: text) == thomas?.publicKey)
        #expect(text.contains("Endpoint = muellers.example.net:51820"))
        #expect(test.storage.vpnPublicKeys(serialNumber: router.profile.serialNumber).isEmpty, "not in the Keychain")
    }
}
