import DemoRouter
import Foundation
import InternetBoxKit

/// Failures to put into the demo, for UI tests of 01 › *When something's missing* (`LaunchOptions`). Each entry is
/// part of a call: a sysbus path such as "Temperature/Sensor:get", or "Service:method" for `/ws` calls.
struct DemoFaults: Equatable, Sendable {
    var failing: [String] = []
    var missing: [String] = []
    var empty: [String] = []
    /// Reads that take 10 s, e.g. to see a section's placeholder.
    var slow: [String] = []
    /// How long each change takes, in seconds, as on a real router, where the demo answers at once.
    var changeDelay: Double?

    var isEmpty: Bool { failing.isEmpty && missing.isEmpty && empty.isEmpty && slow.isEmpty && changeDelay == nil }
}

/// A connection that answers like another one, except for the calls `DemoFaults` names.
actor FaultyConnection: RouterConnection {
    let base: any RouterConnection
    let faults: DemoFaults

    init(_ base: any RouterConnection, faults: DemoFaults) {
        self.base = base
        self.faults = faults
    }

    func call(_ call: RouterCall) async throws -> RouterAnswer {
        let name =
            switch call.target {
            case .ws(let service, let method): "\(service):\(method)"
            case .sysbus(let path): path
            }
        if faults.failing.contains(where: name.contains) {
            throw RouterError.rejected(httpStatus: 500, reasons: [RouterReason(description: "Demo failure")])
        }
        if faults.missing.contains(where: name.contains) {
            throw RouterError.notAvailable("Object or parameter not found")
        }
        if faults.empty.contains(where: name.contains) {
            return RouterAnswer(json: Self.empty(name))
        }
        if faults.slow.contains(where: name.contains) {
            try await Task.sleep(for: .seconds(10))
        }
        if let delay = faults.changeDelay, !DemoRouter.isRead(call) {
            try await Task.sleep(for: .seconds(delay))
        }
        return try await base.call(call)
    }

    func download(path: String) async throws -> Data {
        try await base.download(path: path)
    }

    func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        try await base.upload(path: path, field: field, filename: filename, data: data)
    }

    /// An answer without anything in it, in the call's shape.
    static func empty(_ name: String) -> JSONValue {
        if name.hasSuffix("Scheduler:getCompleteSchedules") { return ["data": ["scheduleInfo": []], "status": true] }
        if name.hasSuffix("ToD:listMST") { return ["data": ["ids": []], "status": .null] }
        if name.hasSuffix("Client:_get") { return ["status": ["WireGuard.Server.1.Client.": [:]]] }
        return ["status": []]
    }
}
