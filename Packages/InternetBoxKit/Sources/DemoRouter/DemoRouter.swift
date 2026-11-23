import Foundation
import InternetBoxKit

/// A simulated Internet Box for demo mode, previews and UI tests (02 › Demo).
///
/// First version (07 › P0.12): it answers the reads recorded in its fixture file with the recorded answer to the same
/// call (path, body by JSON equality, and with or without the session: `Fixture.entry(for:)`). Anything else, and
/// every change, is `notAvailable` for now. It keeps every request, and tells reads from changes, so tests can check
/// that something only reads (07 › P1.11).
public actor DemoRouter: RouterConnection {
    public let fixture: Fixture
    /// Every request, in order.
    public private(set) var requests: [RouterRequest] = []

    public init(fixture: Fixture) {
        self.fixture = fixture
    }

    /// The router of a fixture file in this package's resources, e.g. "IB4-00".
    public init(model: String = "IB4-00") throws {
        self.init(fixture: try Self.bundledFixture(model: model))
    }

    public static func bundledFixture(model: String = "IB4-00") throws -> Fixture {
        guard let url = Bundle.module.url(forResource: model, withExtension: "json", subdirectory: "Fixtures") else {
            throw RouterError.notAvailable("No demo answers for \(model).")
        }
        return try Fixture(data: Data(contentsOf: url))
    }

    /// The requests that change something on a router (`isRead` is false).
    public var changes: [RouterRequest] {
        requests.filter { !Self.isRead($0) }
    }

    public func call(_ call: RouterCall) async throws -> RouterAnswer {
        requests.append(.call(call))
        guard Self.isRead(call), let entry = fixture.entry(for: call) else {
            throw RouterError.notAvailable("The demo doesn't have \(call.urlPath) \(call.method).")
        }
        if let answer = entry.answer {
            return try RouterAnswer(checking: answer)
        }
        throw entry.error?.routerError ?? RouterError.notAvailable(call.method)
    }

    public func download(path: String) async throws -> Data {
        requests.append(.download(path: path))
        throw RouterError.notAvailable("The demo has no files.")
    }

    public func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        requests.append(.upload(path: path, field: field, filename: filename, data: data))
        throw RouterError.notAvailable("The demo has no files.")
    }

    // MARK: - Reads and changes

    /// Methods that only read, besides those starting with "get", "_get" or "list": checked against every golden
    /// case (02 › Testing). The event channel's methods count as reads: they change no setting.
    static let readMethods: Set<String> = [
        "TestStatus", "statsMST", "open_channel", "get_events", "subscribe", "unsubscribe",
    ]

    /// Whether a call only reads: by its method, e.g. "getWANStatus" or "_get". Changes are e.g. "set",
    /// "setWLANConfig" or "reboot".
    public static func isRead(_ call: RouterCall) -> Bool {
        let method = call.method
        return method.hasPrefix("get") || method.hasPrefix("_get") || method.hasPrefix("list")
            || readMethods.contains(method)
    }

    /// Calls by their method; downloads (a backup) read; uploads (a restore) change.
    public static func isRead(_ request: RouterRequest) -> Bool {
        switch request {
        case .call(let call): isRead(call)
        case .download: true
        case .upload: false
        }
    }
}

extension RouterCall {
    /// The method: "getWANStatus" in `/sysbus/NMC:getWANStatus` and in `/ws` `{"method": "getWANStatus"}`.
    var method: String {
        switch target {
        case .ws(_, let method): method
        case .sysbus(let path): path.split(separator: ":").last.map(String.init) ?? path
        }
    }
}
