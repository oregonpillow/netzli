import Foundation
import InternetBoxKit
import Synchronization

/// A clock that only moves when a test moves it (04 › The engine: "test clocks in tests").
final class TestClock: Clock, Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    private struct Sleeper {
        var deadline: Instant
        var continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant(offset: .zero)
        var sleepers: [UUID: Sleeper] = [:]
        /// Sleepers cancelled before they were waiting.
        var cancelled: Set<UUID> = []
    }

    private let state = Mutex(State())

    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }

    /// Seconds since the clock started.
    var seconds: Double {
        let components = now.offset.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    /// How many tasks wait for the clock.
    var sleeping: Int { state.withLock { $0.sleepers.count } }

    /// The deadlines tasks wait for, in seconds from the start, soonest first.
    var deadlines: [Double] {
        state.withLock { state in
            state.sleepers.values.map(\.deadline.offset).sorted().map { Double($0.components.seconds) }
        }
    }

    func sleep(until deadline: Instant, tolerance: Duration? = nil) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let early: Result<Void, any Error>? = state.withLock { state in
                    if state.cancelled.remove(id) != nil { return .failure(CancellationError()) }
                    if deadline <= state.now { return .success(()) }
                    state.sleepers[id] = Sleeper(deadline: deadline, continuation: continuation)
                    return nil
                }
                if let early { continuation.resume(with: early) }
            }
        } onCancel: {
            let sleeper = state.withLock { state in
                let sleeper = state.sleepers.removeValue(forKey: id)
                if sleeper == nil { state.cancelled.insert(id) }
                return sleeper
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves the clock on, and wakes the tasks whose time has come.
    func advance(by duration: Duration) {
        let due = state.withLock { state in
            state.now = state.now.advanced(by: duration)
            let now = state.now
            let due = state.sleepers.filter { $0.value.deadline <= now }
            for id in due.keys { state.sleepers[id] = nil }
            return due.values.sorted { $0.deadline < $1.deadline }.map(\.continuation)
        }
        for continuation in due { continuation.resume() }
    }
}

/// Waits until `condition` holds, letting other tasks run; false after 5 s of real time.
func eventually(_ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(1))
    }
    return await condition()
}

/// A router for the engine's tests: it answers each function with a handler, keeps every request, and holds event
/// polls until the test sends events.
actor FakeRouter: RouterConnection {
    typealias Handler = @Sendable (RouterCall) throws -> JSONValue

    /// Every call, in order.
    private(set) var calls: [RouterCall] = []
    private var handlers: [String: Handler] = [:]
    private var channel = 0
    private var events: [JSONValue] = []
    private var waitingPoll: CheckedContinuation<Void, Never>?
    /// What the next polls answer instead of waiting: HTTP 500, as for a channel that's gone (08 › H7).
    private var failingPolls = 0

    init() {}

    /// A call's key: the path of a `/sysbus` call, e.g. "NeMo/Intf/veip0:getNetDevStats", or "service:method" of a
    /// `/ws` call, e.g. "Devices.Device.HGW:getEventLog".
    static func key(_ call: RouterCall) -> String {
        switch call.target {
        case .sysbus(let path): path
        case .ws(let service, let method): "\(service):\(method)"
        }
    }

    func on(_ key: String, _ handler: @escaping Handler) {
        handlers[key] = handler
    }

    /// Answers `key` with `status`.
    func answer(_ key: String, status: JSONValue) {
        handlers[key] = { _ in ["status": status] }
    }

    /// Answers `key` with an HTTP error.
    func fail(_ key: String, with error: RouterError) {
        handlers[key] = { _ in throw error }
    }

    /// The calls with this key.
    func count(_ key: String) -> Int {
        calls.filter { Self.key($0) == key }.count
    }

    var keys: [String] { calls.map(Self.key) }

    /// Sends events to the channel: the waiting poll answers with them.
    func push(_ events: [JSONValue]) {
        self.events += events
        waitingPoll?.resume()
        waitingPoll = nil
    }

    /// The next polls fail with HTTP 500, as for a channel that's gone.
    func failPolls(_ count: Int) {
        failingPolls += count
        waitingPoll?.resume()
        waitingPoll = nil
    }

    var isPolling: Bool { waitingPoll != nil }

    func call(_ call: RouterCall) async throws -> RouterAnswer {
        calls.append(call)
        switch Self.key(call) {
        case "eventmanager:open_channel":
            channel += 1
            return RouterAnswer(json: ["status": ["channelid": .int(Int64(channel)), "events": []]])
        case "eventmanager:get_events":
            if events.isEmpty, failingPolls == 0 {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { waitingPoll = $0 }
                } onCancel: {
                    Task { await self.cancelPoll() }
                }
            }
            try Task.checkCancellation()
            if failingPolls > 0 {
                failingPolls -= 1
                throw RouterError.rejected(httpStatus: 500, reasons: [])
            }
            defer { events = [] }
            return RouterAnswer(
                json: ["status": ["channelid": .int(Int64(channel)), "events": .array(events)]])
        default:
            guard let handler = handlers[Self.key(call)] else {
                throw RouterError.notAvailable("No answer for \(Self.key(call)).")
            }
            return try RouterAnswer(checking: handler(call))
        }
    }

    private func cancelPoll() {
        waitingPoll?.resume()
        waitingPoll = nil
    }

    func download(path: String) async throws -> Data {
        throw RouterError.notAvailable(path)
    }

    func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        throw RouterError.notAvailable(path)
    }
}
