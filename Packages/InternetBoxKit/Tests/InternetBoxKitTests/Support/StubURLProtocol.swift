import Foundation
import Synchronization

@testable import InternetBoxKit

/// A request as the stub received it, with its body read.
struct StubRequest: Sendable {
    let method: String
    /// "https", or "http" for plain HTTP.
    let scheme: String
    let path: String
    let query: String?
    let headers: [String: String]
    let body: Data

    var json: JSONValue? { try? JSONValue(data: body) }
    var text: String { String(decoding: body, as: UTF8.self) }
    var authorization: String? { headers["Authorization"] }
    var cookie: String? { headers["Cookie"] }
    /// The `/ws` method, e.g. "createContext", or the sysbus path's method.
    var routerMethod: String? {
        if path == "/ws" { return json?["method"]?.stringValue }
        return path.split(separator: ":").last.map(String.init)
    }
}

struct StubResponse: Sendable {
    var status = 200
    var headers: [String: String] = [:]
    var body = Data()

    static func json(_ value: JSONValue, status: Int = 200, headers: [String: String] = [:]) -> StubResponse {
        StubResponse(
            status: status, headers: headers.merging(["Content-Type": "application/json"]) { a, _ in a },
            body: value.jsonData())
    }

    static func reason(_ status: Int, code: Int64, _ description: String, info: String) -> StubResponse {
        .json(
            [
                "status": .null,
                "errors": [["error": .int(code), "description": .string(description), "info": .string(info)]],
            ],
            status: status)
    }
}

/// Answers URLSession's requests in tests, through a handler registered for the request's host. Each test uses its own
/// host, so tests can run at the same time.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (StubRequest) async throws -> StubResponse

    private static let handlers = Mutex<[String: Handler]>([:])
    private let running = Mutex<Task<Void, Never>?>(nil)

    static func register(host: String, _ handler: @escaping Handler) {
        handlers.withLock { $0[host] = handler }
    }

    static func unregister(host: String) {
        handlers.withLock { _ = $0.removeValue(forKey: host) }
    }

    /// A configuration whose requests go to the stub.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let handler = Self.handlers.withLock({ $0[url.host() ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let received = StubRequest(
            method: request.httpMethod ?? "GET",
            scheme: url.scheme ?? "",
            path: url.path(),
            query: url.query(),
            headers: request.allHTTPHeaderFields ?? [:],
            body: Self.body(of: request))
        let task = Task {
            do {
                let response = try await handler(received)
                guard !Task.isCancelled else { return }
                let http = HTTPURLResponse(
                    url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: response.headers)!
                client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: response.body)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
        running.withLock { $0 = task }
    }

    override func stopLoading() {
        running.withLock { $0?.cancel() }
    }

    /// URLSession hands the body over as a stream.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Opens once; everyone waiting goes on.
actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

/// Waits until `condition` holds, for up to 5 s.
func eventually(
    _ what: String, timeout: Duration = .seconds(5), _ condition: @Sendable () async -> Bool
) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !(await condition()) {
        guard clock.now < deadline else {
            throw RouterError.unexpectedAnswer("Timed out waiting for: \(what)")
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// A router for `HTTPRouterConnection`'s tests: logs in and out like the Internet Box (03 › Login), answers other
/// requests through `answer`, and keeps every request.
actor FakeRouter {
    static let password = "correct horse"
    static let cookieName = "6d7167c4/sessid"

    nonisolated let host = "router-\(UUID().uuidString.lowercased()).test"
    private(set) var requests: [StubRequest] = []
    /// The sessions that are open.
    private(set) var sessions: Set<String> = []
    private(set) var inFlight = 0
    private(set) var mostInFlight = 0
    private var logins = 0

    var sendsCookie = true
    /// The answer to every login while logins are blocked after too many wrong passwords (03 › Login).
    var blockedLogin: StubResponse?
    /// Runs before a login is answered.
    var beforeLogin: @Sendable () async -> Void = {}
    /// The answer to a request other than a login or logout. `session` is its open session, if it has one.
    var answer: @Sendable (_ request: StubRequest, _ session: String?) async -> StubResponse = FakeRouter.standardAnswer

    /// `{"status": true}` with a session or for requests without one; HTTP 401 for a session that isn't open.
    static func standardAnswer(_ request: StubRequest, _ session: String?) async -> StubResponse {
        if session == nil, request.authorization != "X-Sah null" {
            return .reason(401, code: 13, "Permission denied", info: request.path)
        }
        return .json(["status": true])
    }

    init() {
        StubURLProtocol.register(host: host) { [self] request in await handle(request) }
    }

    func set(answer: @escaping @Sendable (_ request: StubRequest, _ session: String?) async -> StubResponse) {
        self.answer = answer
    }

    func set(sendsCookie: Bool) {
        self.sendsCookie = sendsCookie
    }

    func set(beforeLogin: @escaping @Sendable () async -> Void) {
        self.beforeLogin = beforeLogin
    }

    /// Answers logins like a router that blocks them for `seconds`, with `status`, or lets them through again (nil).
    func blockLogins(seconds: JSONValue?, status: Int = 401) {
        blockedLogin = seconds.map { wait in
            .json(
                [
                    "status": 1, "data": [:],
                    "errors": [["error": 1, "description": "Too many login attempts", "waittime": wait]],
                ], status: status)
        }
    }

    /// Ends every session, like a restart or 10 minutes without requests.
    func endSessions() {
        sessions = []
    }

    func connection(password: String? = FakeRouter.password) -> HTTPRouterConnection {
        HTTPRouterConnection(
            address: RouterAddress(host: host, port: nil), password: password,
            configuration: StubURLProtocol.configuration())
    }

    /// The requests as "createContext", "releaseContext" or the path, in order.
    var log: [String] {
        requests.map { request in
            switch request.routerMethod {
            case "createContext", "releaseContext": request.routerMethod!
            default: request.path
            }
        }
    }

    func handle(_ request: StubRequest) async -> StubResponse {
        requests.append(request)
        let authorization = request.authorization ?? ""
        switch request.path == "/ws" ? request.json?["method"]?.stringValue : nil {
        case "createContext":
            await beforeLogin()
            if let blockedLogin { return blockedLogin }
            guard authorization == "X-Sah-Login", request.json?["parameters"]?["password"]?.stringValue == Self.password
            else {
                // The Internet Box 4's answer to a wrong password, without a cookie (08 › H2).
                return .json(["status": 1, "data": [:]], status: 401)
            }
            logins += 1
            let context = "context-\(logins)"
            sessions.insert(context)
            let cookie = "\(Self.cookieName)=cookie-\(context); path=/; SameSite=Strict; HttpOnly"
            return .json(
                ["status": 0, "data": ["contextID": .string(context), "username": "admin", "groups": "http,admin"]],
                headers: sendsCookie ? ["Set-Cookie": cookie] : [:])
        case "releaseContext":
            if authorization.hasPrefix("X-Sah-Logout ") {
                let context = String(authorization.dropFirst("X-Sah-Logout ".count))
                if request.cookie == "\(Self.cookieName)=cookie-\(context)" { sessions.remove(context) }
            }
            return .json(["status": 0])
        default:
            var session: String?
            if authorization.hasPrefix("X-Sah "), case let context = String(authorization.dropFirst("X-Sah ".count)),
                sessions.contains(context), request.cookie == "\(Self.cookieName)=cookie-\(context)"
            {
                session = context
            }
            inFlight += 1
            mostInFlight = max(mostInFlight, inFlight)
            defer { inFlight -= 1 }
            return await answer(request, session)
        }
    }
}
