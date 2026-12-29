import Foundation
import InternetBoxKit
import os

/// The speed test (01 › More, *Speed test*): starts a test, or follows one that runs already, e.g. one started in the
/// web interface, and keeps the results, as the router doesn't. As pyinternetbox's MCP server does it (server.py:
/// run_speed_test): the status first, then the status every second until the test ends, for 3 minutes at most. It
/// carries on when the screen closes.
@MainActor
@Observable
final class SpeedTestStore {
    private static let logger = Logger(subsystem: "netzli", category: "speedtest")

    /// How it follows a test, in seconds (server.py's `SPEED_TEST_*`).
    struct Timing: Sendable {
        /// Between reads of the status.
        var poll: TimeInterval = 1
        /// How long a test it started may stay idle: then the router didn't start it.
        var start: TimeInterval = 15
        /// How long a test may take, from *Start test*.
        var timeout: TimeInterval = 180
    }

    /// A test that runs: what it measured so far, and its last status.
    struct Run: Equatable {
        var result = SpeedTestResult()
        /// Nil until the router says that the test runs.
        var status: SpeedTestStatus?
    }

    @ObservationIgnored weak var router: RouterStore?
    /// The test that runs, from *Start test* until it ends.
    private(set) var run: Run?
    /// The results kept on this iPhone, the newest first.
    private(set) var results: [SpeedTestResult]
    /// Why the last test gave no result, until the next one starts.
    private(set) var failure: SpeedTestFailure?

    @ObservationIgnored var timing = Timing()
    @ObservationIgnored var clock: @Sendable () -> Date = { .now }
    @ObservationIgnored var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    @ObservationIgnored private var task: Task<Void, Never>?

    init(results: [SpeedTestResult] = []) {
        self.results = results
    }

    /// The newest result.
    var latest: SpeedTestResult? { results.first }

    // MARK: - Running

    /// When the screen opens: follows a test that runs already, e.g. one started in the web interface.
    func check() async {
        guard run == nil else { return }
        guard case .value(let status) = await readStatus(), status.isRunning, run == nil else { return }
        failure = nil
        run = Run()
        follow(from: status, startedAt: clock())
    }

    /// *Start test*: follows a test that runs already, or starts one. Returns once it follows the test.
    func start() async {
        guard run == nil, let router else { return }
        failure = nil
        run = Run()
        let outcome = await readStatus()
        guard case .value(let status) = outcome else { return end(.couldntRead(outcome)) }
        if status.isRunning { return follow(from: status, startedAt: clock()) }
        guard let answer = await router.changes.perform(Self.startChange).result else {
            // The change's own failure shows as every change's does.
            run = nil
            return
        }
        guard answer.body["status"]?.stringValue == "SUCCESS" else { return end(.notStarted(answer: answer.body)) }
        // From the router's answer: the change may have waited for another one.
        follow(from: nil, startedAt: clock())
    }

    /// `speedtest.start`. It asks nothing: the screen says what it does under *Start test* (08).
    static var startChange: Change<RouterAnswer> {
        Change("speedtest.start") { try await $0.speedtest.start() }
    }

    /// Waits until the test it follows ends, e.g. for tests.
    func waitForRun() async {
        await task?.value
    }

    /// The router's store goes away: the test runs on without Netzli.
    func stop() {
        task?.cancel()
        task = nil
        run = nil
    }

    private func follow(from status: SpeedTestStatus?, startedAt: Date) {
        if let status {
            run?.status = status
            run?.result.note(status)
        }
        task = Task { await poll(seenRunning: status != nil, startedAt: startedAt) }
    }

    /// The status every second until the test ends: it's idle again after it ran. One that doesn't start, or doesn't
    /// end in time, fails (server.py: run_speed_test).
    private func poll(seenRunning: Bool, startedAt: Date) async {
        var seenRunning = seenRunning
        while clock().timeIntervalSince(startedAt) < timing.timeout {
            let outcome = await readStatus()
            guard !Task.isCancelled else { return }
            guard case .value(let status) = outcome else { return end(.couldntRead(outcome)) }
            if status.isRunning {
                seenRunning = true
                run?.status = status
                run?.result.note(status)
            } else if seenRunning {
                return finish()
            } else if clock().timeIntervalSince(startedAt) > timing.start {
                return end(.staysIdle)
            }
            try? await sleep(.seconds(timing.poll))
            guard !Task.isCancelled else { return }
        }
        end(.timedOut(after: timing.timeout, measured: run?.result ?? SpeedTestResult()))
    }

    private func readStatus() async -> ReadOutcome<SpeedTestStatus> {
        guard let router else { return .cancelled }
        return await router.read("speedtest.status") { SpeedTestStatus(json: try await $0.speedtest.status().body) }
    }

    /// The test ended: its result goes first in the list.
    private func finish() {
        guard var result = run?.result else { return }
        run = nil
        task = nil
        guard !result.isEmpty else { return end(.noResult) }
        result.date = clock()
        results.insert(result, at: 0)
        save()
    }

    private func end(_ failure: SpeedTestFailure?) {
        run = nil
        task = nil
        guard let failure else { return }
        Self.logger.notice("The speed test failed: \(failure.message, privacy: .public)")
        if let problem = failure.problem { router?.problems?.note(.speedTest, problem) }
        self.failure = failure
    }

    // MARK: - Results

    func delete(_ result: SpeedTestResult) {
        results.removeAll { $0.id == result.id }
        save()
    }

    func deleteAll() {
        results = []
        save()
    }

    private func save() {
        router?.saveSpeedTests(results)
    }
}

/// Why a speed test gave no result, in plain words (server.py: run_speed_test's errors). It shows on the screen.
struct SpeedTestFailure: Hashable, Sendable {
    var message: String
    /// The router's answer, or what was measured until then.
    var details: String?
    /// For problem reports; nil when the read that failed went there already.
    var problem: Problem.Kind?

    /// The router answered *Start test*, but not with "SUCCESS".
    static func notStarted(answer: JSONValue) -> SpeedTestFailure {
        SpeedTestFailure(
            message: String(localized: "The router didn't start the speed test."),
            details: String(localized: "Its answer: \(answer.jsonString())"), problem: .notStarted)
    }

    /// The router said yes, but the test stays idle.
    static var staysIdle: SpeedTestFailure {
        SpeedTestFailure(
            message: String(localized: "The speed test didn't start: the router's speed test stays idle."),
            problem: .staysIdle)
    }

    static func timedOut(after seconds: TimeInterval, measured: SpeedTestResult) -> SpeedTestFailure {
        SpeedTestFailure(
            message: String(localized: "The speed test didn't finish within \(Words.duration(seconds))."),
            details: measured.isEmpty ? nil : String(localized: "Measured until then: \(Words.speedTest(measured))"),
            problem: .timedOut)
    }

    /// It ran, but said nothing about the ping or the speeds.
    static var noResult: SpeedTestFailure {
        SpeedTestFailure(message: String(localized: "The speed test ended without a result."), problem: .noResult)
    }

    /// Its status couldn't be read: nil when it was cancelled.
    static func couldntRead(_ outcome: ReadOutcome<SpeedTestStatus>) -> SpeedTestFailure? {
        switch outcome {
        case .value, .cancelled:
            nil
        case .connectionLost:
            SpeedTestFailure(message: String(localized: "Netzli lost the connection to the router."))
        case .hidden:
            SpeedTestFailure(message: String(localized: "This router has no speed test."))
        case .failed(let error):
            SpeedTestFailure(
                message: String(localized: "Netzli couldn't read how the speed test is going."),
                details: error?.description)
        }
    }
}
