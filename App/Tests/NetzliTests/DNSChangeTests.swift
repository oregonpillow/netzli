import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// The DNS servers for devices (07 › P4.3, 01 › Network), with the demo's router: the editor's checks, and its changes,
/// which don't ask and are read back.
@MainActor
@Suite("DNS servers' changes")
struct DNSChangeTests {
    @Test("The fields: checked as they're typed, as the router keeps them, and the router for none")
    func draft() {
        var draft = DNSServersDraft(version: .ipv4, servers: ["192.168.0.53"])
        #expect(!draft.usesRouter && draft.first == "192.168.0.53" && draft.second.isEmpty)
        #expect(draft.servers == ["192.168.0.53"])
        draft.second = " 9.9.9.9 "
        #expect(draft.servers == ["192.168.0.53", "9.9.9.9"])
        draft.first = "192.168.0."
        #expect(draft.servers == nil)
        #expect(draft.problem == "“192.168.0.” isn't an IPv4 address, such as 192.168.1.53.")
        draft.first = ""
        #expect(draft.servers == ["9.9.9.9"], "the second alone")
        draft.second = ""
        #expect(draft.servers == nil, "none entered")
        #expect(draft.problem == nil)
        draft.first = "bad"
        draft.usesRouter = true
        #expect(draft.servers == [], "the router: the fields don't count")
        #expect(draft.problem == nil)

        var ipv6 = DNSServersDraft(version: .ipv6, servers: [])
        #expect(ipv6.usesRouter && ipv6.servers == [])
        ipv6.usesRouter = false
        ipv6.first = "2606:4700:4700:0:0:0:0:1111"
        #expect(ipv6.servers == ["2606:4700:4700::1111"])
        ipv6.second = "1.1.1.1"
        #expect(ipv6.problem == "“1.1.1.1” isn't an IPv6 address, such as 2606:4700:4700::1111.")
    }

    @Test("A public service fills in both fields with servers the router takes as they are")
    func publicServices() {
        #expect(PublicDNSService.all.filter { $0.ipv6.isEmpty }.map(\.name).allSatisfy { $0.hasPrefix("Swisscom") })
        for version in [InternetBox.DNS.Version.ipv4, .ipv6] {
            for service in PublicDNSService.all where !service.servers(version).isEmpty {
                var draft = DNSServersDraft(version: version, servers: ["192.168.0.53"])
                draft.use(service)
                #expect(draft.servers == service.servers(version), "\(service.name), \(version)")
                #expect(draft.servers?.count == 2)
            }
        }
    }

    @Test("Saving doesn't ask, and Network shows the servers read back")
    func save() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadDeviceDNS()
        #expect(more.deviceDNS.value == ["192.168.0.53"], "the Pi-hole")
        #expect(more.deviceDNSIPv6.value == [])

        let ipv4 = await home.perform(DNSServersEditor.change(["1.1.1.1", "9.9.9.9"], version: .ipv4))
        #expect(ipv4.question == nil)
        #expect(ipv4.outcome.result != nil)
        #expect(more.deviceDNS.value == ["1.1.1.1", "9.9.9.9"])

        let ipv6 = await home.perform(DNSServersEditor.change(["2606:4700:4700::1111"], version: .ipv6))
        #expect(ipv6.question == nil)
        #expect(more.deviceDNSIPv6.value == ["2606:4700:4700::1111"])
        #expect(more.deviceDNS.value == ["1.1.1.1", "9.9.9.9"])

        let router = await home.perform(DNSServersEditor.change([], version: .ipv4))
        #expect(router.outcome.result != nil)
        #expect(more.deviceDNS.value == [])
    }
}
