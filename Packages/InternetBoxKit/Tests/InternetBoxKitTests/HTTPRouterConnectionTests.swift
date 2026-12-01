import Foundation
import Security
import Testing

@testable import InternetBoxKit

@Suite("HTTP connection")
struct HTTPRouterConnectionTests {
    static let wanStatus = RouterCall.sysbus("NMC:getWANStatus")

    @Test("Logs in when first needed, then sends the context and the cookie (03 › Login)")
    func login() async throws {
        let router = FakeRouter()
        let connection = await router.connection()
        let answer = try await connection.call(.ws("NMC", "getWANStatus", ["detailed": true]))
        #expect(answer.status == true)
        #expect(await connection.isLoggedIn)

        let requests = await router.requests
        try #require(requests.count == 2)
        let login = requests[0]
        #expect(login.method == "POST")
        #expect(login.path == "/ws")
        #expect(login.authorization == "X-Sah-Login")
        #expect(login.cookie == nil)
        #expect(login.headers["Content-Type"] == "application/x-sah-ws-4-call+json")
        #expect(
            login.text
                == #"{"service":"sah.Device.Information","method":"createContext","parameters":{"applicationName":"netzli","password":"correct horse","username":"admin"}}"#
        )

        let call = requests[1]
        #expect(call.path == "/ws")
        #expect(call.authorization == "X-Sah context-1")
        #expect(call.cookie == "6d7167c4/sessid=cookie-context-1")
        #expect(call.headers["Content-Type"] == "application/x-sah-ws-4-call+json")
        #expect(call.headers["X-Context"] == nil)
        #expect(call.text == #"{"service":"NMC","method":"getWANStatus","parameters":{"detailed":true}}"#)
    }

    @Test("Calls without a password don't log in (03 › Without a password)")
    func withoutPassword() async throws {
        let router = FakeRouter()
        let connection = await router.connection(password: nil)
        _ = try await connection.call(.sysbus("DeviceInfo:get").withoutLogin())
        let request = try #require(await router.requests.first)
        #expect(await router.requests.count == 1)
        #expect(request.path == "/sysbus/DeviceInfo:get")
        #expect(request.text == #"{"parameters":{}}"#)
        #expect(request.authorization == "X-Sah null")
        #expect(request.headers["X-Context"] == "null")
        #expect(request.headers["Accept"] == "application/json, text/javascript, */*; q=0.01")
        #expect(request.cookie == nil)

        #expect(await routerError { try await connection.call(Self.wanStatus) }?.kind == "wrongPassword")
        #expect(await router.requests.count == 1, "no login without a password")
    }

    @Test("A wrong password is refused once, without trying again")
    func wrongPassword() async throws {
        let router = FakeRouter()
        let connection = await router.connection(password: "wrong")
        #expect(await routerError { try await connection.call(Self.wanStatus) }?.kind == "wrongPassword")
        #expect(await router.log == ["createContext"])
        #expect(await !connection.isLoggedIn)

        #expect(await routerError { try await connection.call(Self.wanStatus) }?.kind == "wrongPassword")
        #expect(await router.log == ["createContext"], "a refused password isn't sent again")
    }

    @Test(
        "Logins blocked after too many wrong passwords: the wait from the first error, whatever the HTTP status",
        arguments: [401, 200, 403, 429, 500])
    func loginBlocked(status: Int) async throws {
        let router = FakeRouter()
        await router.blockLogins(seconds: 15, status: status)
        let connection = await router.connection()
        guard case .loginBlocked(let seconds) = await routerError({ try await connection.call(Self.wanStatus) }) else {
            Issue.record("Not loginBlocked")
            return
        }
        #expect(seconds == 15)
        #expect(await !connection.isLoggedIn)

        // No login before the wait is over.
        guard case .loginBlocked(let left) = await routerError({ try await connection.call(Self.wanStatus) }) else {
            Issue.record("Not loginBlocked while blocked")
            return
        }
        #expect((14...15).contains(left))
        #expect(await router.log == ["createContext"])
    }

    @Test("After the block, the same password logs in")
    func afterTheBlock() async throws {
        let router = FakeRouter()
        await router.blockLogins(seconds: 0)
        let connection = await router.connection()
        #expect(await routerError { try await connection.call(Self.wanStatus) }?.kind == "loginBlocked")
        await router.blockLogins(seconds: nil)
        _ = try await connection.call(Self.wanStatus)
        #expect(await connection.isLoggedIn)
        #expect(await router.log == ["createContext", "createContext", "/sysbus/NMC:getWANStatus"])
    }

    @Test("The wait as the router writes it: a number or digits, never below 0 (APIClient.py: _login_wait)")
    func waitTimes() throws {
        func blocked(_ body: JSONValue, status: Int = 401) -> Int? {
            let response = HTTPURLResponse(
                url: URL(string: "https://router.test/ws")!, statusCode: status, httpVersion: nil, headerFields: [:])!
            do {
                _ = try HTTPRouterConnection.session(fromLogin: response, data: body.jsonData())
            } catch RouterError.loginBlocked(let seconds) {
                return seconds
            } catch {}
            return nil
        }
        #expect(blocked(["status": 1, "errors": [["waittime": 15]]]) == 15)
        #expect(blocked(["status": 1, "errors": [["waittime": "30"]]]) == 30)
        #expect(blocked(["status": 1, "errors": [["waittime": " 30\n"]]]) == 30)
        #expect(blocked(["status": 1, "errors": [["waittime": 2.5]]]) == 3, "rounded up")
        #expect(blocked(["status": 1, "errors": [["waittime": -3]]]) == 0)
        #expect(blocked(["status": 1, "errors": [["waittime": -0.5]]]) == 0)
        for other: JSONValue in [.null, true, "", "soon", "-3", "+3", "2.5", [15], ["seconds": 15]] {
            #expect(blocked(["status": 1, "errors": [["waittime": other]]]) == nil, "not a wait: \(other)")
        }
        #expect(blocked(["status": 1, "data": [:]]) == nil, "a wrong password (08 › H2)")
        #expect(blocked(["status": 1, "errors": [["description": "Denied"]]]) == nil, "an error without a wait")
        #expect(
            blocked(["status": 1, "errors": [["description": "Denied"], ["waittime": 15]]]) == nil,
            "only the first error counts")
        #expect(
            blocked(["status": 0, "data": ["contextID": "abc"], "errors": [["waittime": 15]]], status: 200) == 15,
            "the wait counts first, whatever else the answer says")
    }

    @Test("A login without the cookie fails: the router would answer with less data (02 › Session)")
    func loginWithoutCookie() async throws {
        let router = FakeRouter()
        await router.set(sendsCookie: false)
        let connection = await router.connection()
        #expect(await routerError { try await connection.call(Self.wanStatus) }?.kind == "unexpectedAnswer")
        #expect(await router.log == ["createContext"])
        #expect(await !connection.isLoggedIn)
    }

    @Test("After HTTP 401: logs the session out, logs in again and resends once")
    func newLoginAfter401() async throws {
        let router = FakeRouter()
        let connection = await router.connection()
        _ = try await connection.call(Self.wanStatus)
        await router.endSessions()
        let answer = try await connection.call(Self.wanStatus)
        #expect(answer.status == true)
        #expect(
            await router.log == [
                "createContext", "/sysbus/NMC:getWANStatus",
                "/sysbus/NMC:getWANStatus", "releaseContext", "createContext", "/sysbus/NMC:getWANStatus",
            ])
        let requests = await router.requests
        #expect(requests[3].authorization == "X-Sah-Logout context-1")
        #expect(requests[3].cookie == "6d7167c4/sessid=cookie-context-1")
        #expect(
            requests[3].text
                == #"{"service":"sah.Device.Information","method":"releaseContext","parameters":{"applicationName":"netzli"}}"#
        )
        #expect(requests[5].authorization == "X-Sah context-2")
        #expect(requests[5].cookie == "6d7167c4/sessid=cookie-context-2")
    }

    @Test("A second HTTP 401 is notPermitted, not a wrong password (03 › Answers)")
    func secondRefusal() async throws {
        let router = FakeRouter()
        await router.set { request, _ in
            .reason(401, code: 13, "Permission denied", info: "NeMo/Intf/eth0")
        }
        let connection = await router.connection()
        let error = await routerError { try await connection.call(.sysbus("NeMo/Intf/eth0:getNetDevStats")) }
        #expect(error?.kind == "notPermitted")
        #expect(error?.description.contains("Permission denied (NeMo/Intf/eth0)") == true)
        #expect(
            await router.log == [
                "createContext", "/sysbus/NeMo/Intf/eth0:getNetDevStats", "releaseContext", "createContext",
                "/sysbus/NeMo/Intf/eth0:getNetDevStats",
            ])
        #expect(await router.sessions == ["context-2"], "the first session was logged out")
    }

    @Test("Without renewing sessions, a 401 is notPermitted at once (ibox-probe's check of sessions, 08 › H1)")
    func withoutRenewing() async throws {
        let router = FakeRouter()
        let connection = HTTPRouterConnection(
            address: RouterAddress(host: router.host, port: nil), password: FakeRouter.password, renewsSession: false,
            configuration: StubURLProtocol.configuration())
        _ = try await connection.call(Self.wanStatus)
        #expect(await connection.groups == "http,admin")
        await router.endSessions()
        #expect(await routerError { try await connection.call(Self.wanStatus) }?.kind == "notPermitted")
        #expect(await router.log == ["createContext", "/sysbus/NMC:getWANStatus", "/sysbus/NMC:getWANStatus"])
    }

    @Test("A login's answer as it is, for ibox-probe's check of a wrong password (08 › H2)")
    func loginAnswer() async throws {
        let router = FakeRouter()
        let connection = await router.connection(password: nil)
        let answer = try await connection.loginAnswer(password: "wrong")
        #expect(answer.status == 401)
        #expect(try JSONValue(data: answer.body) == ["status": 1, "data": [:]])
        #expect(await router.log == ["createContext"])
        #expect(await !connection.isLoggedIn)
    }

    @Test("HTTP 404 is notAvailable")
    func notAvailable() async throws {
        let router = FakeRouter()
        await router.set { _, _ in
            .reason(404, code: 196_618, "Object or parameter not found", info: "getNetDevStats")
        }
        let connection = await router.connection()
        let error = await routerError { try await connection.call(.sysbus("NeMo/Intf/eth4:getNetDevStats")) }
        #expect(error?.kind == "notAvailable")
        #expect(await router.log.count == 2, "no new login for a 404")
    }

    @Test("Reasons with HTTP 200 are a refusal too")
    func reasonsWithHTTP200() async throws {
        let router = FakeRouter()
        await router.set { _, _ in .reason(200, code: 1_376_257, "Invalid value", info: "SSID") }
        let connection = await router.connection()
        guard case .rejected(200, let reasons)? = await routerError({ try await connection.call(Self.wanStatus) })
        else {
            Issue.record("Not rejected with HTTP 200")
            return
        }
        #expect(reasons.map(\.text) == ["Invalid value (SSID)"])
    }

    @Test("Requests that start together log in once")
    func oneLogin() async throws {
        let router = FakeRouter()
        let gate = Gate()
        await router.set(beforeLogin: { await gate.wait() })
        let connection = await router.connection()
        async let first = connection.call(Self.wanStatus)
        async let second = connection.call(.sysbus("NMC/Wifi:get"))
        try await eventually("the login") { await router.log == ["createContext"] }
        try await Task.sleep(for: .milliseconds(100))
        await gate.open()
        _ = try await (first, second)
        let log = await router.log
        #expect(log.filter { $0 == "createContext" }.count == 1)
        #expect(log.count == 3)
        #expect(await router.requests.dropFirst().allSatisfy { $0.authorization == "X-Sah context-1" })
    }

    @Test("At most 3 requests at a time")
    func limit() async throws {
        let router = FakeRouter()
        let gate = Gate()
        let connection = await router.connection()
        _ = try await connection.call(Self.wanStatus)
        await router.set { _, _ in
            await gate.wait()
            return .json(["status": true])
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<6 {
                group.addTask { _ = try await connection.call(.sysbus("Test:call\(index)")) }
            }
            try await eventually("3 requests") { await router.inFlight == 3 }
            try await Task.sleep(for: .milliseconds(100))
            #expect(await router.inFlight == 3)
            await gate.open()
            try await group.waitForAll()
        }
        #expect(await router.mostInFlight == 3)
        #expect(await router.requests.count == 8, "the login, the first call and the 6 others")
    }

    @Test("Event polls don't count towards the limit (02 › Session)")
    func longPolls() async throws {
        let router = FakeRouter()
        let polls = Gate()
        let others = Gate()
        let connection = await router.connection()
        _ = try await connection.call(Self.wanStatus)
        await router.set { request, _ in
            await (request.routerMethod == "get_events" ? polls : others).wait()
            return .json(["status": true])
        }
        let poll = RouterCall(
            target: .ws(service: "eventmanager", method: "get_events"), parameters: ["channelid": 1], longPoll: true)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { _ = try await connection.call(poll) }
            try await eventually("the poll") { await router.inFlight == 1 }
            for index in 0..<3 {
                group.addTask { _ = try await connection.call(.sysbus("Test:call\(index)")) }
            }
            try await eventually("the poll and 3 others") { await router.inFlight == 4 }
            await others.open()
            await polls.open()
            try await group.waitForAll()
        }
    }

    @Test("Logging out ends the session; the next call logs in again")
    func logout() async throws {
        let router = FakeRouter()
        let connection = await router.connection()
        await connection.logout()
        #expect(await router.requests.isEmpty, "nothing to log out")
        _ = try await connection.call(Self.wanStatus)
        await connection.logout()
        #expect(await !connection.isLoggedIn)
        #expect(await router.sessions.isEmpty)
        _ = try await connection.call(Self.wanStatus)
        #expect(
            await router.log == [
                "createContext", "/sysbus/NMC:getWANStatus", "releaseContext", "createContext",
                "/sysbus/NMC:getWANStatus",
            ])
    }

    @Test("Downloads send the context in the query (03 › Files)")
    func download() async throws {
        let router = FakeRouter()
        await router.set { request, session in
            session == nil
                ? .reason(401, code: 13, "Permission denied", info: "") : StubResponse(body: Data("backup".utf8))
        }
        let connection = await router.connection()
        #expect(try await connection.download(path: "/backup") == Data("backup".utf8))
        let request = try #require(await router.requests.last)
        #expect(request.method == "GET")
        #expect(request.path == "/backup")
        #expect(request.query == "context=context-1")
        #expect(request.authorization == "X-Sah context-1")
        #expect(request.cookie == "6d7167c4/sessid=cookie-context-1")

        await router.set { _, _ in .reason(500, code: 1, "Backup failed", info: "") }
        #expect(await routerError { try await connection.download(path: "/backup") }?.kind == "rejected")
    }

    @Test("Uploads are multipart, with the context first (03 › Files)")
    func upload() async throws {
        let router = FakeRouter()
        await router.set { _, _ in StubResponse(body: Data("<script>restore-success</script>".utf8)) }
        let connection = await router.connection()
        let file = Data([0x00, 0xFF, 0x0D, 0x0A, 0x42])
        let answer = try await connection.upload(
            path: "/restore", field: "restore", filename: "internetbox.cfg", data: file)
        #expect(answer == "<script>restore-success</script>")
        let request = try #require(await router.requests.last)
        #expect(request.method == "POST")
        #expect(request.path == "/restore")
        #expect(request.authorization == "X-Sah context-1")
        let contentType = try #require(request.headers["Content-Type"])
        #expect(contentType.hasPrefix("multipart/form-data; boundary="))
        let boundary = String(contentType.dropFirst("multipart/form-data; boundary=".count))
        var expected = Data()
        expected.append(
            Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"context\"\r\n\r\ncontext-1\r\n".utf8))
        expected.append(
            Data(
                ("--\(boundary)\r\nContent-Disposition: form-data; name=\"restore\"; filename=\"internetbox.cfg\"\r\n"
                    + "Content-Type: application/octet-stream\r\n\r\n").utf8))
        expected.append(file)
        expected.append(Data("\r\n--\(boundary)--\r\n".utf8))
        #expect(request.body == expected)
    }

    @Test("The session cookie in Set-Cookie")
    func sessionCookie() throws {
        func cookie(_ header: String?) -> String? {
            let response = HTTPURLResponse(
                url: URL(string: "https://internetbox.swisscom.ch/ws")!, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: header.map { ["Set-Cookie": $0] } ?? [:])!
            return HTTPRouterConnection.sessionCookie(from: response)
        }
        #expect(cookie("6d7167c4/sessid=abc123; path=/; SameSite=Strict; HttpOnly") == "6d7167c4/sessid=abc123")
        #expect(
            cookie("other=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT, 0a1b2c3d/sessid=xyz; path=/")
                == "0a1b2c3d/sessid=xyz")
        #expect(cookie("sessid=plain") == "sessid=plain")
        #expect(cookie("6d7167c4/sessid=; path=/") == nil)
        #expect(cookie("6d7167c4/notsessid=abc") == nil)
        #expect(cookie(nil) == nil)
    }

    @Test("The context ID in a download's query is encoded")
    func contextQuery() throws {
        let url = try #require(URL(string: "https://192.168.1.1/backup"))
        #expect(
            HTTPRouterConnection.adding(context: "a+b/c=", to: url)?.absoluteString
                == "https://192.168.1.1/backup?context=a%2Bb%2Fc%3D")
    }
}

@Suite("Certificates")
struct CertificateTests {
    /// A self-signed certificate for internetbox.swisscom.ch, made for this test: `openssl req -x509 -newkey ec
    /// -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=internetbox.swisscom.ch" -days 36500 -outform DER`.
    /// The system doesn't trust it, like a router's certificate that can't be checked.
    static let selfSigned = """
        MIIBeTCCASCgAwIBAgIUPYPs9+Tya2j6n9Kdx040VLvL6KEwCgYIKoZIzj0EAwIwIjEgMB4GA1UEAwwXaW50ZXJuZXRib3guc3dp
        c3Njb20uY2gwIBcNMjYxMTIzMTYzMjE3WhgPMjEyNjEwMzAxNjMyMTdaMCIxIDAeBgNVBAMMF2ludGVybmV0Ym94LnN3aXNzY29t
        LmNoMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEGvHAQewwikQW0vE8VfBXI1LiCzcVBqmM1G/lwMgT9oFOeVKhkEsO5DrXhy46
        DNrO5cvn1H7SiCB0FhQAam8c8aMyMDAwHQYDVR0OBBYEFHxy8x8qG8ZObPOmOxqZvDDPsNRsMA8GA1UdEwEB/wQFMAMBAf8wCgYI
        KoZIzj0EAwIDRwAwRAIgEefHvJp4yDs4yCo/e3r4K92iAFunsH9YFDXcNSYP1gQCIGm8MwJUudWG9QGYTQXHBSZBb5AWUhV8kf8K
        0Q7DMrRu
        """

    static func trust() throws -> SecTrust {
        let data = try #require(Data(base64Encoded: selfSigned, options: .ignoreUnknownCharacters))
        let certificate = try #require(SecCertificateCreateWithData(nil, data as CFData))
        var trust: SecTrust?
        let status = SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, nil), &trust)
        try #require(status == errSecSuccess)
        let created = try #require(trust)
        SecTrustSetNetworkFetchAllowed(created, false)
        return created
    }

    @Test("A certificate that can't be checked fails, with what a pin would be")
    func untrusted() throws {
        let details = try #require(TrustEvaluator.check(Self.trust(), host: "192.168.1.1", pin: nil))
        #expect(details.host == "192.168.1.1")
        #expect(details.subject == "internetbox.swisscom.ch")
        let pin = try #require(details.pin)
        #expect(Data(base64Encoded: pin.publicKeySHA256)?.count == 32)
        #expect(details.summary.contains("192.168.1.1"))
    }

    @Test("Its pin makes it pass; another pin doesn't (02 › TLS)")
    func pinned() throws {
        let pin = try #require(TrustEvaluator.check(Self.trust(), host: "192.168.1.1", pin: nil)?.pin)
        #expect(TrustEvaluator.check(try Self.trust(), host: "192.168.1.1", pin: pin) == nil)
        let other = CertificatePin(publicKeySHA256: Data(repeating: 7, count: 32).base64EncodedString())
        #expect(TrustEvaluator.check(try Self.trust(), host: "192.168.1.1", pin: other) != nil)

        guard case .passed(let details) = TrustEvaluator.evaluate(try Self.trust(), host: "192.168.1.1", pin: pin)
        else {
            Issue.record("Not passed with its pin")
            return
        }
        #expect(details.reason.hasPrefix("Pinned"))
        #expect(details.subject == "internetbox.swisscom.ch")
    }
}
