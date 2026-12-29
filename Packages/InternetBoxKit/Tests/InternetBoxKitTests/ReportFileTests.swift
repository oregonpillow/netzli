import DemoRouter
import Foundation
import Testing

@testable import InternetBoxKit

/// The router's answers for a problem report (02 › Problem reports): what's asked, and that nothing personal is left.
@Suite("Problem report's file")
struct ReportFileTests {
    static func call(_ path: String, _ body: JSONValue = [:]) -> JSONValue {
        ["verb": "POST", "path": .string(path), "body": body, "auth": true]
    }

    /// Whether `word` is in `text`, not next to a letter or digit: "NAS", a device's name, isn't in "NASIdentifier".
    static func contains(_ text: String, word: String) -> Bool {
        let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: word) + "(?![\\p{L}\\p{N}])"
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    @Test("The plan asks for every read function 05 puts in the app, or says why not")
    func plan() async throws {
        let demo = try DemoRouter.household()
        let capabilities = try await Capabilities.probe(InternetBox(connection: demo))
        let plan = RouterRecording.plan(capabilities: capabilities)
        let planned = Set(plan.map(\.function))
        for function in FunctionCatalog.functions where function.action == .read {
            #expect(
                planned.contains(function.name) != (RouterRecording.leftOut[function.name] != nil),
                "\(function.name): asked for, or left out with a reason")
        }
        for name in RouterRecording.leftOut.keys {
            #expect(FunctionCatalog.function(named: name)?.action == .read, "\(name) is a read function")
        }
        #expect(plan.contains(.init("wifi.radio", ["id": 0])))
        #expect(plan.contains(.init("wifi.station_stats", ["id": 1])))
        #expect(plan.contains(.init("lan.ethernet_port", ["port": 3])))
        #expect(plan.contains(.init("nmc.wan_status", ["details": true])))
        #expect(plan.contains(.init("led.status", ["type": "Wireless"])))
        #expect(Set(plan).count == plan.count, "each call once")
        #expect(RouterRecording.plan(capabilities: nil).count < plan.count)
    }

    @Test("Recording the demo's router: it only reads, and every planned function answers")
    func recordDemo() async throws {
        let demo = try DemoRouter.household()
        let capabilities = try await Capabilities.probe(InternetBox(connection: demo))
        let counter = Counter()
        let recording = try await RouterRecording.record(
            demo, capabilities: capabilities, model: "IB4-00", firmware: "15.21.36", recordedBy: "Netzli test"
        ) { done, total in await counter.note(done, total) }
        #expect(await demo.changes.isEmpty)
        let total = RouterRecording.plan(capabilities: capabilities).count
        #expect(await counter.last == total)
        #expect(await counter.count == total)

        let recorded = Set(recording.entries.map(\.function))
        for call in RouterRecording.plan(capabilities: capabilities) {
            #expect(recorded.contains(call.function), "\(call.function)")
        }
        #expect(Set(recording.entries.map(\.call)).count == recording.entries.count, "each request once")
        #expect(recording.recordedBy == "Netzli test")

        // Nothing of the household's: names of devices, networks and VPN devices, and its addresses.
        let summary = try await InternetBox(connection: demo).devices.summary()
        var personal = Set(summary.flatMap { [$0.name, $0.ip].compactMap { $0 } })
        for entry in recording.entries where entry.function == "wifi.ssid" {
            for network in entry.answer?["status"]?.objectValue?.values.map({ $0 }) ?? [] {
                if let ssid = network["SSID"]?.stringValue { personal.insert(ssid) }
            }
        }
        let clients = try await InternetBox(connection: demo).wireguard.clients()
        for client in WireGuardClient.list(in: clients.body) {
            personal.insert(client.alias)
        }
        #expect(personal.count > 20)
        let report = recording.forReport()
        let text = report.json.jsonString()
        for value in personal where value.count >= 3 {
            #expect(!Self.contains(text, word: value), "\(value) is in the file")
        }
        #expect(!text.contains("192.168."))
        #expect(text.contains("192.0.2."))
        for entry in report.entries {
            #expect((entry.source == "shape") == Fixture.isShapeOnly(entry.function), "\(entry.function)")
        }
        #expect(try Fixture(data: report.json.jsonData()) == report, "the file reads back")
    }

    @Test("Planted personal data and settings: none of it is left")
    func planted() throws {
        let entries: [Fixture.Entry] = [
            .init(
                function: "devices.info", arguments: [:], call: Self.call("/sysbus/DeviceInfo:get"),
                answer: [
                    "status": [
                        "SerialNumber": "CH1234567890X", "ProductClass": "IB4-00", "SoftwareVersion": "15.21.36",
                        "HardwareVersion": "10.1.1.2",
                    ]
                ]),
            .init(
                function: "devices.summary", arguments: [:], call: Self.call("/ws", ["service": "Devices"]),
                answer: [
                    "status": [
                        [
                            "Key": "A4:83:E7:11:22:33", "Name": "Annas Plex Server", "IPAddress": "192.168.1.20",
                            "IPv6Address": [["Address": "2a02:1210:4e2f:9a00:a683:e7ff:fe11:2233"]],
                            "LastConnection": "2026-12-28T21:14:05Z", "FirstSeen": "0001-01-01T00:00:00Z",
                            "Bandwidth": ["Day": 123_456_789, "Week": 987_654_321],
                        ]
                    ]
                ]),
            .init(
                function: "nmc.wan_status", arguments: ["details": true], call: Self.call("/sysbus/NMC:getWANStatus"),
                answer: [
                    "data": [
                        "IPAddress": "85.195.200.17", "RemoteGateway": "85.195.200.1",
                        "MACAddress": "A4:83:E7:00:00:01", "IPv6DelegatedPrefix": "2a02:1210:4e2f:9a00::/56",
                        "LinkType": "gpon",
                    ]
                ]),
            .init(
                function: "firewall.port_forwarding", arguments: [:], call: Self.call("/ws", ["service": "Firewall"]),
                answer: [
                    "status": [
                        "webui_AnnasPlex": [
                            "Description": "Anna's Plex", "DestinationIPAddress": "192.168.1.20",
                            "ExternalPort": "32400", "Enable": true, "Protocol": "6",
                        ]
                    ]
                ]),
            .init(
                function: "wireguard.clients", arguments: [:], call: Self.call("/ws", ["service": "WireGuard"]),
                answer: [
                    "status": [
                        "Annas-iPhone": [
                            "Alias": "Annas-iPhone", "PublicKey": "q2D2y3b1kX9wRo0hZzI1d7ZrXlmBf3l4w5eT6u7v8w0=",
                            "PreSharedKey": "s3cr3t-psk", "AllowedIPs": "10.8.0.2/32",
                        ]
                    ]
                ]),
            .init(
                function: "dyndns.hosts", arguments: [:], call: Self.call("/ws", ["service": "DynDNS"]),
                answer: [
                    "status": [
                        [
                            "service": "dyndns", "hostname": "anna-mueller.dyndns.org", "username": "anna.mueller",
                            "password": "dyn-pass", "last_update": "2026-12-29T07:00:00Z",
                        ]
                    ]
                ]),
            .init(
                function: "http_service.current_user", arguments: [:], call: Self.call("/ws", ["service": "HTTP"]),
                answer: ["status": ["user": "admin", "email": "anna.mueller@bluewin.ch"]]),
            .init(
                function: "wifi.ssid", arguments: [:], call: Self.call("/ws", ["service": "NeMo.Intf.lan"]),
                answer: ["status": ["wl0": ["SSID": "Mueller-WLAN", "BSSID": "A4:83:E7:00:00:02"]]]),
            .init(
                function: "nmc.status", arguments: [:], call: Self.call("/sysbus/NMC:get"),
                answer: [
                    "data": [
                        "Note": "ask anna.mueller@bluewin.ch", "UUID": "123e4567-e89b-12d3-a456-426614174000",
                        "LANIPAddress": "192.168.1.1", "Gateway": "100.64.12.1",
                    ]
                ]),
            .init(
                function: "sysbus.net_dev_stats", arguments: [:],
                call: Self.call("/sysbus/NeMo/Intf/veip0:getNetDevStats"),
                answer: ["status": ["RxBytes": 987_654_321, "TxPackets": 12345, "RxErrors": 2]]),
            .init(
                function: "dhcp.static_leases", arguments: ["pool": "default"],
                call: Self.call("/ws", ["service": "DHCPv4"]),
                answer: nil,
                error: .init(httpStatus: 500, reasons: [RouterReason(code: 196618, description: "Annas Plex")])),
        ]
        let fixture = Fixture(model: "IB4-00", firmware: "15.21.36", date: "2027-01-05", entries: entries)
        let report = fixture.forReport()
        let text = report.json.jsonString()
        for planted in [
            "Anna", "anna", "Plex", "Mueller", "CH1234567890X", "A4:83:E7", "a683:e7ff", "192.168.", "85.195.200",
            "2a02:1210", "100.64.", "10.8.0.2", "32400", "s3cr3t", "dyn-pass", "dyndns.org", "bluewin", "123e4567",
            "q2D2y3b1", "2026-12-2", "123456789", "987654321",
        ] {
            #expect(!text.contains(planted), "\(planted) is in the file")
        }
        let shaped = report.entries.filter { $0.source == "shape" }.map(\.function)
        #expect(
            Set(shaped)
                == [
                    "firewall.port_forwarding", "wireguard.clients", "dyndns.hosts", "http_service.current_user",
                    "dhcp.static_leases",
                ])
        #expect(text.contains("192.0.2.1"), "private addresses have stand-ins")
        #expect(text.contains("0001-01-01T00:00:00Z"), "the router's never stays")
        #expect(text.contains("\"HardwareVersion\":\"10.1.1.2\""), "versions aren't addresses")
        #expect(text.contains("\"RxErrors\":2"))
        #expect(text.contains("\"LinkType\":\"gpon\""))
        let rule = try #require(report.entries.first { $0.function == "firewall.port_forwarding" }?.answer)
        #expect(
            rule == [
                "status": [
                    "key1": [
                        "Description": "…", "DestinationIPAddress": "…", "Enable": false, "ExternalPort": "…",
                        "Protocol": "…",
                    ]
                ]
            ])
    }

    @Test("The last check: what still looks personal")
    func leftovers() {
        let check = Fixture.Leftovers(originals: ["Lenas iPad", "TV", "Max"])
        for personal in [
            "Lenas iPad 2", "lenas ipad", "max", "Max's phone", "AA:BB:CC:DD:EE:FF", "aa-bb-cc-dd-ee-ff", "192.168.1.5",
            "85.1.2.3",
            "fe80::a683:e7ff:fe11:2233", "2a02:1210::1", "fd12:3456::1", "anna@bluewin.ch",
            "123e4567-e89b-12d3-a456-426614174000",
        ] {
            #expect(check.isPersonal(personal, key: nil), "\(personal)")
        }
        for safe in [
            "TV", "MaxBitRateSupported", "Maxi", "02:00:00:00:00:01", "00:00:00:00:00:00", "192.0.2.7", "203.0.113.1",
            "255.255.255.0", "0.0.0.0",
            "127.0.0.1", "239.255.255.250", "fe80::1", "fd00::2", "2001:db8::5", "::1", "ff02::1",
            "user1@example.com", "00000000-0000-0000-0000-000000000001", "08:30:00", "…", "<hidden>",
        ] {
            #expect(!check.isPersonal(safe, key: nil), "\(safe)")
        }
        #expect(!check.isPersonal("10.1.1.2", key: "SoftwareVersion"))
        #expect(check.isPersonal("10.1.1.2", key: "IPAddress"))
        #expect(!check.isPersonal("max", key: "Tags"), "the router's words for kinds of devices")
        #expect(check.isPersonal("AA:BB:CC:DD:EE:FF", key: "Tags"))
        let cleaned = check.remove(from: ["AA:BB:CC:DD:EE:FF": ["Name": "Lenas iPad"]], key: nil)
        #expect(cleaned == ["<removed> 1": ["Name": "<removed>"]])
    }

    @Test("Dates, times and traffic go; settings' shapes stay")
    func activityAndShape() {
        #expect(Fixture.isDateTime("2026-12-29T08:39:48Z"))
        #expect(!Fixture.isDateTime("2026-12-29"))
        #expect(!Fixture.isDateTime("15.21.36"))
        #expect(
            Fixture.withoutActivity(
                ["RxBytes": 5, "Bandwidth": ["Day": 7], "Channel": 36, "LastSeen": "2026-12-29T08:39:48Z"], key: nil,
                inUsage: false)
                == ["RxBytes": 0, "Bandwidth": ["Day": 0], "Channel": 36, "LastSeen": "2000-01-01T00:00:00Z"])
        #expect(
            Fixture.shape(["status": ["Enable": true, "Servers": ["1.1.1.1"], "user name": "anna", "Count": 3]])
                == ["status": ["Count": 0, "Enable": false, "Servers": ["…"], "key1": "…"]])
    }
}

private actor Counter {
    var count = 0
    var last = 0

    func note(_ done: Int, _ total: Int) {
        count += 1
        last = done
    }
}
