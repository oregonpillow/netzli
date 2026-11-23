import DemoRouter
import Foundation
import Testing

@testable import InternetBoxKit

@Suite("Demo router")
struct DemoRouterTests {
    static let wanStatus = RouterCall.sysbus("NMC:getWANStatus").withoutLogin()

    static var fixture: Fixture {
        Fixture(
            model: "IB4-00", firmware: "15.21.36", date: "2026-11-23",
            entries: [
                Fixture.Entry(
                    function: "nmc.wan_status", arguments: [:],
                    call: RouterRequest.call(wanStatus).json(includingAuth: false),
                    answer: ["status": true, "data": ["LinkType": "gpon"]]),
                Fixture.Entry(
                    function: "sysbus.net_dev_stats", arguments: ["interface": "eth9"],
                    call: RouterRequest.call(.sysbus("NeMo/Intf/eth9:getNetDevStats")).json(includingAuth: false),
                    answer: nil,
                    error: Fixture.Failure(httpStatus: 404, reasons: [RouterReason(description: "Not found")]),
                    source: "hand-written"),
                Fixture.Entry(
                    function: "wifi.ssid", arguments: [:],
                    call: RouterRequest.call(.sysbus("SSW/DataElements/Network/SSID:get")).json(includingAuth: false),
                    answer: ["status": .null, "errors": [["error": 13, "description": "Permission denied"]]]),
            ])
    }

    @Test("Answers a recorded read, whatever the login")
    func recordedRead() async throws {
        let router = DemoRouter(fixture: Self.fixture)
        let answer = try await InternetBox(connection: router).nmc.wanStatus(details: true)
        #expect(WANStatus(json: answer.body).linkType == "gpon")
        #expect(await router.requests.count == 1)
        #expect(await router.changes.isEmpty)
    }

    @Test("Recorded refusals are refused again, the same way")
    func recordedRefusals() async throws {
        let box = InternetBox(connection: DemoRouter(fixture: Self.fixture))
        #expect(await routerError { try await box.sysbus.netDevStats(interface: "eth9") }?.kind == "notAvailable")
        #expect(await routerError { try await box.wifi.ssid() }?.kind == "rejected")
    }

    @Test("Anything else is notAvailable, and changes are counted")
    func everythingElse() async throws {
        let router = DemoRouter(fixture: Self.fixture)
        let box = InternetBox(connection: router)
        #expect(await routerError { try await box.nmc.status() }?.kind == "notAvailable")
        let change = RouterCall.sysbus("NMC:reboot", ["reason": "test"])
        #expect(await routerError { try await router.call(change) }?.kind == "notAvailable")
        #expect(await router.changes == [.call(change)])
    }

    @Test("Its fixture file loads")
    func bundled() throws {
        let fixture = try DemoRouter.bundledFixture()
        #expect(fixture.model == "IB4-00")
    }

    @Test("Reads and changes: golden cases of reads only read; each function that changes something does so")
    func readsAndChanges() throws {
        var changing: Set<String> = []
        for golden in GoldenRequests.cases {
            let function = try #require(FunctionCatalog.function(named: golden.function))
            let reads = golden.calls.map { DemoRouter.isRead(Self.request(golden: $0)) }
            if function.action == .read {
                #expect(reads.allSatisfy { $0 }, "\(golden.name): a read that changes something")
            } else if reads.contains(false) {
                changing.insert(golden.function)
            }
        }
        // A change can find nothing to do, e.g. devices.unblock for a device that isn't blocked, but not always.
        for function in FunctionCatalog.functions where function.action != .read {
            #expect(changing.contains(function.name), "\(function.name) never changes anything")
        }
    }

    /// A request of golden-requests.json: `{"verb", "path", "body"}`.
    static func request(golden call: JSONValue) -> RouterRequest {
        let path = call["path"]?.stringValue ?? ""
        let parameters = call["body"]?["parameters"]?.objectValue ?? [:]
        switch call["verb"]?.stringValue {
        case "GET":
            return .download(path: path)
        case "UPLOAD":
            return .upload(path: path, field: "", filename: "", data: Data())
        default:
            guard path == "/ws" else { return .call(.sysbus(String(path.dropFirst("/sysbus/".count)), parameters)) }
            let service = call["body"]?["service"]?.stringValue ?? ""
            return .call(.ws(service, call["body"]?["method"]?.stringValue ?? "", parameters))
        }
    }
}

/// Answers each call through a closure, e.g. by its path: for tests whose requests run at the same time.
struct AnsweringConnection: RouterConnection {
    let answer: @Sendable (RouterCall) throws -> JSONValue

    func call(_ call: RouterCall) async throws -> RouterAnswer {
        try RouterAnswer(checking: answer(call))
    }

    func download(path: String) async throws -> Data {
        throw RouterError.notAvailable(path)
    }

    func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        throw RouterError.notAvailable(path)
    }
}

@Suite("Capabilities")
struct CapabilitiesTests {
    /// Answers like the Internet Box 4 at home (2026-11-23), shortened, with WLAN-Box and ports changed by `options`.
    static func internetBox4(
        wireGuard: Bool = true, history: Bool = true, ports: ClosedRange<Int> = 0...4, lost: Bool = false
    ) -> AnsweringConnection {
        AnsweringConnection { call in
            if lost { throw RouterError.unreachable(underlying: URLError(.timedOut)) }
            switch (call.urlPath, call.body["service"]?.stringValue, call.body["method"]?.stringValue) {
            case ("/sysbus/DeviceInfo:get", _, _):
                return [
                    "status": [
                        "Manufacturer": "Arcadyan", "ModelName": "IB4-00", "SerialNumber": "SN0000000001",
                        "SoftwareVersion": "15.21.36",
                    ]
                ]
            case ("/sysbus/NMC:getWANStatus", _, _):
                return ["status": true, "data": ["LinkType": "gpon", "LinkState": "up"]]
            case ("/sysbus/NMC:get", _, _):
                return ["status": ["ActiveWANInterface": "XGS-PON"]]
            case ("/sysbus/NeMo/Intf/data:getMIBs", _, _):
                return [
                    "status": [
                        "wan": ["eth5": [:], "veip0": [:]], "gpon": ["veip0": ["SignalRxPower": -17_600]],
                        "eth": ["eth5": [:]], "dslline": [:],
                    ]
                ]
            case ("/ws", "Devices.Device.HGW", "getEventLog"):
                guard history else { throw RouterError.notAvailable("getEventLog") }
                return [
                    "status": [
                        ["Timestamp": "2026-11-23T10:00:00Z", "veip0": ["RxBytes": 1], "brmptcp": ["RxBytes": 2]]
                    ]
                ]
            case ("/sysbus/NeMo/Intf/lan:getMIBs", _, _), ("/sysbus/NeMo/Intf/guest:getMIBs", _, _):
                let guest = call.urlPath.contains("guest")
                return [
                    "status": [
                        "wlanvap": guest ? ["wlguest2": [:]] : ["wl0": [:], "wl1": [:]],
                        "wlanradio": [
                            "wifi0_bcm": ["OperatingFrequencyBand": "5GHz", "Channel": 36],
                            "wifi1_bcm": ["OperatingFrequencyBand": "2.4GHz", "Channel": 13],
                        ],
                        "base": [
                            "wl0": ["LLIntf": ["wifi0_bcm": [:]]], "wl1": ["LLIntf": ["wifi1_bcm": [:]]],
                            "wlguest2": ["LLIntf": ["wifi1_bcm": [:]]],
                        ],
                    ]
                ]
            case ("/sysbus/SSW/DataElements/Network/SSID:get", _, _):
                return [
                    "status": [
                        "priv2g": ["Band": "2.4", "HasLocalBSS": true], "priv5g": ["Band": "5", "HasLocalBSS": true],
                        "priv6g": ["Band": "6", "HasLocalBSS": false],
                    ]
                ]
            case ("/sysbus/WireGuard:_get", _, _):
                guard wireGuard else { throw RouterError.notAvailable("WireGuard") }
                return ["status": ["WireGuard.": ["Enable": true, "Status": "Enabled"]]]
            case ("/ws", "Devices", "get"):
                return [
                    "status": [
                        ["Key": "02:00:00:00:00:01", "Name": "Device 1", "DeviceType": "wlan box", "Active": true],
                        ["Key": "02:00:00:00:00:02", "Name": "Device 2", "DeviceType": "Computer", "Active": true],
                    ]
                ]
            case ("/ws", let service?, "get") where service.hasPrefix("Devices.Device.ETH"):
                guard let port = Int(service.dropFirst("Devices.Device.ETH".count)), ports.contains(port) else {
                    throw RouterError.notAvailable(service)
                }
                return ["status": ["Key": .string("ETH\(port)")]]
            default:
                Issue.record("Unexpected call \(call.urlPath) \(call.body.jsonString())")
                throw RouterError.notAvailable(call.urlPath)
            }
        }
    }

    @Test("Probing the Internet Box 4")
    func probe() async throws {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let found = try await Capabilities.probe(InternetBox(connection: Self.internetBox4(ports: 0...3)), now: now)
        #expect(found.model == "IB4-00")
        #expect(found.firmware == "15.21.36")
        #expect(found.serialNumber == "SN0000000001")
        #expect(
            found.line
                == InternetLine(kind: .fibre, linkType: "gpon", activeWANInterface: "XGS-PON", interface: "veip0"))
        #expect(
            found.accessPoints == [
                WiFiAccessPointInfo(name: "wl0", isGuest: false, radio: "wifi0_bcm", band: .fiveGHz),
                WiFiAccessPointInfo(name: "wl1", isGuest: false, radio: "wifi1_bcm", band: .twoPointFourGHz),
                WiFiAccessPointInfo(name: "wlguest2", isGuest: true, radio: "wifi1_bcm", band: .twoPointFourGHz),
            ])
        #expect(found.networkBands == [.twoPointFourGHz, .fiveGHz, .sixGHz])
        #expect(!found.hasSixGHz, "6 GHz networks the router doesn't send itself don't count")
        #expect(found.ethernetPorts == ["ETH0", "ETH1", "ETH2", "ETH3"])
        #expect(found.hasWireGuard)
        #expect(found.wlanBoxes == 1)
        #expect(found.missingFunctions.isEmpty)
        #expect(found.probedAt == now)

        let cached = try JSONDecoder().decode(Capabilities.self, from: JSONEncoder().encode(found))
        #expect(cached == found)
    }

    @Test("A function that's not found is missing; its capability is off")
    func missing() async throws {
        let found = try await Capabilities.probe(
            InternetBox(connection: Self.internetBox4(wireGuard: false, history: false)))
        #expect(!found.hasWireGuard)
        #expect(found.missingFunctions == ["wireguard.app_status", "devices.network_xt"])
        #expect(found.line.interface == "veip0", "from sysbus.mibs, without the history")
        #expect(!found.has("wireguard.app_status"))
        #expect(found.ethernetPorts.count == 5)
    }

    @Test("A lost connection fails the probe")
    func lost() async {
        let error = await routerError {
            try await Capabilities.probe(InternetBox(connection: Self.internetBox4(lost: true)))
        }
        #expect(error?.kind == "unreachable")
    }

    @Test(
        "The kind of line",
        arguments: [
            ("gpon", InternetLine.Kind.fibre), ("GPON", .fibre), ("sfp", .fibre), ("vdsl", .dsl), ("adsl", .dsl),
            ("dsl", .dsl), ("ethernet", .ethernet), ("", .unknown), ("lte", .unknown),
        ])
    func kind(linkType: String, kind: InternetLine.Kind) {
        #expect(InternetLine.kind(linkType: linkType) == kind)
    }

    @Test("The internet interface")
    func interface() {
        let mibs: JSONValue = ["wan": ["eth5": [:], "veip0": [:]], "gpon": ["veip0": [:]], "eth": ["eth5": [:]]]
        let samples: JSONValue = [["Timestamp": "t", "veip0": [:], "brmptcp": [:]]]
        #expect(InternetLine.interface(kind: .fibre, mibs: mibs, samples: samples) == "veip0")
        #expect(InternetLine.interface(kind: .fibre, mibs: mibs, samples: nil) == "veip0")
        #expect(InternetLine.interface(kind: .ethernet, mibs: mibs, samples: nil) == "eth5")
        #expect(InternetLine.interface(kind: .unknown, mibs: mibs, samples: samples) == "veip0")
        let dsl: JSONValue = ["wan": ["ptm0": [:]], "dslline": ["dsl0": [:]]]
        #expect(InternetLine.interface(kind: .dsl, mibs: dsl, samples: [["Timestamp": "t", "ptm0": [:]]]) == "ptm0")
        #expect(InternetLine.interface(kind: .dsl, mibs: nil, samples: nil) == nil)
    }

    @Test("Probed again when the firmware changes, or after a day")
    func refresh() {
        let probedAt = Date(timeIntervalSince1970: 1_795_000_000)
        let found = Capabilities(
            serialNumber: "SN0000000001", model: "IB4-00", firmware: "15.21.36",
            line: InternetLine(kind: .fibre, linkType: "gpon", activeWANInterface: nil, interface: "veip0"),
            accessPoints: [], networkBands: [], hasSixGHz: false, ethernetPorts: [], hasWireGuard: true, wlanBoxes: 0,
            missingFunctions: [], probedAt: probedAt)
        #expect(!found.needsRefresh(firmware: "15.21.36", now: probedAt.addingTimeInterval(3600)))
        #expect(!found.needsRefresh(firmware: nil, now: probedAt.addingTimeInterval(3600)))
        #expect(found.needsRefresh(firmware: "15.22.1", now: probedAt.addingTimeInterval(3600)))
        #expect(found.needsRefresh(firmware: "15.21.36", now: probedAt.addingTimeInterval(24 * 3600)))
        #expect(found.needsRefresh(firmware: "15.21.36", now: probedAt.addingTimeInterval(-60)))
    }

    @Test("Not found marks reads missing, but not reads of one item, nor changes")
    func marksMissing() {
        #expect(Capabilities.marksMissing("wireguard.app_status"))
        #expect(Capabilities.marksMissing("sysbus.veip"))
        #expect(!Capabilities.marksMissing("mst.config"))
        #expect(!Capabilities.marksMissing("wireguard.client_status"))
        #expect(!Capabilities.marksMissing("lan.ethernet_port"))
        #expect(!Capabilities.marksMissing("devices.block"))
        #expect(!Capabilities.marksMissing("no.such_function"))
        for function in Capabilities.itemReads {
            #expect(FunctionCatalog.function(named: function)?.action == .read, "\(function) is a read of the app")
        }
    }
}
