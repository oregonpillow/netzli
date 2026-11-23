import DemoRouter
import Foundation
import Testing

@testable import InternetBoxKit

/// The answers recorded from the Internet Box 4 (07 › P0.5: DemoRouter's `IB4-00.json`, personal data replaced). The
/// decoders read them, and DemoRouter answers the app's requests with them, so these tests also check that the app
/// sends the calls the capture recorded from pyinternetbox.
@Suite("Recorded answers")
struct RecordedAnswerTests {
    static func box() throws -> InternetBox {
        InternetBox(connection: DemoRouter(fixture: try DemoRouter.bundledFixture()))
    }

    @Test("Every registered read finds the answers recorded for its calls, with each recorded argument")
    func registeredReads() async throws {
        let fixture = try DemoRouter.bundledFixture()
        let router = DemoRouter(fixture: fixture)
        let box = InternetBox(connection: router)
        let reads = FunctionRegistry.names.filter { FunctionCatalog.function(named: $0)?.action == .read }
        var calls: [(function: String, arguments: [String: JSONValue])] = reads.sorted().map { ($0, [:]) }
        for entry in fixture.entries where reads.contains(entry.function) && !entry.arguments.isEmpty {
            if !calls.contains(where: { $0.function == entry.function && $0.arguments == entry.arguments }) {
                calls.append((entry.function, entry.arguments))
            }
        }
        #expect(calls.count > reads.count, "some reads are recorded with arguments")
        for (function, arguments) in calls {
            let recorded = fixture.entries.filter { $0.function == function && $0.arguments == arguments }
            do {
                _ = try await FunctionRegistry.call(function, arguments: arguments, on: box)
                #expect(recorded.allSatisfy { $0.error == nil }, "\(function)(\(arguments)): the router refused")
            } catch let error as RouterError {
                let refusals = recorded.compactMap { $0.error?.routerError.kind }
                #expect(refusals.contains(error.kind), "\(function)(\(arguments)): \(error)")
            }
        }
        #expect(await router.changes.isEmpty)
    }

    @Test("The router's identity and internet line")
    func identity() async throws {
        let box = try Self.box()
        let info = DeviceInfo(json: try await box.devices.info().body)
        #expect(info.isInternetBox)
        #expect(info.modelName == "IB4-00")
        #expect(info.softwareVersion == "15.21.36")
        #expect(info.serialNumber == "SN0000000001")
        #expect(info.baseMAC == "02:00:00:00:00:01")
        #expect((info.upTime ?? 0) > 0)

        let status = NMCStatus(json: try await box.nmc.status().body)
        #expect(status.activeWANInterface == "XGS-PON")

        let short = WANStatus(json: try await box.nmc.wanStatus().body)
        #expect(short.linkType == "gpon")
        #expect(short.connectionState == "Bound")
        #expect(short.ipAddress == nil, "without the session, the router leaves out the addresses")
        let details = WANStatus(json: try await box.nmc.wanStatus(details: true).body)
        #expect(details.linkType == "gpon")
        #expect(details.ipAddress?.hasPrefix("203.0.113.") == true)
        #expect(details.ipv6DelegatedPrefix?.hasPrefix("2001:db8:") == true)
        #expect(details.macAddress == "02:00:00:00:00:01")
    }

    @Test("The devices on the home network")
    func devices() async throws {
        let devices = try await Self.box().devices.summary()
        #expect(devices.count == 25)
        #expect(devices.filter(\.isConnected).count == 13)
        #expect(devices.allSatisfy { $0.mac?.hasPrefix("02:00:00:00:") == true })
        #expect(devices.allSatisfy { $0.name?.isEmpty == false })
        #expect(devices.contains { device in if case .ethernet = device.connection { true } else { false } })
        #expect(devices.contains { device in if case .wifi = device.connection { true } else { false } })
        #expect(devices.contains { $0.signalDBm != nil }, "connected Wi-Fi devices have a signal")
        #expect(devices.allSatisfy { $0.signalDBm == nil || $0.isConnected })
    }

    @Test("The Wi-Fi networks, with their passwords hidden")
    func wifi() async throws {
        let box = try Self.box()
        let summary = try await box.wifi.summary()
        #expect(summary.enabled == true)
        #expect(summary.networks.map(\.accessPoint) == ["wl0", "wl1", "wlguest2"])
        #expect(summary.networks.map(\.isGuest) == [false, false, true])
        #expect(summary.networks.map(\.band) == [.fiveGHz, .twoPointFourGHz, .twoPointFourGHz])
        #expect(summary.networks.map(\.ssid) == ["Network 1", "Network 1", "Network 2"])
        #expect(summary.networks.allSatisfy { $0.password == Secrets.hidden })

        let ssids = try await box.wifi.ssid().status?.objectValue ?? [:]
        #expect(Set(ssids.keys) == ["priv2g", "priv5g", "priv6g", "guest2g", "guest5g", "guest6g"])
        #expect(ssids.values.allSatisfy { ["", Secrets.hidden].contains($0["PassPhrase"]?.stringValue ?? "none") })
    }

    @Test("Probing the recorded Internet Box 4")
    func capabilities() async throws {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let found = try await Capabilities.probe(try Self.box(), now: now)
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
        #expect(!found.hasSixGHz, "its 6 GHz networks have no access point of the router's")
        #expect(found.ethernetPorts == ["ETH0", "ETH1", "ETH2", "ETH3", "ETH4"])
        #expect(found.hasWireGuard)
        #expect(found.wlanBoxes == 0)
        #expect(found.missingFunctions.isEmpty)
    }

    @Test("Schedules and time limits, recorded and hand-written")
    func schedules() throws {
        let fixture = try DemoRouter.bundledFixture()
        let schedules = fixture.entries.filter { $0.function == "scheduler.device_schedule" }
        let infos = schedules.compactMap { $0.answer?["data"]?["scheduleInfo"] }
        #expect(schedules.contains { $0.answer?["status"] == false }, "a device without a schedule")
        #expect(infos.contains { $0["enable"] == true && $0["value"] == "Enable" && $0["override"] == "" })
        let handWritten = schedules.filter { $0.source == "hand-written" }.compactMap {
            $0.answer?["data"]?["scheduleInfo"]
        }
        #expect(handWritten.contains { $0["value"] == "Disable" && $0["override"] == "" }, "blocked by the schedule")
        #expect(
            handWritten.contains { $0["value"] == "Enable" && $0["override"] == "Enable" }, "an override that lasts")

        let limits = fixture.entries.filter { $0.function == "mst.config" }.compactMap { $0.answer?["data"] }
        #expect(limits.contains { $0["enable"] == true && $0["allowedTime"]?["Mon"] == 15 })
    }
}
