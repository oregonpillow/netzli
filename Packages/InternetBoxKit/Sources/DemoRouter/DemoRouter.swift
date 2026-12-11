import Foundation
import InternetBoxKit

/// A simulated Internet Box for demo mode, previews and UI tests (02 › Demo).
///
/// It answers the reads recorded in its fixture file with the recorded answer to the same call (path, body by JSON
/// equality, and with or without the session: `Fixture.entry(for:)`). The household's router (`household(now:)`)
/// answers Live's reads from a simulation instead, so its counters move (`DemoTraffic`, 07 › P2.9). Changes apply to
/// the answers in memory, so reading again shows them, and a few reads are worked out from them, e.g. a device's
/// schedule (`DemoChanges`, 07 › P3.6). Anything else is `notAvailable`. It keeps every request, and tells reads from
/// changes, so tests can check that something only reads (07 › P1.11).
public actor DemoRouter: RouterConnection {
    /// The answers, with the changes made so far.
    public internal(set) var fixture: Fixture
    /// Every request, in order.
    public private(set) var requests: [RouterRequest] = []
    /// The traffic behind Live's reads; without it, the fixture answers them too.
    nonisolated let traffic: DemoTraffic?
    /// The demo's time now.
    let clock: @Sendable () -> Date
    /// Waits, while an event poll waits for the next event.
    let sleep: @Sendable (Duration) async throws -> Void
    /// The router's time zone: schedules and time limits go by its days (03 › Quirks to keep).
    let calendar: Calendar
    var channels: [Int: EventChannel] = [:]
    /// Until when the router's health was sent, on any channel: a new channel starts with what came since
    /// (`openChannel`).
    var healthSentUntil: Date?
    /// Channel IDs count up, as on the router (08 › H7).
    var lastChannel = 96

    /// How long a restart keeps the demo from answering.
    let restartDuration: TimeInterval
    /// While the router restarts: when it answers again.
    var restartingUntil: Date?
    /// When the router started, if the demo knows: its uptime counts from then. Without it, the uptime is the one
    /// recorded.
    var bootedAt: Date?
    /// The speed test that's running.
    var speedTest: SpeedTestRun?
    /// Overrides until a schedule next changes (`Scheduler:overrideState`), by the schedule's type and ID.
    var temporaryOverrides: [ScheduleKey: TemporaryOverride] = [:]

    public init(fixture: Fixture) {
        self.init(fixture: fixture, traffic: nil)
    }

    init(
        fixture: Fixture, traffic: DemoTraffic?, clock: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        calendar: Calendar = .current, restartDuration: TimeInterval = 30
    ) {
        self.fixture = fixture
        self.traffic = traffic
        self.clock = clock
        self.sleep = sleep
        self.calendar = calendar
        self.restartDuration = restartDuration
        if let traffic, let uptime = Self.recordedUptime(in: fixture) {
            bootedAt = traffic.start.addingTimeInterval(-TimeInterval(uptime))
        }
    }

    /// The router of a fixture file in this package's resources, e.g. "IB4-00".
    public init(model: String = "IB4-00") throws {
        self.init(fixture: try Self.bundledFixture(model: model))
    }

    /// Whether the demo's time runs, as in the household's router: then schedules and time limits go by it. Without
    /// it, the fixture's answers stay as recorded until something changes them.
    nonisolated var simulatesTime: Bool { traffic != nil }

    /// The router's uptime in the fixture, in seconds.
    static func recordedUptime(in fixture: Fixture) -> Int64? {
        fixture.entry(for: .sysbus("DeviceInfo:get").withoutLogin())?.answer?["status"]?["UpTime"]?.intValue
    }

    /// The answers recorded from a model of router, e.g. "IB4-00": `<model>.json`, which `tools/capture_fixtures.py`
    /// writes, with the entries of the `<model>-*.json` next to it. Those are recorded one call at a time with
    /// `ibox-probe call --record`, e.g. the Wi-Fi scans (`<model>-scan-0.json`), which the capture doesn't make, as it
    /// only reads.
    public static func bundledFixture(model: String = "IB4-00") throws -> Fixture {
        guard let url = Bundle.module.url(forResource: model, withExtension: "json", subdirectory: "Fixtures") else {
            throw RouterError.notAvailable("No demo answers for \(model).")
        }
        var fixture = try Fixture(data: Data(contentsOf: url))
        let more = (Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Fixtures") ?? [])
            .filter { $0.deletingPathExtension().lastPathComponent.hasPrefix("\(model)-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for url in more {
            fixture.entries += try Fixture(data: Data(contentsOf: url)).entries
        }
        return fixture
    }

    /// The requests that change something on a router (`isRead` is false).
    public var changes: [RouterRequest] {
        requests.filter { !Self.isRead($0) }
    }

    public func call(_ call: RouterCall) async throws -> RouterAnswer {
        requests.append(.call(call))
        try checkAnswering()
        guard Self.isRead(call) else {
            return try RouterAnswer(checking: try change(call))
        }
        if let traffic, let answer = try await liveAnswer(call, traffic: traffic) {
            return try RouterAnswer(checking: answer)
        }
        if let answer = try workedOut(call) {
            return try RouterAnswer(checking: answer)
        }
        guard let entry = fixture.entry(for: call) else {
            throw RouterError.notAvailable("The demo doesn't have \(call.urlPath) \(call.method).")
        }
        if let answer = entry.answer {
            return try RouterAnswer(checking: answer)
        }
        throw entry.error?.routerError ?? RouterError.notAvailable(call.method)
    }

    /// A made-up backup, base 64 text like the router's, which only the demo restores.
    public static let backup = Data(
        (Data("Netzli demo: the Müllers' router settings. Not a real configuration backup.".utf8)
            .base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]) + "\n").utf8)

    /// The backup (`backup`); other files aren't available.
    public func download(path: String) async throws -> Data {
        requests.append(.download(path: path))
        try checkAnswering()
        guard path == "/backup" else { throw RouterError.notAvailable("The demo has no file \(path).") }
        return Self.backup
    }

    /// A restore: the router's page for a file that's base 64 text, as the kit checks it, then a restart; for another
    /// file, a page without "restore-success", which the web page counts as a failure. The demo keeps its settings,
    /// whatever the file.
    public func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        requests.append(.upload(path: path, field: field, filename: filename, data: data))
        try checkAnswering()
        guard path == "/restore", field == "restore" else {
            throw RouterError.notAvailable("The demo can't take a file at \(path).")
        }
        guard (try? InternetBox.NMC.checkedBackup(data)) != nil else {
            return "<script>parent.fire('sah:models:System:state', 'restore-error');</script>"
        }
        _ = restart(reason: "Netzli", at: clock())
        return "<script>parent.fire('sah:models:System:state', 'restore-success');</script>"
    }

    /// Throws as for a router that can't be reached while it restarts.
    func checkAnswering() throws {
        guard let restartingUntil else { return }
        guard clock() >= restartingUntil else {
            throw RouterError.unreachable(underlying: URLError(.cannotConnectToHost))
        }
        self.restartingUntil = nil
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
