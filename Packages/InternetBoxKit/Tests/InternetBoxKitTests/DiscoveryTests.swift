import Foundation
import Synchronization
import Testing

@testable import InternetBoxKit

@Suite("Discovery")
struct DiscoveryTests {
    static func network(_ address: String, _ netmask: String) -> LocalNetwork {
        LocalNetwork(address: IPv4Address(address)!, netmask: IPv4Address(netmask)!)
    }

    static func hosts(_ addresses: [RouterAddress]) -> [String] { addresses.map(\.host) }

    @Test("IPv4 addresses")
    func ipv4() {
        #expect(IPv4Address("192.168.1.254")?.value == 0xC0A8_01FE)
        #expect(IPv4Address(0xC0A8_01FE).description == "192.168.1.254")
        for text in ["256.1.1.1", "1.2.3", "fe80::1", "", "internetbox.swisscom.ch"] {
            #expect(IPv4Address(text) == nil, "\(text)")
        }
        for text in ["10.0.0.1", "10.255.255.255", "172.16.0.1", "172.31.255.255", "192.168.0.254"] {
            #expect(IPv4Address(text)?.isPrivate == true, "\(text)")
        }
        for text in [
            "9.255.255.255", "11.0.0.1", "172.15.255.255", "172.32.0.0", "192.169.0.1", "100.100.100.100",
            "127.0.0.1", "8.8.8.8",
        ] {
            #expect(IPv4Address(text)?.isPrivate == false, "\(text)")
        }
    }

    @Test("The phone's network")
    func localNetwork() throws {
        let network = Self.network("10.0.5.23", "255.255.0.0")
        #expect(network.prefixLength == 16)
        #expect(network.networkAddress.description == "10.0.0.0")
        #expect(network.broadcastAddress.description == "10.0.255.255")
        #expect(network.contains(IPv4Address("10.0.200.1")!))
        #expect(!network.contains(IPv4Address("10.1.0.1")!))

        let loopback = try #require(LocalNetwork.current(interface: "lo0"))
        #expect(loopback.address.description == "127.0.0.1")
        #expect(loopback.prefixLength == 8)
        #expect(LocalNetwork.current(interface: "nonexistent0") == nil)
    }

    @Test(
        "Addresses to try (02 › Discovery)",
        arguments: [
            // Swisscom's default network, and the tested box's.
            ("192.168.1.37", "255.255.255.0", [String](), ["192.168.1.1", "192.168.1.254"]),
            ("192.168.0.12", "255.255.255.0", ["192.168.0.254"], ["192.168.0.1", "192.168.0.254"]),
            // Not the phone's own address.
            ("192.168.1.1", "255.255.255.0", [], ["192.168.1.254"]),
            // A larger network: its ends, and those of the phone's /24.
            ("10.0.5.23", "255.255.0.0", [], ["10.0.0.1", "10.0.255.254", "10.0.5.1", "10.0.5.254"]),
            ("172.16.4.9", "255.255.252.0", [], ["172.16.4.1", "172.16.7.254", "172.16.4.254"]),
            // A smaller one.
            ("192.168.1.130", "255.255.255.192", [], ["192.168.1.129", "192.168.1.190"]),
            // Private DNS servers too, e.g. the router at another address; not public ones, IPv6 or the loopback.
            (
                "192.168.1.37", "255.255.255.0",
                ["192.168.1.50", "8.8.8.8", "fe80::1", "127.0.0.1", "100.100.100.100"],
                ["192.168.1.1", "192.168.1.254", "192.168.1.50"]
            ),
            // Point to point: no guesses.
            ("192.168.1.37", "255.255.255.255", ["10.0.0.138"], ["10.0.0.138"]),
        ])
    func candidates(address: String, netmask: String, dns: [String], expected: [String]) {
        let network = Self.network(address, netmask)
        #expect(Self.hosts(Discovery.candidates(network: network, dnsServers: dns)) == expected)
    }

    @Test("Without a network, the private DNS servers only")
    func noNetwork() {
        #expect(
            Self.hosts(Discovery.candidates(network: nil, dnsServers: ["192.168.1.1", "1.1.1.1"])) == ["192.168.1.1"])
        #expect(Discovery.candidates(network: nil, dnsServers: []).isEmpty)
    }

    @Test("The DNS servers are IPv4 addresses")
    func dnsServers() {
        for server in Discovery.dnsServers() {
            #expect(IPv4Address(server) != nil, "\(server)")
        }
    }

    static let box = DeviceInfo(
        json: [
            "Manufacturer": "Arcadyan", "ModelName": "IB4-00", "SerialNumber": "CH0000000001",
            "SoftwareVersion": "15.21.36",
        ])
    static let otherBox = DeviceInfo(
        json: [
            "Manufacturer": "Arcadyan", "ModelName": "IB4-00", "SerialNumber": "CH0000000002",
            "SoftwareVersion": "15.21.36",
        ])

    /// A probe that answers from a table and keeps the addresses it was asked.
    final class TableProbe: Sendable {
        let answers: [String: Discovery.ProbeResult]
        let asked = Mutex<[String]>([])

        init(_ answers: [String: Discovery.ProbeResult]) {
            self.answers = answers
        }

        func probe(_ address: RouterAddress) async -> Discovery.ProbeResult {
            asked.withLock { $0.append(address.host) }
            // The later candidates answer first.
            if address.host.hasSuffix(".1") { try? await Task.sleep(for: .milliseconds(50)) }
            return answers[address.host] ?? .nothing
        }
    }

    @Test("internetbox.swisscom.ch first")
    func byName() async {
        let table = TableProbe(["internetbox.swisscom.ch": .internetBox(Self.box)])
        let outcome = await Discovery.find(
            network: Self.network("192.168.1.37", "255.255.255.0"), dnsServers: [], probe: table.probe)
        #expect(outcome.found == Discovery.Found(address: .standard, info: Self.box))
        #expect(table.asked.withLock { $0 } == ["internetbox.swisscom.ch"])
    }

    @Test("Then the candidates, all at once; the first in order wins")
    func byAddress() async {
        let table = TableProbe(["192.168.1.1": .internetBox(Self.box), "192.168.1.254": .internetBox(Self.otherBox)])
        let outcome = await Discovery.find(
            network: Self.network("192.168.1.37", "255.255.255.0"), dnsServers: [], probe: table.probe)
        #expect(outcome.found?.address.host == "192.168.1.1")
        #expect(outcome.found?.info == Self.box)
        #expect(Set(table.asked.withLock { $0 }) == ["internetbox.swisscom.ch", "192.168.1.1", "192.168.1.254"])
    }

    @Test("Its home address: the candidate where the same router answers, without waiting for the others")
    func homeAddress() async {
        let start = ContinuousClock.now
        let network = Self.network("192.168.1.37", "255.255.255.0")
        let home = await Discovery.homeAddress(of: "CH0000000001", network: network, dnsServers: ["192.168.1.53"]) {
            switch $0.host {
            case "192.168.1.1": return .internetBox(Self.otherBox)
            case "192.168.1.254": return .internetBox(Self.box)
            default:
                // Ends early only when it's cancelled.
                try? await Task.sleep(for: .seconds(60))
                return .nothing
            }
        }
        #expect(home?.host == "192.168.1.254")
        #expect(ContinuousClock.now - start < .seconds(30))
        let table = TableProbe(["192.168.1.1": .internetBox(Self.otherBox)])
        let none = await Discovery.homeAddress(of: "CH0000000001", network: network, dnsServers: [], probe: table.probe)
        #expect(none == nil)
        #expect(Set(table.asked.withLock { $0 }) == ["192.168.1.1", "192.168.1.254"])
    }

    @Test("Certificates that can't be checked are reported when no router is found")
    func untrusted() async {
        let details = CertificateDetails(
            host: "192.168.1.254", subject: "box", issuer: nil, reason: "Not trusted", pin: nil)
        let table = TableProbe(["192.168.1.254": .untrustedCertificate(details)])
        let outcome = await Discovery.find(
            network: Self.network("192.168.1.37", "255.255.255.0"), dnsServers: [], probe: table.probe)
        #expect(outcome.found == nil)
        #expect(outcome.untrusted == [details])
    }

    @Test("Busy, a different router, or not here")
    func presence() async {
        let address = RouterAddress(host: "192.168.1.1", port: nil)
        #expect(await Discovery.presence(of: "CH0000000001", at: address) { _ in .internetBox(Self.box) } == .busy)
        #expect(
            await Discovery.presence(of: "CH0000000001", at: address) { _ in .internetBox(Self.otherBox) }
                == .differentRouter(Self.otherBox))
        #expect(await Discovery.presence(of: "CH0000000001", at: address) { _ in .nothing } == .notHere)
    }

    @Test("The probe asks DeviceInfo:get without the password")
    func probe() async throws {
        let router = FakeRouter()
        await router.set { request, _ in
            request.path == "/sysbus/DeviceInfo:get"
                ? .json(["status": .object(Self.box.json)]) : .reason(404, code: 196_618, "Not found", info: "")
        }
        let address = RouterAddress(host: router.host, port: nil)
        // Longer than the app's 3 s: a busy machine, e.g. Xcode Cloud's, can take that.
        func ask(_ address: RouterAddress) async -> Discovery.ProbeResult {
            await Discovery.probe(address, configuration: StubURLProtocol.configuration(), timeout: .seconds(30))
        }
        let result = await ask(address)
        #expect(result == .internetBox(Self.box))
        let request = try #require(await router.requests.first)
        #expect(request.authorization == "X-Sah null")
        #expect(await router.requests.count == 1)

        await router.set { _, _ in .json(["status": ["Manufacturer": "Someone"]]) }
        #expect(await ask(address) == .nothing)

        let nowhere = RouterAddress(host: "nowhere-\(UUID().uuidString.lowercased()).test", port: nil)
        #expect(await Discovery.probe(nowhere, configuration: StubURLProtocol.configuration()) == .nothing)
    }
}

extension DeviceInfo {
    /// The fields as the router names them, for tests.
    var json: [String: JSONValue] {
        [
            "Manufacturer": JSONValue(manufacturer), "ModelName": JSONValue(modelName),
            "SerialNumber": JSONValue(serialNumber), "SoftwareVersion": JSONValue(softwareVersion),
        ]
    }
}
