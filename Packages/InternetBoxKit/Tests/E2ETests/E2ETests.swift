import Foundation
import InternetBoxKit
import Testing

/// Tests against a real router, from a Mac on its network (02 › Testing, 6). Skipped unless `IB_PASSWORD` is set;
/// `IB_HOSTNAME` defaults to `https://internetbox.swisscom.ch`, as in pyinternetbox. They only read: tests that change
/// something will need `IB_E2E_WRITES=1`, and disruptive ones `IB_E2E_DISRUPTIVE=1` too, which only the owner sets.
enum E2E {
    static let environment = ProcessInfo.processInfo.environment
    static let password = environment["IB_PASSWORD"].flatMap { $0.isEmpty ? nil : $0 }
    static var isEnabled: Bool { password != nil }

    static func connection(password: String? = E2E.password) throws -> HTTPRouterConnection {
        HTTPRouterConnection(
            address: try RouterAddress(environment["IB_HOSTNAME"] ?? RouterAddress.standard.url),
            username: environment["IB_USERNAME"] ?? "admin", password: password)
    }

    /// Runs `body` with a session, and logs out after it, also when it fails.
    static func withSession<T>(_ body: (InternetBox) async throws -> T) async throws -> T {
        let connection = try connection()
        do {
            let result = try await body(InternetBox(connection: connection))
            await connection.logout()
            return result
        } catch {
            await connection.logout()
            throw error
        }
    }
}

@Suite("Against the router", .serialized, .enabled(if: E2E.isEnabled, "Set IB_PASSWORD to run them"))
struct RouterReadTests {
    @Test("Without the password: an Internet Box, with its certificate checked")
    func withoutPassword() async throws {
        let connection = try E2E.connection(password: nil)
        let info = DeviceInfo(json: try await InternetBox(connection: connection).devices.info().body)
        #expect(info.isInternetBox)
        #expect(connection.certificate?.reason.hasPrefix("Checked for") == true)
        let wan = WANStatus(json: try await InternetBox(connection: connection).nmc.wanStatus().body)
        #expect(wan.linkType?.isEmpty == false)
        #expect(await !connection.isLoggedIn)
    }

    @Test("Every read in the registry answers with its default arguments")
    func reads() async throws {
        let reads = FunctionCatalog.functions.filter { function in
            function.action == .read && !function.secretResult && FunctionRegistry.functions[function.name] != nil
                && function.parameters.allSatisfy { $0.defaultValue != nil }
        }
        try #require(!reads.isEmpty)
        try await E2E.withSession { box in
            for function in reads {
                do {
                    let result = try await FunctionRegistry.call(function.name, arguments: [:], on: box)
                    #expect(!result.isNull, "\(function.name) answered nothing")
                } catch {
                    Issue.record("\(function.name): \(error)")
                }
            }
        }
    }

    @Test("Typed answers: the Wi-Fi, the devices and the ports")
    func typed() async throws {
        try await E2E.withSession { box in
            let wifi = try await box.wifi.summary()
            #expect(!wifi.networks.isEmpty)
            #expect(wifi.networks.allSatisfy { $0.band != nil })
            let devices = try await box.devices.summary()
            #expect(devices.contains { $0.isConnected })
            #expect(devices.allSatisfy { $0.mac.map(MACAddress.isValid) ?? false })
            let port = try await box.lan.ethernetPort(0)
            #expect(port.status?["Key"] == "ETH0")
        }
    }

    @Test("Capabilities")
    func capabilities() async throws {
        let found = try await E2E.withSession { box in try await Capabilities.probe(box) }
        #expect(!found.model.isEmpty)
        #expect(!found.firmware.isEmpty)
        #expect(found.line.kind != .unknown)
        #expect(found.line.interface != nil)
        #expect(!found.accessPoints.isEmpty)
        #expect(!found.ethernetPorts.isEmpty)
        #expect(found.missingFunctions.isEmpty, "functions not found: \(found.missingFunctions.sorted())")
    }
}
