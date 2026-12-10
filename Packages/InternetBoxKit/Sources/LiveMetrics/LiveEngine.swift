import Foundation
import InternetBoxKit
import os

/// Collects Live's data from the router (04 › The engine). Screens subscribe to the topics they show and get
/// snapshots; the engine reads only what at least one subscriber watches, and stops when the last one leaves.
public actor LiveEngine {
    /// The engine's work for its topics. One job serves every topic that needs it, e.g. S7 for `wifiDevices` and
    /// `device`.
    enum Job: Hashable, Sendable {
        /// S1 once, then S2.
        case internet
        /// S1 every 30 s, for Home.
        case internetHistory
        /// S3 of the main access points, and S4.
        case networks
        /// S3 of the guest access points.
        case guestNetworks
        /// S7, on every access point.
        case stations
        /// S6 once: then S7 adds the device's samples.
        case deviceHistory(String)
        /// S14.
        case portLinks
        /// S5.
        case portHistory(String)
        /// S8.
        case events
        /// S10.
        case temperatures
        /// S11.
        case radios
        /// S12.
        case fibre

        /// The source whose loss ends the job. Jobs that read several items mark each item instead, and a device's
        /// history always ends, so that S7 adds the device's samples without it.
        var source: LiveSource? {
            switch self {
            case .internet: .internetCounters
            case .internetHistory: .internetHistory
            case .portHistory(let port): .portHistory(port)
            case .events: .events
            case .temperatures: .temperatures
            case .fibre: .fibre
            case .networks, .guestNetworks, .stations, .deviceHistory, .portLinks, .radios: nil
            }
        }
    }

    /// What a job keeps from one read to the next.
    struct Progress {
        /// The items read since the job started, e.g. "veip0" or "wl0". The next sample of another starts a run: no
        /// speed is worked out across from before (04 › From counters to speeds).
        var started: Set<String> = []
        /// The history was read, or can't be (04 › The engine, *History first*).
        var hasHistory = false

        /// Whether a sample of `item` starts a run; from now on it doesn't.
        mutating func startsRun(_ item: String) -> Bool {
            started.insert(item).inserted
        }
    }

    /// What a failure means for reading (04 › The engine, *Errors*).
    enum Failure {
        /// "Not found" or "Permission denied": the source is gone for this session.
        case missing
        /// The router can't be reached, or refuses logins for a while: for the banner. Tried again later.
        case connection(RouterError)
        /// The password was refused, or the certificate failed: for the banner. Reading stops until the app connects
        /// again.
        case fatal(RouterError)
        case other
    }

    /// The router's `cpu` events come every 126 s, whatever the load (08 › H6).
    public static let cpuInterval = 126.0
    /// `sysinfo` events come every 5 s.
    public static let sysinfoInterval = 5.0
    /// The router's health, pushed through the event channel (S8).
    static let healthEvents: [JSONValue] = [
        ["service": "Devices.Device.HGW", "event": "sysinfo", "data": ["types": "sysinfo"]],
        ["service": "Devices.Device.HGW", "event": "cpu"],
    ]

    private static let logger = Logger(subsystem: "netzli", category: "live")

    let box: InternetBox
    let capabilities: Capabilities
    nonisolated let clock: EngineClock
    nonisolated let now: @Sendable () -> Date

    public private(set) var snapshot = LiveSnapshot()

    private struct Subscriber {
        var topics: Set<LiveTopic>
        var continuation: AsyncStream<LiveSnapshot>.Continuation
    }

    private var subscribers: [UUID: Subscriber] = [:]
    private var running: [Job: (id: UUID, task: Task<Void, Never>)] = [:]
    /// Jobs told to stop that haven't ended yet.
    private var stopping: [UUID: Task<Void, Never>] = [:]
    /// The phone's clock minus the router's, measured once per session.
    private var offset: Task<TimeInterval?, Never>?
    /// The ports with a link, from S14: their history is read (S5).
    private var portsWithLink: Set<String> = []
    /// The Wi-Fi devices whose history was read, or can't be: S7 adds their samples (04 › The engine, *History
    /// first*).
    private var devicesReady: Set<String> = []

    /// - Parameters:
    ///   - clock: for waiting, and for working out speeds; tests give a clock they move by hand.
    ///   - now: the wall clock, for drawing charts.
    public init<C: Clock>(
        box: InternetBox, capabilities: Capabilities, pace: LivePace = .normal, clock: C = ContinuousClock(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) where C.Duration == Duration {
        self.box = box
        self.capabilities = capabilities
        self.clock = EngineClock(clock)
        self.now = now
        snapshot.pace = pace
        snapshot.accessPoints = capabilities.accessPoints
    }

    /// Snapshots for these topics: the current one at once, then one after each change. Reading for them stops when
    /// the caller stops listening.
    public func subscribe(_ topics: Set<LiveTopic>) -> AsyncStream<LiveSnapshot> {
        if running.isEmpty { beginSession() }
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(
            of: LiveSnapshot.self, bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(id) }
        }
        subscribers[id] = Subscriber(topics: Set(topics.map(\.normalized)), continuation: continuation)
        snapshot.trim(now: now())
        continuation.yield(snapshot)
        reconcile()
        return stream
    }

    /// How often to read (01 › Settings, *Live updates*). Each job reads at the new pace after its current wait.
    public func setPace(_ pace: LivePace) {
        guard pace != snapshot.pace else { return }
        update { $0.pace = pace }
    }

    /// Ends every subscription and returns once nothing is read any more: before logging out, or when the app talks
    /// to another router.
    public func stop() async {
        let ending = subscribers.values.map(\.continuation)
        subscribers = [:]
        reconcile()
        for continuation in ending { continuation.finish() }
        await stopped()
        _ = await offset?.value
    }

    private func unsubscribe(_ id: UUID) {
        guard subscribers.removeValue(forKey: id) != nil else { return }
        reconcile()
    }

    /// Nothing is read: a new session measures the clock offset again (04 › *History and live on one chart*), and
    /// tries the sources that were gone again.
    private func beginSession() {
        offset = nil
        snapshot.unavailable = []
        snapshot.failure = nil
    }

    // MARK: - Jobs

    /// The topics at least one subscriber watches.
    var topics: Set<LiveTopic> {
        subscribers.values.reduce(into: []) { $0.formUnion($1.topics) }
    }

    /// The jobs the topics need.
    func jobs(for topics: Set<LiveTopic>) -> Set<Job> {
        var jobs: Set<Job> = []
        for topic in topics {
            switch topic {
            case .internet:
                jobs.insert(.internet)
            case .internetHistory:
                if !topics.contains(.internet) { jobs.insert(.internetHistory) }
            case .networks:
                jobs.formUnion([.networks, .guestNetworks])
            case .wifiDevices:
                jobs.insert(.stations)
            case .ports:
                jobs.insert(.portLinks)
                jobs.formUnion(portsWithLink.map(Job.portHistory))
            case .device(let mac, let connection):
                switch connection {
                case .wifi: jobs.formUnion([.deviceHistory(mac), .stations])
                case .ethernet(let port): jobs.insert(.portHistory(port))
                case .other: break
                }
            case .health:
                jobs.formUnion([.events, .temperatures])
            case .radios:
                jobs.insert(.radios)
            case .fibre:
                jobs.insert(.fibre)
            }
        }
        return jobs.filter { job in job.source.map { !snapshot.unavailable.contains($0) } ?? true }
    }

    /// Starts the jobs the topics need and stops the others. A job that's done stays until its topic goes, so it
    /// doesn't start again.
    private func reconcile() {
        let wanted = jobs(for: topics)
        for (job, entry) in running where !wanted.contains(job) {
            entry.task.cancel()
            stopping[entry.id] = entry.task
            running[job] = nil
            if case .deviceHistory(let mac) = job { devicesReady.remove(mac) }
        }
        for job in wanted where running[job] == nil {
            let id = UUID()
            let task = Task {
                await self.run(job)
                self.ended(id)
            }
            running[job] = (id, task)
        }
    }

    private func ended(_ id: UUID) {
        stopping[id] = nil
    }

    /// Waits until the jobs told to stop have ended: for tests.
    func stopped() async {
        while let entry = stopping.first {
            await entry.value.value
            stopping[entry.key] = nil
        }
    }

    /// The jobs started for the topics: for tests.
    var runningJobs: Set<Job> { Set(running.keys) }

    /// Runs a job until it's stopped or done: a job that reads once is done after it worked, and a job whose sources
    /// are all gone is done too. Failures are tried again after 2, 4, 8, 16, then every 30 s (04 › The engine,
    /// *Errors*).
    private func run(_ job: Job) async {
        if job == .events { return await runEvents() }
        var progress = Progress()
        var failures = 0
        var reads = 0
        while !Task.isCancelled {
            do {
                try await perform(job, &progress)
                failures = 0
                reads += 1
                if snapshot.failure != nil { update { $0.failure = nil } }
            } catch is Done {
                return
            } catch {
                if Task.isCancelled { return }
                guard handle(error, of: job) else { return }
                failures += 1
            }
            guard let wait = failures > 0 ? Self.backoff(failures) : wait(after: job, reads: reads) else { return }
            do {
                try await clock.sleep(.seconds(wait))
            } catch {
                return
            }
        }
    }

    /// Notes a failure. False when the job should stop.
    private func handle(_ error: any Error, of job: Job) -> Bool {
        switch Self.classify(error) {
        case .missing:
            if let source = job.source { markUnavailable(source, because: error) }
            return false
        case .connection(let error):
            update { $0.failure = error }
            return true
        case .fatal(let error):
            Self.logger.notice("Live stops: \(error.description, privacy: .public)")
            update { $0.failure = error }
            return false
        case .other:
            Self.logger.error("Live couldn't read \(job.name, privacy: .public): \(error.localizedDescription)")
            return true
        }
    }

    /// Thrown by a job that has nothing left to read.
    struct Done: Error {}

    static func classify(_ error: any Error) -> Failure {
        guard let error = error as? RouterError else { return .other }
        switch error {
        case .notAvailable, .notPermitted: return .missing
        case .unreachable, .loginBlocked: return .connection(error)
        case .wrongPassword, .certificate: return .fatal(error)
        case .rejected, .invalidInput, .unexpectedAnswer: return .other
        }
    }

    /// The wait after `failures` failures in a row: 2, 4, 8, 16, then 30 s.
    static func backoff(_ failures: Int) -> Double {
        min(30, 2 * pow(2, Double(max(0, failures - 1))))
    }

    /// The counters without history (S3, S4, S7) are read a second time this many seconds after the first, so that
    /// their first speed doesn't wait a whole interval (04 › The engine, *First speeds*).
    static let firstPair = 2.0

    /// Seconds until a job reads again after `reads` reads: at the pace, except right after the first read of the
    /// counters without history.
    func wait(after job: Job, reads: Int) -> Double? {
        guard let interval = interval(job) else { return nil }
        guard reads == 1, [.networks, .guestNetworks, .stations].contains(job) else { return interval }
        return min(Self.firstPair, interval)
    }

    /// Seconds between a job's reads at the current pace (04 › Paces); nil for a job that reads once.
    func interval(_ job: Job) -> Double? {
        let pace = snapshot.pace
        switch job {
        case .deviceHistory, .events: return nil
        case .internetHistory: return 30
        case .internet: return pace.internetInterval
        case .networks, .guestNetworks: return pace.networksInterval
        case .stations: return pace.stationsInterval
        case .portHistory: return 15
        case .portLinks: return 60
        case .temperatures, .fibre: return pace == .gentle ? 60 : 30
        case .radios: return pace.radiosInterval
        }
    }

    // MARK: - Reading

    private func perform(_ job: Job, _ progress: inout Progress) async throws {
        try Task.checkCancellation()
        switch job {
        case .internet:
            try await readInternet(&progress)
        case .internetHistory:
            guard capabilities.line.interface != nil else { throw Done() }
            try await readInternetHistory()
        case .networks:
            try await readNetworks(guest: false, &progress)
        case .guestNetworks:
            try await readNetworks(guest: true, &progress)
        case .stations:
            try await readStations(&progress)
        case .deviceHistory(let mac):
            do {
                try await readDeviceHistory(mac)
            } catch {
                try historyFailed(error, source: .deviceHistory(mac))
            }
            if !Task.isCancelled { devicesReady.insert(mac) }
        case .portLinks:
            try await readPortLinks(&progress)
        case .portHistory(let port):
            try await readPortHistory(port)
        case .temperatures:
            let sensors = TemperatureSensor.list(in: try await box.temperature.sensor().body)
            update { $0.temperatures = sensors }
        case .radios:
            try await readRadios(&progress)
        case .fibre:
            guard capabilities.line.kind == .fibre else { throw Done() }
            let line = FibreLine(json: try await box.sysbus.veip().body)
            update { $0.fibre = line }
        case .events:
            break
        }
    }

    /// S1 once, then S2 (04 › The engine, *History first*).
    private func readInternet(_ progress: inout Progress) async throws {
        guard let interface = capabilities.line.interface else {
            update { $0.unavailable.formUnion([.internetHistory, .internetCounters]) }
            throw Done()
        }
        if !progress.hasHistory {
            do {
                try await readInternetHistory()
            } catch {
                try historyFailed(error, source: .internetHistory)
            }
            progress.hasHistory = true
        }
        let box = box
        let (read, at) = try await timed { try await Self.netDevStats(interface, box: box) }
        guard let stats = read else {
            progress.started.remove(interface)
            return
        }
        guard let counters = CounterSource.internet.counters(stats) else {
            throw RouterError.unexpectedAnswer("No counters for \(interface).")
        }
        let point = Series<Counters>.Point(at: at, interval: interval(.internet) ?? 2, value: counters)
        let startsRun = progress.startsRun(interface)
        update { $0.internet.add(point, startsRun: startsRun) }
    }

    private func readInternetHistory() async throws {
        guard let interface = capabilities.line.interface, !snapshot.unavailable.contains(.internetHistory) else {
            return
        }
        try Task.checkCancellation()
        let offset = await clockOffset()
        let samples = EventLogSample.list(in: try await box.devices.networkXT().body, interface: interface)
        update { $0.internet.addHistory(samples.map { .init($0, source: .internet, offset: offset) }) }
    }

    /// S3 for each main access point, and S4; or S3 for each guest access point.
    private func readNetworks(guest: Bool, _ progress: inout Progress) async throws {
        let accessPoints = capabilities.accessPoints.filter { $0.isGuest == guest }.map(\.name)
        let names = (guest ? accessPoints : accessPoints + ["bridge"])
            .filter { !snapshot.unavailable.contains(.interface($0)) }
        guard !names.isEmpty else { throw Done() }
        let box = box
        let results = await readEach(names) { name in try await Self.netDevStats(name, box: box) }
        let interval = interval(guest ? .guestNetworks : .networks) ?? 5
        try gather(results, source: LiveSource.interface, progress: &progress) { snapshot, name, stats, at, startsRun in
            let source: CounterSource = name == "bridge" ? .bridge : .accessPoint
            guard let stats, let counters = source.counters(stats) else { return }
            snapshot.interfaces[name, default: Series()]
                .add(.init(at: at, interval: interval, value: counters), startsRun: startsRun)
        }
        // An access point without counters now starts a new run when they're back.
        for (name, result) in results {
            if case .success((nil, _)) = result { progress.started.remove(name) }
        }
    }

    /// An interface's counters (S2, S3, S4), or nil while it has none: an Internet Box 5 Pro has none for an access
    /// point that's off, nor for the fibre without a connection. It answers with "not found" then, error 196618 "Intf
    /// not bound to any NetDev.Link", so Live keeps reading it, for when it's back. (pyinternetbox's metrics.py:
    /// net_dev_stats)
    static func netDevStats(_ interface: String, box: InternetBox) async throws -> NetDevStats? {
        do {
            return NetDevStats(json: try await box.sysbus.netDevStats(interface: interface).body)
        } catch RouterError.notAvailable(let reason) where reason.contains("not bound to any NetDev") {
            return nil
        }
    }

    /// S7 on each access point, the guest ones too: every device's speed, and the watched devices' speed and signal.
    private func readStations(_ progress: inout Progress) async throws {
        let points = capabilities.accessPoints.filter {
            InternetBox.WiFi.isInterfaceName($0.name)
                && !snapshot.unavailable.contains(.stations($0.name))
        }
        guard !points.isEmpty else { throw Done() }
        let box = box
        let results = await readEach(points.map(\.name)) { name in
            StationStats.list(in: try await box.wifi.stationStats(accessPoint: name).body)
        }
        let bands = Dictionary(points.map { ($0.name, $0.band) }, uniquingKeysWith: { first, _ in first })
        let ready = devicesReady
        let interval = interval(.stations) ?? 5
        try gather(results, source: LiveSource.stations, progress: &progress) { snapshot, name, list, at, startsRun in
            for stats in list where stats.isActive {
                snapshot.add(
                    stats, accessPoint: name, band: bands[name] ?? nil, at: at, interval: interval,
                    startsRun: startsRun, toDevice: ready.contains(stats.mac))
            }
        }
    }

    /// S6.
    private func readDeviceHistory(_ mac: String) async throws {
        guard !snapshot.unavailable.contains(.deviceHistory(mac)) else { return }
        try Task.checkCancellation()
        let offset = await clockOffset()
        let samples = EventLogSample.list(in: try await box.events.log(mac: mac).body)
        update { $0.addHistory(samples, device: mac, offset: offset) }
    }

    /// S14 for each port. A port that gained or lost its link starts or stops reading its history.
    private func readPortLinks(_ progress: inout Progress) async throws {
        let names = capabilities.ethernetPorts.filter { !snapshot.unavailable.contains(.port($0)) }
        guard !names.isEmpty else { throw Done() }
        let box = box
        let results = await readEach(names) { name in
            guard let number = EthernetPortStatus.number(of: name) else { throw RouterError.notAvailable(name) }
            return EthernetPortStatus(name: name, json: try await box.lan.ethernetPort(number).body)
        }
        try gather(results, source: LiveSource.port, progress: &progress) { snapshot, name, status, _, _ in
            snapshot.ports[name, default: LiveSnapshot.Port()].status = status
        }
        let withLink = Set(snapshot.ports.filter { $0.value.status?.isUp == true }.keys)
        guard withLink != portsWithLink else { return }
        portsWithLink = withLink
        reconcile()
    }

    /// S5: the whole log again, keeping the samples newer than the last one (04 › The engine, *History again*).
    private func readPortHistory(_ port: String) async throws {
        let offset = await clockOffset()
        let samples = EventLogSample.list(in: try await box.events.log(mac: port).body)
        update { snapshot in
            snapshot.ports[port, default: LiveSnapshot.Port()].traffic
                .addHistory(samples.map { .init($0, source: .ethernetPort, offset: offset) })
        }
    }

    /// S11 for each radio.
    private func readRadios(_ progress: inout Progress) async throws {
        let names = Set(capabilities.accessPoints.compactMap(\.radio)).sorted()
            .filter { !snapshot.unavailable.contains(.radio($0)) }
        guard !names.isEmpty else { throw Done() }
        let box = box
        let results = await readEach(names) { name in
            RadioStatus(json: try await box.wifi.radio(name).body)
        }
        try gather(results, source: LiveSource.radio, progress: &progress) { snapshot, name, status, _, _ in
            snapshot.radios[name] = status
        }
    }

    /// A history that couldn't be read before the live samples (04 › The engine, *History first*): a lost
    /// connection fails the read, so both are tried again. Otherwise the live samples start without it.
    private func historyFailed(_ error: any Error, source: LiveSource) throws {
        if Task.isCancelled { throw CancellationError() }
        switch Self.classify(error) {
        case .connection, .fatal:
            throw error
        case .missing:
            markUnavailable(source, because: error)
        case .other:
            Self.logger.error("Live couldn't read a history: \(error.localizedDescription)")
        }
    }

    // MARK: - Events (S8)

    /// Keeps an event channel open for the router's health. It polls again as soon as the router answers, as the
    /// router closes a channel that isn't polled for 10 s (08 › H7); stopping, it just stops polling. A poll on a
    /// channel that's gone fails (HTTP 500, also after a new login): a new channel is opened at once, then after a
    /// growing wait if that fails too.
    private func runEvents() async {
        var failures = 0
        while !Task.isCancelled {
            do {
                let offset = await clockOffset()
                let opened = EventBatch(answer: try await box.events.openChannel(events: Self.healthEvents))
                guard let id = opened.channelID else {
                    throw RouterError.unexpectedAnswer("The router opened no event channel.")
                }
                received(opened.events, offset: offset)
                while !Task.isCancelled {
                    let batch = EventBatch(answer: try await box.events.poll(id: id))
                    failures = 0
                    if snapshot.failure != nil { update { $0.failure = nil } }
                    received(batch.events, offset: offset)
                }
            } catch {
                if Task.isCancelled { return }
                guard handle(error, of: .events) else { return }
                failures += 1
                guard failures > 1 else { continue }
                do {
                    try await clock.sleep(.seconds(Self.backoff(failures - 1)))
                } catch {
                    return
                }
            }
        }
    }

    private func received(_ events: [RouterEvent], offset: TimeInterval) {
        guard !events.isEmpty else { return }
        update { snapshot in
            for event in events {
                if let info = event.systemInfo {
                    snapshot.systemInfo = info
                    if let time = info.timestamp {
                        if let load = info.load1 {
                            snapshot.load.add(
                                .init(routerTime: time, interval: Self.sysinfoInterval, offset: offset, value: load),
                                startsRun: false)
                        }
                        if let used = info.memoryUsedFraction {
                            snapshot.memory.add(
                                .init(routerTime: time, interval: Self.sysinfoInterval, offset: offset, value: used),
                                startsRun: false)
                        }
                    }
                }
                if let cpu = event.cpu {
                    snapshot.cpu = cpu
                    if let busy = cpu.all?.busy, let time = cpu.all?.timestamp {
                        snapshot.cpuBusy.add(
                            .init(routerTime: time, interval: Self.cpuInterval, offset: offset, value: Double(busy)),
                            startsRun: false)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    /// The phone's clock minus the router's, measured once per session; 0 if the router's clock can't be read.
    private func clockOffset() async -> TimeInterval {
        let task: Task<TimeInterval?, Never>
        if let offset {
            task = offset
        } else {
            let box = box
            task = Task {
                let sent = self.now()
                guard let answer = try? await box.sysbus.time(), let routerTime = RouterClock.date(in: answer.body)
                else { return nil }
                return ClockOffset.measure(sent: sent, received: self.now(), routerTime: routerTime)
            }
            offset = task
        }
        guard let measured = await task.value else {
            if offset == task { offset = nil }
            return 0
        }
        return measured
    }

    nonisolated func moment() -> Moment {
        Moment(time: clock.seconds(), date: now())
    }

    /// Reads once, with the moment of the answer: halfway between sending the request and receiving the answer.
    private func timed<Value: Sendable>(
        _ read: @Sendable () async throws -> Value
    ) async throws -> (Value, Moment) {
        try Task.checkCancellation()
        let sent = moment()
        let value = try await read()
        return (value, Moment.halfway(sent, moment()))
    }

    /// Reads each item at once (the connection sends 3 at a time), with the moment of each answer.
    private func readEach<Value: Sendable>(
        _ names: [String], _ read: @escaping @Sendable (String) async throws -> Value
    ) async -> [(name: String, result: Result<(Value, Moment), any Error>)] {
        await withTaskGroup(of: (String, Result<(Value, Moment), any Error>).self) { group in
            for name in names {
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        let sent = self.moment()
                        let value = try await read(name)
                        return (name, .success((value, Moment.halfway(sent, self.moment()))))
                    } catch {
                        return (name, .failure(error))
                    }
                }
            }
            var results: [(name: String, result: Result<(Value, Moment), any Error>)] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.name < $1.name }
        }
    }

    /// Uses what each item gave, with whether its sample starts a run, and stops reading the items that are gone
    /// ("not found", "Permission denied"). Throws when no item could be read, so the job waits longer before trying
    /// again; one item failing alone is only logged, so the others keep their pace.
    private func gather<Value>(
        _ results: [(name: String, result: Result<(Value, Moment), any Error>)], source: (String) -> LiveSource,
        progress: inout Progress, _ use: (inout LiveSnapshot, String, Value, Moment, Bool) -> Void
    ) throws {
        var values: [(name: String, value: Value, at: Moment, startsRun: Bool)] = []
        var gone: [String] = []
        var failure: (any Error)?
        for (name, result) in results {
            switch result {
            case .success(let (value, at)):
                values.append((name, value, at, progress.startsRun(name)))
            case .failure(let error):
                if case .missing = Self.classify(error) {
                    Self.logger.notice("Live stops reading \(name): \(error.localizedDescription)")
                    gone.append(name)
                } else {
                    failure = failure ?? error
                }
            }
        }
        update { snapshot in
            for item in values { use(&snapshot, item.name, item.value, item.at, item.startsRun) }
            for name in gone { snapshot.unavailable.insert(source(name)) }
        }
        guard let failure else { return }
        if values.isEmpty { throw failure }
        Self.logger.error("Live couldn't read an item: \(failure.localizedDescription)")
    }

    private func markUnavailable(_ source: LiveSource, because error: any Error) {
        Self.logger.notice("Live stops reading \(String(describing: source)): \(error.localizedDescription)")
        update { $0.unavailable.insert(source) }
    }

    /// Changes the snapshot and sends it to every subscriber.
    private func update(_ change: (inout LiveSnapshot) -> Void) {
        change(&snapshot)
        let date = now()
        snapshot.date = date
        snapshot.trim(now: date)
        for subscriber in subscribers.values { subscriber.continuation.yield(snapshot) }
    }
}

extension LiveEngine.Job {
    /// For logs, without MAC addresses.
    var name: String {
        switch self {
        case .internet: "internet"
        case .internetHistory: "internet history"
        case .networks: "networks"
        case .guestNetworks: "guest networks"
        case .stations: "Wi-Fi devices"
        case .deviceHistory: "a device's history"
        case .portLinks: "ports"
        case .portHistory(let port): "\(port)'s history"
        case .events: "events"
        case .temperatures: "temperatures"
        case .radios: "radios"
        case .fibre: "fibre"
        }
    }
}

/// The engine's clock: waiting, and seconds that never jump (04 › From counters to speeds).
struct EngineClock: Sendable {
    let sleep: @Sendable (Duration) async throws -> Void
    let seconds: @Sendable () -> Double

    init<C: Clock>(_ clock: C) where C.Duration == Duration {
        let start = clock.now
        sleep = { duration in try await clock.sleep(until: clock.now.advanced(by: duration), tolerance: nil) }
        seconds = {
            let elapsed = start.duration(to: clock.now).components
            return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        }
    }
}
