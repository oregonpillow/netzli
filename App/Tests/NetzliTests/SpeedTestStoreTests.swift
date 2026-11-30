import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// A router whose speed test answers in turn from lists, the last answer again and again, as pyinternetbox's tests'
/// router does (tests/test_mcp_server.py: FakeRouter). A null status is an answer Netzli can't read.
actor SpeedTestRouter: RouterConnection {
    static let status = "\(InternetBox.SpeedTest.service):TestStatus"
    static let start = "\(InternetBox.SpeedTest.service):TestStart"

    /// As the router reported them during a test, every 2 seconds (pyinternetbox's tests).
    static let statuses: [JSONValue] = [
        ["event": "PROGRESS_PING", "origin": "webui", "progress": 1, "time_remaining": 20, "current_value": 1.541],
        [
            "event": "PROGRESS_DOWNLOAD", "origin": "webui", "progress": 7, "time_remaining": 18.9,
            "current_value": 7809.79,
        ],
        [
            "event": "DOWNLOAD_DONE", "origin": "webui", "progress": 51, "time_remaining": 10, "average": 8005.82,
            "max": 8005.82,
        ],
        [
            "event": "PROGRESS_UPLOAD", "origin": "webui", "progress": 57, "time_remaining": 8.7,
            "current_value": 7977.57,
        ],
        [
            "event": "UPLOAD_DONE", "origin": "webui", "progress": 100, "time_remaining": 0, "average": 7662.22,
            "max": 7662.22,
        ],
        ["event": "IDLE"],
    ]
    static let idle: JSONValue = ["event": "IDLE"]
    static let started: JSONValue = ["status": ["status": "SUCCESS", "downloadDuration": 10_000]]
    static let refused: JSONValue = ["status": ["status": "FAILURE"]]

    private var statuses: [JSONValue]
    private var starts: [JSONValue]
    /// The endpoints called, in turn.
    private(set) var calls: [String] = []

    init(_ statuses: [JSONValue], starts: [JSONValue] = [SpeedTestRouter.started]) {
        self.statuses = statuses
        self.starts = starts
    }

    func call(_ call: RouterCall) async throws -> RouterAnswer {
        calls.append(call.endpoint)
        switch call.endpoint {
        case Self.status:
            let status = Self.next(&statuses)
            guard !status.isNull else { throw RouterError.unexpectedAnswer("Not JSON") }
            return RouterAnswer(json: ["status": status])
        case Self.start:
            return RouterAnswer(json: Self.next(&starts))
        default:
            throw RouterError.notAvailable(call.endpoint)
        }
    }

    private static func next(_ answers: inout [JSONValue]) -> JSONValue {
        answers.count > 1 ? answers.removeFirst() : answers[0]
    }

    func download(path: String) async throws -> Data {
        throw RouterError.notAvailable(path)
    }

    func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        throw RouterError.notAvailable(path)
    }
}

/// A router's store with a `SpeedTestRouter`: its speed test's time moves on only while it waits.
@MainActor
struct SpeedTestBench {
    let router: RouterStore
    let connection: SpeedTestRouter
    let time = TestTime()

    init(
        _ statuses: [JSONValue], starts: [JSONValue] = [SpeedTestRouter.started],
        timing: SpeedTestStore.Timing = .init()
    ) {
        connection = SpeedTestRouter(statuses, starts: starts)
        router = RouterStore(profile: AppModel.demoProfile(), link: .demo(connection))
        let time = time
        router.speedTest.clock = { time.now }
        router.speedTest.sleep = { time.advance(by: $0) }
        router.speedTest.timing = timing
    }

    var speedTest: SpeedTestStore { router.speedTest }

    /// *Start test*, and waits until the test ends.
    func run() async {
        await speedTest.start()
        await speedTest.waitForRun()
    }
}

/// The speed test (01 › More, *Speed test*), as pyinternetbox's MCP server runs it (server.py: run_speed_test).
@MainActor
@Suite("Speed test")
struct SpeedTestStoreTests {
    static let statuses = SpeedTestRouter.statuses
    static let idle = SpeedTestRouter.idle

    @Test("A test: started, followed every second, and kept with its final averages")
    func wholeTest() async throws {
        let test = SpeedTestBench([Self.idle, Self.idle] + Self.statuses)
        await test.run()
        let result = try #require(test.speedTest.latest)
        #expect((result.pingMs, result.downloadMbps, result.uploadMbps) == (1.5, 8005.8, 7662.2))
        #expect(result.hasFinalSpeeds)
        #expect(result.date == test.time.now)
        #expect(test.speedTest.run == nil && test.speedTest.failure == nil)
        let (status, start) = (SpeedTestRouter.status, SpeedTestRouter.start)
        #expect(await test.connection.calls == [status, start] + Array(repeating: status, count: 7))
    }

    @Test("While it runs: what's measured so far, and the last status")
    func whileItRuns() async throws {
        let test = SpeedTestBench([Self.idle] + Self.statuses)
        let speedTest = test.speedTest
        speedTest.sleep = { _ in await Task.yield() }
        await speedTest.start()
        #expect(speedTest.run != nil)
        #expect(await ChangeTests.yield { speedTest.run?.status?.phase == .download })
        #expect(speedTest.run?.result.pingMs == 1.5)
        await speedTest.waitForRun()
        #expect(speedTest.run == nil)
        #expect(speedTest.results.count == 1)
    }

    @Test("A test that runs already, e.g. from the web interface, is followed instead of starting another")
    func followsARunningTest() async throws {
        let test = SpeedTestBench([Self.statuses[0], Self.statuses[1], Self.statuses[3], Self.idle])
        await test.run()
        #expect(await !test.connection.calls.contains(SpeedTestRouter.start))
        let result = try #require(test.speedTest.latest)
        #expect((result.pingMs, result.downloadMbps, result.uploadMbps) == (1.5, 7809.8, 7977.6))
        #expect(!result.hasFinalSpeeds, "the speeds are the last ones measured")
    }

    @Test("When the screen opens, a test that runs is followed; an idle one isn't started")
    func check() async throws {
        let running = SpeedTestBench([Self.statuses[1], Self.statuses[3], Self.idle])
        await running.speedTest.check()
        #expect(running.speedTest.run?.status?.event == "PROGRESS_DOWNLOAD")
        await running.speedTest.waitForRun()
        #expect(running.speedTest.latest?.uploadMbps == 7977.6)
        #expect(await !running.connection.calls.contains(SpeedTestRouter.start))

        let idle = SpeedTestBench([Self.idle])
        await idle.speedTest.check()
        #expect(idle.speedTest.run == nil)
        #expect(idle.speedTest.results.isEmpty)
        #expect(await idle.connection.calls == [SpeedTestRouter.status])
    }

    @Test(
        "A test that fails says why (server.py: run_speed_test's errors)",
        arguments: [
            (
                [SpeedTestRouter.idle], SpeedTestRouter.refused, SpeedTestStore.Timing(),
                "The router didn't start the speed test.", #"Its answer: {"status":"FAILURE"}"#
            ),
            (
                [SpeedTestRouter.idle], SpeedTestRouter.started, SpeedTestStore.Timing(start: 0),
                "The speed test didn't start: the router's speed test stays idle.", nil
            ),
            (
                [SpeedTestRouter.idle, ["event": "SOMETHING_ELSE"], SpeedTestRouter.idle], SpeedTestRouter.started,
                SpeedTestStore.Timing(), "The speed test ended without a result.", nil
            ),
            (
                [SpeedTestRouter.idle, .null], SpeedTestRouter.started, SpeedTestStore.Timing(),
                "Netzli couldn't read how the speed test is going.", "Not JSON"
            ),
        ] as [([JSONValue], JSONValue, SpeedTestStore.Timing, String, String?)]
    )
    func failures(
        statuses: [JSONValue], start: JSONValue, timing: SpeedTestStore.Timing, message: String, details: String?
    ) async {
        let test = SpeedTestBench(statuses, starts: [start], timing: timing)
        await test.run()
        #expect(test.speedTest.failure?.message == message)
        if let details { #expect(test.speedTest.failure?.details?.contains(details) == true) }
        #expect(test.speedTest.run == nil)
        #expect(test.speedTest.results.isEmpty)
    }

    @Test("A test that doesn't end in time fails, with what it measured until then")
    func timeout() async throws {
        var timing = SpeedTestStore.Timing()
        timing.timeout = 5
        let test = SpeedTestBench([Self.idle, Self.statuses[0], Self.statuses[1]], timing: timing)
        await test.run()
        let failure = try #require(test.speedTest.failure)
        #expect(failure.message == "The speed test didn't finish within \(Words.duration(5)).")
        #expect(failure.details?.contains(Words.speed(mbps: 7809.8)) == true)
        #expect(test.speedTest.results.isEmpty)

        timing.timeout = 0
        let never = SpeedTestBench([Self.idle] + Self.statuses, timing: timing)
        await never.run()
        #expect(never.speedTest.failure?.message.hasPrefix("The speed test didn't finish within") == true)
        #expect(never.speedTest.failure?.details == nil, "nothing measured")
    }

    @Test("Another test clears the last failure; results are deleted one by one or all at once")
    func results() async throws {
        let test = SpeedTestBench(
            [Self.idle, Self.idle] + Self.statuses + [Self.idle] + Self.statuses,
            starts: [SpeedTestRouter.refused, SpeedTestRouter.started])
        await test.run()
        #expect(test.speedTest.failure != nil)
        await test.run()
        #expect(test.speedTest.failure == nil)
        await test.run()
        #expect(test.speedTest.results.count == 2)

        let first = try #require(test.speedTest.results.last)
        test.speedTest.delete(first)
        #expect(test.speedTest.results.count == 1 && !test.speedTest.results.contains(first))
        test.speedTest.deleteAll()
        #expect(test.speedTest.results.isEmpty)
    }

    @Test("Leaving the router stops following the test")
    func stop() async {
        let test = SpeedTestBench([Self.idle] + Self.statuses)
        let speedTest = test.speedTest
        speedTest.sleep = { _ in try await Task.sleep(for: .seconds(60)) }
        await speedTest.start()
        test.router.stop()
        #expect(speedTest.run == nil)
        await speedTest.waitForRun()
        #expect(speedTest.results.isEmpty && speedTest.failure == nil)
    }

    @Test("The gauges' scales: the next round figure above the figure and, for the speeds, the fastest result kept")
    func scales() {
        let kept = [SpeedTestResult(pingMs: 300, downloadMbps: 8005.8, uploadMbps: 940)]
        #expect(SpeedGaugeScale.top(for: .download, value: 940, results: []) == 1_000)
        #expect(SpeedGaugeScale.top(for: .download, value: 940, results: kept) == 10_000)
        #expect(SpeedGaugeScale.top(for: .upload, value: 7662.2, results: kept) == 10_000)
        #expect(SpeedGaugeScale.top(for: .download, value: nil, results: []) == 10)
        #expect(SpeedGaugeScale.top(for: .download, value: 30_000, results: []) == 30_000)
        #expect(SpeedGaugeScale.top(for: .ping, value: 1.5, results: kept) == 10, "only the ping shown")
        #expect(SpeedGaugeScale.top(for: .ping, value: 120, results: []) == 250)
    }

    @Test("Units: pings in ms, speeds in Mbit/s or Gbit/s")
    func units() {
        #expect(Words.milliseconds(1.541) == "1.5 ms")
        #expect(Words.milliseconds(12) == "12 ms")
        #expect(Words.speed(mbps: 940) == "940 Mbit/s")
        #expect(Words.speed(mbps: 8005.8) == "8.01 Gbit/s")
        let result = SpeedTestResult(pingMs: 1.5, downloadMbps: 8005.8)
        #expect(Words.speedTest(result) == "↓ 8.01 Gbit/s ↑ – · Ping 1.5 ms")
        #expect(Words.spokenSpeedTest(result) == "download 8.01 Gbit/s, ping 1.5 ms")
    }
}
