import Foundation
import Testing

@testable import InternetBoxKit

extension RouterError {
    /// The case's name, to compare errors in tests.
    var kind: String {
        switch self {
        case .unreachable: "unreachable"
        case .certificate: "certificate"
        case .wrongPassword: "wrongPassword"
        case .loginBlocked: "loginBlocked"
        case .notPermitted: "notPermitted"
        case .notAvailable: "notAvailable"
        case .rejected: "rejected"
        case .invalidInput: "invalidInput"
        case .unexpectedAnswer: "unexpectedAnswer"
        }
    }
}

/// The `RouterError` that `body` throws, or nil.
func routerError(_ body: () async throws -> some Any) async -> RouterError? {
    do {
        _ = try await body()
        return nil
    } catch {
        return error as? RouterError
    }
}

@Suite("JSONValue")
struct JSONValueTests {
    @Test("Integers stay exact, also beyond 2^53")
    func exactIntegers() throws {
        let value = try JSONValue(json: #"{"RxBytes": 9007199254740993, "small": 42, "negative": -7}"#)
        #expect(value["RxBytes"] == .int(9_007_199_254_740_993))
        #expect(value["small"]?.intValue == 42)
        #expect(value["negative"] == .int(-7))
        #expect(value.jsonString() == #"{"RxBytes":9007199254740993,"negative":-7,"small":42}"#)
    }

    @Test("Booleans aren't numbers, and numbers aren't Booleans")
    func booleans() throws {
        let value = try JSONValue(json: #"[true, false, 1, 0, 1.5]"#)
        #expect(value == [true, false, 1, 0, 1.5])
        #expect(value[0] == .bool(true))
        #expect(value[2] == .int(1))
        #expect(value[4] == .double(1.5))
    }

    @Test("An integer equals a double of the same value")
    func numberEquality() {
        #expect(JSONValue.int(3) == .double(3.0))
        #expect(JSONValue.int(3) != .double(3.5))
        #expect(Set<JSONValue>([.int(3), .double(3.0)]).count == 1)
    }

    @Test("Objects are equal whatever their order")
    func objectEquality() throws {
        #expect(
            try JSONValue(json: #"{"a": 1, "b": [2, {"c": null}]}"#)
                == JSONValue(json: #"{"b": [2, {"c": null}], "a": 1}"#))
    }

    @Test("Text is escaped, and keys are sorted")
    func writing() throws {
        let value: JSONValue = ["text": "a \"quote\", a \\ and\na line\u{01}", "a": [], "b": [:], "c": .null, "d": 2.5]
        #expect(
            value.jsonString() == #"{"a":[],"b":{},"c":null,"d":2.5,"text":"a \"quote\", a \\ and\na line\u0001"}"#)
        #expect(JSONValue.double(3).jsonString() == "3.0")
        #expect(try JSONValue(data: value.jsonData()) == value)
    }

    @Test("Lenient readers: numbers and Booleans as strings")
    func lenientReaders() {
        #expect(JSONValue.string("6,17").intValue == nil)
        #expect(JSONValue.string(" 443 ").intValue == 443)
        #expect(JSONValue.double(10).intValue == 10)
        #expect(JSONValue.double(10.5).intValue == nil)
        #expect(JSONValue.string("12.5").doubleValue == 12.5)
        #expect(JSONValue.string("true").boolValue == true)
        #expect(JSONValue.string("0").boolValue == false)
        #expect(JSONValue.int(1).boolValue == true)
        #expect(JSONValue.int(2).boolValue == nil)
        #expect(JSONValue.string("yes").boolValue == nil)
    }

    @Test("Python's truthiness")
    func truthiness() {
        for value: JSONValue in [.null, false, 0, 0.0, "", [], [:]] {
            #expect(!value.isTruthy, "\(value)")
        }
        for value: JSONValue in [true, 1, -1, 0.5, "x", [.null], ["a": .null]] {
            #expect(value.isTruthy, "\(value)")
        }
    }

    @Test("Codable round trip")
    func codable() throws {
        let value: JSONValue = ["a": [1, 2.5, "x", true, .null], "b": ["c": 9_007_199_254_740_993]]
        let decoded = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        #expect(decoded == value)
    }

    @Test("Not JSON is an unexpected answer")
    func notJSON() {
        #expect(throws: RouterError.self) { try JSONValue(json: "<html>") }
    }
}

@Suite("Calls and answers")
struct CallAndAnswerTests {
    @Test("Both request forms, like pyinternetbox")
    func bodies() {
        let ws = RouterCall.ws("Devices.Device.HGW", "getEventLog", ["type": "network_xt"])
        #expect(ws.urlPath == "/ws")
        #expect(
            ws.bodyText
                == #"{"service":"Devices.Device.HGW","method":"getEventLog","parameters":{"type":"network_xt"}}"#)
        #expect(ws.endpoint == "Devices.Device.HGW:getEventLog")
        #expect(ws.methodName == "getEventLog")
        let sysbus = RouterCall.sysbus("NMC/Wifi:get").withoutLogin()
        #expect(sysbus.urlPath == "/sysbus/NMC/Wifi:get")
        #expect(sysbus.bodyText == #"{"parameters":{}}"#)
        #expect(!sysbus.requiresLogin)
        #expect(sysbus.methodName == "get")
        #expect(
            RouterRequest.call(sysbus).json(includingAuth: true)
                == ["verb": "POST", "path": "/sysbus/NMC/Wifi:get", "body": ["parameters": [:]], "auth": false])
    }

    @Test("The useful part of an answer")
    func body() throws {
        #expect(try RouterAnswer(data: Data(#"{"status": true, "data": {"a": 1}}"#.utf8)).body == ["a": 1])
        #expect(try RouterAnswer(data: Data(#"{"status": {"a": 1}}"#.utf8)).body == ["a": 1])
        #expect(try RouterAnswer(data: Data(#"{"status": null, "data": null}"#.utf8)).body == .null)
        #expect(try RouterAnswer(data: Data(#"{"status": 1, "other": 2}"#.utf8)).body == ["status": 1, "other": 2])
        #expect(try RouterAnswer(data: Data("[1, 2]".utf8)).body == [1, 2])
    }

    static let reasons =
        #"{"status": null, "errors": [{"error": 196618, "description": "Object or parameter not found", "info": "getNetDevStats"}]}"#

    @Test("HTTP status and reasons become errors (03 › Answers)")
    func checking() async throws {
        let answer = try RouterAnswer.checking(httpStatus: 200, data: Data(#"{"status": true}"#.utf8))
        #expect(answer.status == true)

        let refused = await routerError { try RouterAnswer.checking(httpStatus: 200, data: Data(Self.reasons.utf8)) }
        guard case .rejected(200, let reasons) = refused else {
            Issue.record("Reasons with HTTP 200: \(String(describing: refused))")
            return
        }
        #expect(
            reasons == [
                RouterReason(code: 196_618, description: "Object or parameter not found", info: "getNetDevStats")
            ])
        #expect(reasons.first?.text == "Object or parameter not found (getNetDevStats)")

        let missing = await routerError { try RouterAnswer.checking(httpStatus: 404, data: Data(Self.reasons.utf8)) }
        #expect(missing?.kind == "notAvailable")
        #expect(missing?.description.contains("Object or parameter not found (getNetDevStats)") == true)
        #expect(await routerError { try RouterAnswer.checking(httpStatus: 401, data: Data()) }?.kind == "notPermitted")
        #expect(
            await routerError { try RouterAnswer.checking(httpStatus: 500, data: Data("oops".utf8)) }?.kind
                == "rejected")
        #expect(
            await routerError { try RouterAnswer.checking(httpStatus: 200, data: Data("<html>".utf8)) }?.kind
                == "unexpectedAnswer")
    }

    @Test("Typed decoding")
    func decode() throws {
        struct Timer: Decodable {
            let timeout: Int
            enum CodingKeys: String, CodingKey { case timeout = "Timeout" }
        }
        let answer = try RouterAnswer(data: Data(#"{"status": true, "data": {"Timeout": 4}}"#.utf8))
        #expect(try answer.decode(Timer.self).timeout == 4)
        #expect(throws: RouterError.self) { try answer.decode([String].self) }
    }
}

@Suite("Scripted connections")
struct ScriptedConnectionTests {
    @Test("Answers in order, keeps the requests, and runs out")
    func script() async throws {
        let connection = ScriptedConnection(answers: [
            .text(#"{"status": 1}"#), .failure(httpStatus: 404, body: CallAndAnswerTests.reasons), .text("file"),
        ])
        #expect(try await connection.call(.sysbus("A:get")).status == 1)
        #expect(await routerError { try await connection.call(.sysbus("B:get")) }?.kind == "notAvailable")
        #expect(try await connection.download(path: "/backup") == Data("file".utf8))
        #expect(await routerError { try await connection.call(.sysbus("C:get")) }?.kind == "unexpectedAnswer")
        let paths = await connection.requests.map { $0.json(includingAuth: false)["path"] }
        #expect(paths == ["/sysbus/A:get", "/sysbus/B:get", "/backup", "/sysbus/C:get"])
    }

    @Test("Requests sent at once get their task's next answer")
    func tasks() async throws {
        func step(_ path: String, _ status: Int64, task: Int? = nil) -> ScriptedConnection.Step {
            ScriptedConnection.Step(
                request: RouterRequest.call(.sysbus(path)).json(includingAuth: true),
                answer: .json(["status": .int(status)]), task: task)
        }
        let connection = ScriptedConnection(steps: [
            step("A:get", 1), step("B:set", 2, task: 0), step("C:get", 3, task: 1), step("C:set", 4, task: 1),
            step("D:get", 5),
        ])
        #expect(try await connection.call(.sysbus("A:get")).status == 1)
        #expect(try await connection.call(.sysbus("C:get")).status == 3)
        #expect(try await connection.call(.sysbus("B:set")).status == 2)
        #expect(try await connection.call(.sysbus("C:set")).status == 4)
        #expect(try await connection.call(.sysbus("D:get")).status == 5)
        #expect(await connection.steps == [0, 2, 1, 3, 4])

        // A task's second request before its first matches no task's next step: it gets the next step.
        let early = ScriptedConnection(steps: [
            step("B:set", 2, task: 0), step("C:get", 3, task: 1), step("C:set", 4, task: 1),
        ])
        #expect(try await early.call(.sysbus("C:set")).status == 2)
        #expect(await early.steps == [0])
    }

    @Test("A recording keeps answers and errors")
    func recording() async throws {
        let recording = RecordingConnection(
            ScriptedConnection(answers: [.text(#"{"status": 1}"#), .failure(httpStatus: 401, body: "")]))
        _ = try await recording.call(.sysbus("A:get"))
        _ = await routerError { try await recording.call(.sysbus("B:get")) }
        let entries = await recording.entries
        #expect(entries.count == 2)
        guard case .answer(let json) = entries[0].outcome, case .failure(let error) = entries[1].outcome else {
            Issue.record("Outcomes: \(entries.map(\.outcome))")
            return
        }
        #expect(json == ["status": 1])
        #expect(error.kind == "notPermitted")
    }
}

@Suite("Router addresses")
struct RouterAddressTests {
    // pyinternetbox's tests of normalize_hostname (tests/test_api_client.py).
    @Test(
        "Like normalize_hostname",
        arguments: [
            ("192.168.0.254", "https://192.168.0.254"),
            ("192.168.0.254:8443", "https://192.168.0.254:8443"),
            ("http://192.168.0.254", "https://192.168.0.254"),
            ("http://192.168.0.254:80", "https://192.168.0.254"),
            ("http://192.168.0.254:8080", "https://192.168.0.254:8080"),
            ("HTTPS://Box.Local/", "https://box.local"),
            ("https://box.local/some/path?x=1", "https://box.local"),
            ("  internetbox.swisscom.ch  ", "https://internetbox.swisscom.ch"),
            ("[fe80::1]", "https://[fe80::1]"),
        ])
    func normalize(raw: String, expected: String) throws {
        #expect(try RouterAddress(raw).url == expected)
    }

    @Test("Not an address", arguments: ["ftp://box.local", "https://", ""])
    func invalid(raw: String) {
        #expect(throws: RouterError.self) { try RouterAddress(raw) }
    }

    @Test("IP addresses and names")
    func ipAddresses() throws {
        #expect(try RouterAddress("192.168.1.1").isIPAddress)
        #expect(try RouterAddress("[fe80::1]").isIPAddress)
        #expect(try !RouterAddress("internetbox.swisscom.ch").isIPAddress)
        #expect(
            RouterAddress.standard.url(path: "/sysbus/NMC/Wifi:get")?.absoluteString
                == "https://internetbox.swisscom.ch/sysbus/NMC/Wifi:get")
        #expect(try RouterAddress("[fe80::1]:8443").url(path: "/ws")?.absoluteString == "https://[fe80::1]:8443/ws")
    }

    @Test("Plain HTTP, for a router that refuses HTTPS: only at an IP address on HTTPS's own port")
    func plainHTTP() throws {
        let plain = try #require(try RouterAddress("192.168.1.1").plainHTTP)
        #expect(plain.isPlainHTTP)
        #expect(plain.url == "http://192.168.1.1")
        #expect(plain.url(path: "/ws")?.absoluteString == "http://192.168.1.1/ws")
        #expect(plain.plainHTTP == nil)
        #expect(try RouterAddress("[fe80::1]").plainHTTP?.url == "http://[fe80::1]")
        #expect(try RouterAddress("192.168.1.1:8443").plainHTTP == nil)
        #expect(RouterAddress.standard.plainHTTP == nil)
        // An http:// address the user typed still starts with HTTPS.
        #expect(try !RouterAddress("http://192.168.1.1").isPlainHTTP)
    }

    @Test("Saved with its scheme; one saved before there was plain HTTP is HTTPS")
    func savedAddress() throws {
        let plain = try #require(try RouterAddress("192.168.1.1").plainHTTP)
        #expect(try JSONDecoder().decode(RouterAddress.self, from: JSONEncoder().encode(plain)) == plain)
        let older = try JSONDecoder().decode(
            RouterAddress.self, from: Data(#"{"host":"192.168.1.1","port":8443}"#.utf8))
        #expect(older == RouterAddress(host: "192.168.1.1", port: 8443))
        #expect(older.url == "https://192.168.1.1:8443")
    }
}

@Suite("Secrets")
struct SecretsTests {
    // pyinternetbox's tests of hide_secrets (tests/test_helpers.py).
    @Test("Wi-Fi settings")
    func wifiSettings() {
        let mibs: JSONValue = [
            "status": [
                "wlanvap": [
                    "wl0": [
                        "SSID": "MyHome",
                        "Security": [
                            "KeyPassPhrase": "Correct-Horse-9", "PreSharedKey": "", "SAEPassphrase": "Correct-Horse-9",
                        ],
                        "R0KHKey": "0123456789abcdef",
                        "RadiusSecret": "",
                    ]
                ]
            ]
        ]
        let hidden: JSONValue = [
            "status": [
                "wlanvap": [
                    "wl0": [
                        "SSID": "MyHome",
                        "Security": ["KeyPassPhrase": "<hidden>", "PreSharedKey": "", "SAEPassphrase": "<hidden>"],
                        "R0KHKey": "<hidden>",
                        "RadiusSecret": "",
                    ]
                ]
            ]
        ]
        #expect(Secrets.hide(mibs) == hidden)
    }

    @Test(
        "Secrets' keys",
        arguments: [
            "password", "Password", "authPassword", "PassPhrase", "IPsecPreSharedKey", "IPsecConfigurationIKEv2PSK",
            "WEPKey", "SelfPIN", "SyncToken",
        ])
    func secretKeys(key: String) {
        #expect(Secrets.hide([[key: "s3cret"], [key: 1234]]) == [[key: "<hidden>"], [key: "<hidden>"]])
    }

    @Test(
        "Other keys",
        arguments: [
            "PublicKey", "Key", "PasswordRecovery", "PinholeNumberOfEntries", "UserName", "Show Password",
            "set-password",
        ])
    func otherKeys(key: String) {
        #expect(Secrets.hide([key: "visible"]) == [key: "visible"])
    }

    @Test("Booleans and empty values stay")
    func emptyValues() {
        let data: JSONValue = [
            "UseSyncToken": true, "RequireSharedSecret": false, "Password": .null, "PIN": "", "PreSharedKey": [],
        ]
        #expect(Secrets.hide(data) == data)
    }

    @Test("Other values", arguments: ["text", 1, .null, true] as [JSONValue])
    func otherValues(value: JSONValue) {
        #expect(Secrets.hide(value) == value)
    }
}

@Suite("MAC addresses")
struct MACAddressTests {
    // pyinternetbox's tests of normalize_mac (tests/test_helpers.py).
    @Test(
        "Notations",
        arguments: ["aa:bb:cc:dd:ee:ff", "AA-BB-CC-DD-EE-FF", "aabb.ccdd.eeff", "aabbccddeeff", " AA:BB:CC:DD:EE:FF "])
    func notations(mac: String) throws {
        #expect(try MACAddress.normalized(mac) == "AA:BB:CC:DD:EE:FF")
    }

    @Test(
        "Not MAC addresses",
        arguments: ["", "aa:bb:cc:dd:ee", "aa:bb:cc:dd:ee:fg", "aa:bb:cc:dd:ee:ff:00", "Device-20", "ａａbbccddeeff"])
    func invalid(mac: String) {
        #expect(throws: RouterError.self) { try MACAddress.normalized(mac) }
        #expect(!MACAddress.isValid(mac))
    }
}
