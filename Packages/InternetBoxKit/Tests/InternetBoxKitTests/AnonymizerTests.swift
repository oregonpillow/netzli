import Foundation
import Testing

@testable import InternetBoxKit

@Suite("Anonymizer")
struct AnonymizerTests {
    /// `Fixtures/anonymizer-sample.json` at the repository's root, found from this file.
    static let sampleURL = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Fixtures/anonymizer-sample.json")

    @Test("The same result as tools/anonymize.py, which the capture uses")
    func sameAsPython() throws {
        let sample = try JSONValue(data: Data(contentsOf: Self.sampleURL))
        let input = try #require(sample["input"]?.arrayValue)
        let expected = try #require(sample["output"]?.arrayValue)
        var anonymizer = Anonymizer()
        let output = anonymizer.anonymize(input)
        try #require(output.count == expected.count)
        for (index, (got, want)) in zip(output, expected).enumerated() {
            #expect(got == want, "value \(index): \(got.jsonString())")
        }
    }

    @Test("A value gets the same stand-in in every answer")
    func consistent() {
        var anonymizer = Anonymizer()
        let output = anonymizer.anonymize([
            ["status": ["Key": "3C:22:FB:11:22:33", "Name": "Anna's iPhone"]],
            ["status": ["Log": "3c-22-fb-11-22-33 is Anna's iPhone", "Other": "B8:27:EB:00:00:01"]],
        ])
        #expect(output[0]["status"]?["Key"] == "02:00:00:00:00:01")
        #expect(output[0]["status"]?["Name"] == "Device 1")
        #expect(output[1]["status"]?["Log"] == "02-00-00-00-00-01 is Device 1")
        #expect(output[1]["status"]?["Other"] == "02:00:00:00:00:02")
    }

    @Test("Addresses that aren't personal stay")
    func notPersonal() {
        var anonymizer = Anonymizer()
        let kept: JSONValue = [
            "a": "192.168.1.1", "b": "10.0.0.1", "c": "fe80", "d": "::1", "e": "FF:FF:FF:FF:FF:FF",
            "f": "100.64.0.1", "SoftwareVersion": "15.21.36.1",
        ]
        #expect(anonymizer.anonymize([kept]) == [kept])
    }

    @Test("Names that are addresses are left to the address rules")
    func addressesAsNames() {
        var anonymizer = Anonymizer()
        let output = anonymizer.anonymize([
            ["Key": "B8:27:EB:00:00:01", "Name": "B8:27:EB:00:00:01", "HostName": "192.168.1.30"]
        ])
        #expect(output[0] == ["Key": "02:00:00:00:00:01", "Name": "02:00:00:00:00:01", "HostName": "192.168.1.30"])
    }
}

@Suite("Fixtures")
struct FixtureTests {
    static let call = RouterCall.ws("Devices.Device.3C:22:FB:11:22:33", "get", ["flags": "", "count": 2])

    static var fixture: Fixture {
        Fixture(
            model: "IB4-00", firmware: "15.21.36", date: "2026-11-23",
            entries: [
                Fixture.Entry(
                    function: "devices.get", arguments: [:],
                    call: RouterRequest.call(call).json(includingAuth: true),
                    answer: ["status": ["Key": "3C:22:FB:11:22:33", "Name": "Anna's iPhone"]]),
                Fixture.Entry(
                    function: "sysbus.net_dev_stats", arguments: ["interface": "eth4"],
                    call: RouterRequest.call(.sysbus("NeMo/Intf/eth4:getNetDevStats")).json(includingAuth: true),
                    answer: nil,
                    error: Fixture.Failure(
                        httpStatus: 404,
                        reasons: [RouterReason(code: 196_618, description: "Object or parameter not found")]),
                    source: "hand-written"),
            ])
    }

    @Test("Reads what it writes")
    func roundTrip() throws {
        let fixture = Self.fixture
        let read = try Fixture(data: fixture.json.jsonData(pretty: true))
        #expect(read == fixture)
        #expect(read.entries[1].source == "hand-written")
        #expect(read.json["entries"]?[0]?["error"] == nil, "no error for an answer")
    }

    @Test("A call finds its entry by path and body, whatever the body's key order and number form")
    func lookup() throws {
        let fixture = Self.fixture
        let same = RouterCall.ws("Devices.Device.3C:22:FB:11:22:33", "get", ["count": .double(2), "flags": ""])
        #expect(fixture.entry(for: same)?.function == "devices.get")
        #expect(fixture.entry(for: .ws("Devices.Device.3C:22:FB:11:22:33", "get", ["count": 3, "flags": ""])) == nil)
        #expect(fixture.entry(for: .sysbus("NeMo/Intf/eth4:getNetDevStats"))?.answer == nil)
    }

    @Test("A call finds the answer recorded the same way, with the session or without it, or else the other one")
    func lookupBySession() throws {
        var fixture = Self.fixture
        #expect(fixture.entry(for: Self.call.withoutLogin())?.function == "devices.get")
        let call = RouterRequest.call(Self.call.withoutLogin()).json(includingAuth: true)
        fixture.entries.append(Fixture.Entry(function: "without", arguments: [:], call: call, answer: ["status": [:]]))
        #expect(fixture.entry(for: Self.call)?.function == "devices.get")
        #expect(fixture.entry(for: Self.call.withoutLogin())?.function == "without")
    }

    @Test("A recorded refusal is the same error again")
    func refusals() {
        let reason = RouterReason(code: 13, description: "Permission denied")
        #expect(Fixture.Failure(httpStatus: 404, reasons: [reason]).routerError.kind == "notAvailable")
        #expect(Fixture.Failure(httpStatus: 401, reasons: [reason]).routerError.kind == "notPermitted")
        #expect(Fixture.Failure(httpStatus: 500, reasons: [reason]).routerError.kind == "rejected")
        guard case .rejected(200, let reasons) = Fixture.Failure(httpStatus: 200, reasons: [reason]).routerError else {
            Issue.record("Not rejected with HTTP 200")
            return
        }
        #expect(reasons == [reason])
    }

    @Test("Recorded requests become entries; lost connections and our own errors don't")
    func fromRecording() async throws {
        let script = ScriptedConnection(answers: [
            .json(["status": ["Uptime": 10]]),
            .failure(
                httpStatus: 404, body: #"{"status": null, "errors": [{"error": 196618, "description": "Not found"}]}"#),
        ])
        let recording = RecordingConnection(script)
        _ = try await recording.call(.sysbus("DeviceInfo:get").withoutLogin())
        _ = try? await recording.call(.sysbus("NeMo/Intf/eth4:getNetDevStats"))
        _ = try? await recording.call(.sysbus("NMC:get"))  // the script has no answer: not the router's
        let entries = Fixture.entries(
            from: await recording.entries, function: "devices.info", arguments: [:])
        try #require(entries.count == 2)
        #expect(entries[0].answer == ["status": ["Uptime": 10]])
        #expect(
            entries[0].call == [
                "verb": "POST", "path": "/sysbus/DeviceInfo:get", "body": ["parameters": [:]], "auth": false,
            ])
        #expect(entries[1].answer == nil)
        #expect(entries[1].error?.httpStatus == 404)
    }

    @Test("Anonymizing replaces the same MAC address in calls and answers")
    func anonymized() throws {
        let fixture = Self.fixture.anonymized()
        let entry = try #require(fixture.entries.first)
        #expect(entry.call["body"]?["service"] == "Devices.Device.02:00:00:00:00:01")
        #expect(entry.answer?["status"]?["Key"] == "02:00:00:00:00:01")
        #expect(entry.answer?["status"]?["Name"] == "Device 1")
        let found = fixture.entry(
            for: .ws("Devices.Device.02:00:00:00:00:01", "get", ["flags": "", "count": 2]))
        #expect(found != nil)
    }

    @Test("Anonymizing leaves the function's name and the source alone: they're ours")
    func functionNames() throws {
        let fixture = Fixture(
            model: "IB4-00", firmware: "15.21.36", date: "2026-11-23",
            entries: [
                Fixture.Entry(
                    function: "nmc.status", arguments: [:],
                    call: RouterRequest.call(.sysbus("NMC:get")).json(includingAuth: true),
                    answer: ["status": ["Key": "3C:22:FB:11:22:33", "Name": "nmc"]], source: "hand-written")
            ]
        ).anonymized()
        let entry = try #require(fixture.entries.first)
        #expect(entry.function == "nmc.status")
        #expect(entry.source == "hand-written")
        #expect(entry.answer?["status"]?["Name"] == "Device 1")
    }
}
