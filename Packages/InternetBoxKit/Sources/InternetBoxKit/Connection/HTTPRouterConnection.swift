import Foundation

/// The real router, over HTTPS (02 › Talking to the router, 03).
///
/// - Logs in when first needed, once even when several requests start at the same time.
/// - Sends the session's cookie by hand, and treats a login without one as failed: without the cookie the router
///   answers with less data instead of refusing.
/// - After HTTP 401, logs the refused session out, logs in again and resends once, unless another request already
///   did. A second 401 is `notPermitted`: some functions refuse every session.
/// - Sends a refused password only once, and no login while the router blocks them after too many wrong passwords
///   (03 › Login): 5 wrong passwords in a row block logins for 15 s.
/// - At most 3 requests at a time; event polls (`longPoll`) don't count.
/// - Checks the certificate (`TrustEvaluator`).
public actor HTTPRouterConnection: RouterConnection {
    /// The application name in the login and logout: not pyinternetbox's "webui", as the app names itself, like in a
    /// restart's reason. The router treats it the same (03 › Login).
    public static let defaultApplicationName = "netzli"
    /// At most this many requests at a time (event polls aside): the router's processor is small.
    public static let maxRequests = 3
    static let contentType = "application/x-sah-ws-4-call+json"
    static let transferTimeout: Duration = .seconds(200)

    struct Session: Sendable, Equatable {
        let contextID: String
        /// "name=value", e.g. "6d7167c4/sessid=…".
        let cookie: String
    }

    public nonisolated let address: RouterAddress
    public nonisolated let username: String
    public nonisolated let applicationName: String
    /// Whether to log in again after HTTP 401. Only `ibox-probe`'s checks of sessions turn it off (08 › H1).
    public nonisolated let renewsSession: Bool
    private let password: String?
    private let urlSession: URLSession
    private let trust: TrustEvaluator

    private var session: Session?
    private var loginTask: Task<Session, any Error>?
    /// The router refused the password: it isn't sent again, as wrong passwords in a row block logins.
    private var passwordRefused = false
    /// Until when the router blocks logins (`loginBlocked`): none is tried before then.
    private var loginsBlockedUntil: ContinuousClock.Instant?
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// The last certificate that failed the check, with what a pin for it would be.
    public private(set) var lastCertificateFailure: CertificateDetails?
    /// The user's groups from the last login, e.g. "http,admin".
    public private(set) var groups: String?

    /// - Parameters:
    ///   - password: nil for a connection that only makes calls without a password.
    ///   - pin: the certificate pin the user accepted for this router, if any.
    ///   - renewsSession: whether to log in again after HTTP 401.
    ///   - configuration: for tests, e.g. with a stubbed `URLProtocol`.
    public init(
        address: RouterAddress = .standard,
        username: String = "admin",
        password: String?,
        applicationName: String = HTTPRouterConnection.defaultApplicationName,
        pin: CertificatePin? = nil,
        renewsSession: Bool = true,
        configuration: URLSessionConfiguration = .ephemeral
    ) {
        self.address = address
        self.username = username
        self.password = password
        self.applicationName = applicationName
        self.renewsSession = renewsSession
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.waitsForConnectivity = false
        trust = TrustEvaluator(pin: pin)
        urlSession = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)
    }

    deinit {
        urlSession.finishTasksAndInvalidate()
    }

    /// Whether a session is open.
    public var isLoggedIn: Bool { session != nil }

    /// The certificate the router showed, once a request has been made: who it's for and who issued it, and how it
    /// passed the check.
    public nonisolated var certificate: CertificateDetails? { trust.accepted(for: address.host) }

    // MARK: - RouterConnection

    public func call(_ call: RouterCall) async throws -> RouterAnswer {
        guard call.requiresLogin else {
            let (data, response) = try await send(request(for: call, session: nil), limited: !call.longPoll)
            return try RouterAnswer.checking(httpStatus: response.statusCode, data: data)
        }
        let session = try await currentSession()
        let (data, response) = try await send(request(for: call, session: session), limited: !call.longPoll)
        guard response.statusCode == 401, renewsSession else {
            return try RouterAnswer.checking(httpStatus: response.statusCode, data: data)
        }
        let renewed = try await loginAgain(refused: session)
        let (retryData, retryResponse) = try await send(request(for: call, session: renewed), limited: !call.longPoll)
        return try RouterAnswer.checking(httpStatus: retryResponse.statusCode, data: retryData)
    }

    public func download(path: String) async throws -> Data {
        let session = try await currentSession()
        var (data, response) = try await send(try downloadRequest(path: path, session: session), limited: true)
        if response.statusCode == 401 {
            let renewed = try await loginAgain(refused: session)
            (data, response) = try await send(try downloadRequest(path: path, session: renewed), limited: true)
        }
        try Self.checkTransfer(response, data: data)
        return data
    }

    public func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        let session = try await currentSession()
        let file = Upload(field: field, filename: filename, data: data)
        var (answer, response) = try await send(
            try uploadRequest(path: path, file: file, session: session), limited: true)
        if response.statusCode == 401 {
            let renewed = try await loginAgain(refused: session)
            (answer, response) = try await send(
                try uploadRequest(path: path, file: file, session: renewed), limited: true)
        }
        try Self.checkTransfer(response, data: answer)
        return String(decoding: answer, as: UTF8.self)
    }

    /// Ends the session, if there is one. The router ends idle sessions after 10 minutes anyway, but the number of
    /// sessions may be limited (08 › H1), so don't leave them open.
    public func logout() async {
        if let loginTask { _ = try? await loginTask.value }
        guard let session else { return }
        self.session = nil
        await sendLogout(session)
    }

    // MARK: - Session

    private func currentSession() async throws -> Session {
        if let session { return session }
        return try await sharedLogin { connection in try await connection.login() }
    }

    /// A new session after the router refused `refused`, unless another request already replaced it.
    private func loginAgain(refused: Session) async throws -> Session {
        if let loginTask { return try await loginTask.value }
        if let session, session != refused { return session }
        session = nil
        return try await sharedLogin { connection in
            // The refused session may still be valid if only that function refused it: end it.
            await connection.sendLogout(refused)
            return try await connection.login()
        }
    }

    /// Runs one login for everyone who needs it at the same time.
    private func sharedLogin(
        _ operation: @escaping @Sendable (HTTPRouterConnection) async throws -> Session
    ) async throws -> Session {
        if let loginTask { return try await loginTask.value }
        let task = Task { try await operation(self) }
        loginTask = task
        do {
            let new = try await task.value
            if loginTask == task {
                session = new
                loginTask = nil
            }
            return new
        } catch {
            if loginTask == task { loginTask = nil }
            throw error
        }
    }

    private func login() async throws -> Session {
        guard let password, !passwordRefused else { throw RouterError.wrongPassword }
        if let until = loginsBlockedUntil {
            let left = ContinuousClock.now.duration(to: until)
            guard left <= .zero else { throw RouterError.loginBlocked(seconds: Int(left.seconds.rounded(.up))) }
            loginsBlockedUntil = nil
        }
        let (data, response) = try await send(loginRequest(password: password), limited: false)
        do {
            let session = try Self.session(fromLogin: response, data: data)
            groups = (try? RouterAnswer(data: data))?.data?["groups"]?.stringValue
            return session
        } catch RouterError.wrongPassword {
            passwordRefused = true
            throw RouterError.wrongPassword
        } catch RouterError.loginBlocked(let seconds) {
            loginsBlockedUntil = .now + .seconds(seconds)
            throw RouterError.loginBlocked(seconds: seconds)
        }
    }

    private func loginRequest(password: String) throws -> URLRequest {
        var request = try makeRequest(path: "/ws", timeout: .seconds(30))
        request.setValue("X-Sah-Login", forHTTPHeaderField: "Authorization")
        let parameters: JSONValue = [
            "applicationName": .string(applicationName), "username": .string(username), "password": .string(password),
        ]
        request.httpBody = Data(
            ("{\"service\":\"sah.Device.Information\",\"method\":\"createContext\",\"parameters\":"
                + parameters.jsonString() + "}").utf8)
        return request
    }

    /// One login with `password`, and the router's answer as it is: for `ibox-probe`'s check of a wrong password
    /// (08 › H2). It doesn't keep the session: use it only with a wrong password.
    public func loginAnswer(password: String) async throws -> (status: Int, headers: [String: String], body: Data) {
        let (data, response) = try await send(loginRequest(password: password), limited: false)
        let headers = Dictionary(
            response.allHeaderFields.map { ("\($0.key)", "\($0.value)") }, uniquingKeysWith: { first, _ in first })
        return (response.statusCode, headers, data)
    }

    /// The session from a login's answer: `data.contextID` and the `…/sessid` cookie (03 › Login).
    ///
    /// A login whose answer has `waittime` in its first error is blocked for that many seconds, whatever the HTTP
    /// status: the web interface reads it so (`processLogin`). A refused login without it is a wrong password.
    static func session(fromLogin response: HTTPURLResponse, data: Data) throws -> Session {
        let answer = try? RouterAnswer(data: data)
        if let seconds = loginWait(answer) {
            throw RouterError.loginBlocked(seconds: seconds)
        }
        let status = response.statusCode
        guard (200..<300).contains(status), let contextID = answer?.data?["contextID"]?.stringValue, !contextID.isEmpty
        else {
            switch status {
            case 404:
                throw RouterError.notAvailable(
                    String(localized: "The router has no login here (HTTP 404).", bundle: .module))
            case 500...: throw RouterError.rejected(httpStatus: status, reasons: answer?.errors ?? [])
            default: throw RouterError.wrongPassword
            }
        }
        guard let cookie = sessionCookie(from: response) else {
            throw RouterError.unexpectedAnswer(
                String(localized: "The router didn't send a session cookie with the login.", bundle: .module))
        }
        return Session(contextID: contextID, cookie: cookie)
    }

    /// The seconds a login's answer says logins are blocked for: `waittime` in its first error, a whole number, a
    /// fraction (rounded up) or digits, and never below 0. nil for anything else: logins aren't blocked.
    /// (APIClient.py: _login_wait)
    static func loginWait(_ answer: RouterAnswer?) -> Int? {
        switch answer?.json["errors"]?[0]?["waittime"] {
        case .int(let seconds)?:
            return max(0, Int(clamping: seconds))
        case .double(let seconds)? where !seconds.isNaN:
            let up = seconds.rounded(.up)
            return up <= 0 ? 0 : Int(exactly: up) ?? Int.max
        case .string(let text)?:
            let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !digits.isEmpty, digits.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
            return Int(digits) ?? Int.max
        default:
            return nil
        }
    }

    /// "name=value" of the `…/sessid` cookie in `Set-Cookie`. Its name is 8 hex digits, a slash and "sessid", and
    /// differs between routers: keep it whole.
    static func sessionCookie(from response: HTTPURLResponse) -> String? {
        // Foundation joins several Set-Cookie headers with ", ".
        guard let header = response.value(forHTTPHeaderField: "Set-Cookie") else { return nil }
        for part in header.split(separator: ",") {
            guard let pair = part.split(separator: ";", maxSplits: 1).first else { continue }
            let cookie = pair.trimmingCharacters(in: .whitespaces)
            guard let equals = cookie.firstIndex(of: "=") else { continue }
            let name = cookie[..<equals]
            let value = cookie[cookie.index(after: equals)...]
            if name == "sessid" || name.hasSuffix("/sessid"), !value.isEmpty { return cookie }
        }
        return nil
    }

    private func sendLogout(_ session: Session) async {
        guard var request = try? makeRequest(path: "/ws", timeout: .seconds(10)) else { return }
        request.setValue("X-Sah-Logout \(session.contextID)", forHTTPHeaderField: "Authorization")
        request.setValue(session.cookie, forHTTPHeaderField: "Cookie")
        let parameters: JSONValue = ["applicationName": .string(applicationName)]
        request.httpBody = Data(
            ("{\"service\":\"sah.Device.Information\",\"method\":\"releaseContext\",\"parameters\":"
                + parameters.jsonString() + "}").utf8)
        _ = try? await send(request, limited: false)
    }

    // MARK: - Requests

    private func makeRequest(path: String, timeout: Duration) throws -> URLRequest {
        guard let url = address.url(path: path) else {
            throw RouterError.invalidInput("Can't make an address from \(address.url) and \(path).")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout.seconds)
        request.httpMethod = "POST"
        request.setValue(Self.contentType, forHTTPHeaderField: "Content-Type")
        return request
    }

    private func request(for call: RouterCall, session: Session?) throws -> URLRequest {
        var request = try makeRequest(path: call.urlPath, timeout: call.timeout)
        if let session {
            request.setValue("X-Sah \(session.contextID)", forHTTPHeaderField: "Authorization")
            request.setValue(session.cookie, forHTTPHeaderField: "Cookie")
        } else {
            request.setValue("X-Sah null", forHTTPHeaderField: "Authorization")
            request.setValue("null", forHTTPHeaderField: "X-Context")
            request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        }
        request.httpBody = Data(call.bodyText.utf8)
        return request
    }

    private func downloadRequest(path: String, session: Session) throws -> URLRequest {
        var request = try makeRequest(path: path, timeout: Self.transferTimeout)
        request.httpMethod = "GET"
        request.url = request.url.flatMap { Self.adding(context: session.contextID, to: $0) }
        request.setValue("X-Sah \(session.contextID)", forHTTPHeaderField: "Authorization")
        request.setValue(session.cookie, forHTTPHeaderField: "Cookie")
        return request
    }

    struct Upload {
        let field: String
        let filename: String
        let data: Data
    }

    /// multipart/form-data with the context ID first, then the file (03 › Files).
    private func uploadRequest(path: String, file: Upload, session: Session) throws -> URLRequest {
        var request = try makeRequest(path: path, timeout: Self.transferTimeout)
        let boundary = "netzli-" + UUID().uuidString
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("X-Sah \(session.contextID)", forHTTPHeaderField: "Authorization")
        request.setValue(session.cookie, forHTTPHeaderField: "Cookie")
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"context\"\r\n\r\n".utf8))
        body.append(Data("\(session.contextID)\r\n".utf8))
        body.append(
            Data(
                ("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(file.filename)\"\r\n"
                    + "Content-Type: application/octet-stream\r\n\r\n").utf8))
        body.append(file.data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        return request
    }

    static func adding(context: String, to url: URL) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let value = context.addingPercentEncoding(withAllowedCharacters: allowed) ?? context
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.percentEncodedQuery = "context=\(value)"
        return components.url
    }

    private static func checkTransfer(_ response: HTTPURLResponse, data: Data) throws {
        guard (200..<300).contains(response.statusCode) else {
            _ = try RouterAnswer.checking(httpStatus: response.statusCode, data: data)
            throw RouterError.rejected(httpStatus: response.statusCode, reasons: [])
        }
    }

    // MARK: - Sending

    private func send(_ request: URLRequest, limited: Bool) async throws -> (Data, HTTPURLResponse) {
        if limited { await acquire() }
        defer { if limited { release() } }
        do {
            let (data, response) = try await urlSession.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw RouterError.unexpectedAnswer("Not an HTTP answer.")
            }
            return (data, http)
        } catch let error as RouterError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if let details = trust.takeFailure(for: address.host) {
                lastCertificateFailure = details
                throw RouterError.certificate(details.summary)
            }
            throw RouterError.unreachable(underlying: error)
        }
    }

    private func acquire() async {
        if running < Self.maxRequests {
            running += 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
    }
}

extension Duration {
    /// In seconds, for `URLRequest.timeoutInterval`.
    var seconds: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
