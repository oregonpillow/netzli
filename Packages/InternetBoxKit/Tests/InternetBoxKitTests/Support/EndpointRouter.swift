import DemoRouter
import Foundation

@testable import InternetBoxKit

/// A router that answers by endpoint, e.g. "NeMo/Intf/lan:getMIBs", like pyinternetbox's tests: an endpoint's
/// answers are given in turn and its last one repeats. Anything else answers `{"status": null}`.
actor EndpointRouter: RouterConnection {
    enum Reply: Sendable {
        case json(JSONValue)
        case failure(httpStatus: Int)
    }

    private var replies: [String: [Reply]]
    private(set) var calls: [RouterCall] = []

    init(_ answers: [String: JSONValue] = [:], replies: [String: [Reply]] = [:]) {
        self.replies = answers.mapValues { [.json($0)] }.merging(replies) { _, new in new }
    }

    func call(_ call: RouterCall) async throws -> RouterAnswer {
        calls.append(call)
        let queue = replies[call.endpoint] ?? []
        if queue.count > 1 { replies[call.endpoint]?.removeFirst() }
        switch queue.first ?? .json(["status": .null]) {
        case .json(let json): return try RouterAnswer(checking: json)
        case .failure(let status): throw RouterError.rejected(httpStatus: status, reasons: [])
        }
    }

    func download(path: String) async throws -> Data { throw RouterError.notAvailable(path) }

    func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        throw RouterError.notAvailable(path)
    }

    /// The calls that change something (`DemoRouter.isRead`).
    var changes: [RouterCall] { calls.filter { !DemoRouter.isRead($0) } }

    /// The endpoints called, in order.
    var endpoints: [String] { calls.map(\.endpoint) }
}

extension InternetBox {
    /// Calls a function of the registry by its Python name, e.g. `call("wifi.set_network", ["ssid": "Home"])`.
    func call(_ name: String, _ arguments: [String: JSONValue] = [:]) async throws -> JSONValue {
        try await FunctionRegistry.call(name, arguments: arguments, on: self)
    }
}

/// The message of an input check, or nil for another error or none.
func inputCheck(_ operation: () async throws -> some Any) async -> String? {
    do {
        _ = try await operation()
        return nil
    } catch RouterError.invalidInput(let message) {
        return message
    } catch {
        return nil
    }
}
