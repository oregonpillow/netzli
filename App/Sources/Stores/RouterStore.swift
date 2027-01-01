import Foundation
import InternetBoxKit
import LiveMetrics
import os

/// The active router (02 › The app): the connection and its state, the profile, the capabilities, and what Home shows.
/// The other stores (`devices`, `wifi`, `more`, `speedTest`, `live`) read through it.
@MainActor
@Observable
final class RouterStore {
    private static let logger = Logger(subsystem: "netzli", category: "router")
    /// The longest wait between tries while the router is busy.
    static let longestBackoff: TimeInterval = 60

    private(set) var profile: RouterProfile
    private(set) var state: ConnectionState {
        didSet {
            if let kind = state.problem, kind != oldValue.problem { problems?.note(.connection, kind) }
        }
    }
    private(set) var capabilities: Capabilities?
    private(set) var isRefreshing = false
    /// When the router last answered a refresh.
    private(set) var lastRefresh: Date?

    // Home (01 › Home)
    var info: Loaded<DeviceInfo>
    var wan: Loaded<WANStatus>
    var nmcStatus: Loaded<NMCStatus>
    var conflicts: Loaded<[IPConflict]>
    var bootHistory: Loaded<[BootRecord]>
    var sensors: Loaded<[TemperatureSensor]>
    var mitigation: Loaded<ThermalMitigation>
    var memory: Loaded<MemoryStatus>
    var fibre: Loaded<FibreLine>

    let devices: DevicesStore
    let wifi: WiFiStore
    let more: MoreStore
    let speedTest: SpeedTestStore
    let live: LiveStore
    /// Runs every change on this router (01 › Safety).
    let changes: ChangeCoordinator

    @ObservationIgnored private(set) var link: RouterLink
    @ObservationIgnored private weak var app: AppModel?
    /// Where what goes wrong is noted, for problem reports (02 › Problem reports): the app's, or the demo's.
    @ObservationIgnored var problems: ProblemLog?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var presenceTask: Task<Void, Never>?
    @ObservationIgnored private var busyTries = 0

    init(profile: RouterProfile, link: RouterLink, snapshot: Snapshot? = nil, app: AppModel? = nil) {
        self.profile = profile
        self.link = link
        self.app = app
        problems = app.map { link.isDemo ? $0.demoProblems : $0.problems }
        state = link.isDemo ? .demo : .connecting
        capabilities = snapshot?.capabilities
        info = Loaded(snapshot?.info)
        wan = Loaded(snapshot?.wan)
        nmcStatus = Loaded(snapshot?.nmcStatus)
        conflicts = Loaded(snapshot?.conflicts)
        bootHistory = Loaded(snapshot?.bootHistory)
        sensors = Loaded(snapshot?.sensors)
        mitigation = Loaded(snapshot?.mitigation)
        memory = Loaded(snapshot?.memory)
        fibre = Loaded(snapshot?.fibre)
        devices = DevicesStore(snapshot: snapshot)
        wifi = WiFiStore(snapshot: snapshot)
        more = MoreStore(
            snapshot: snapshot,
            vpnConfigurations: VPNConfigurations(
                storage: link.isDemo ? nil : app?.storage, serialNumber: profile.serialNumber))
        speedTest = SpeedTestStore(
            results: link.isDemo ? [] : app?.storage.loadSpeedTests(serialNumber: profile.serialNumber) ?? [])
        live = LiveStore(pace: app?.livePace ?? .normal)
        changes = ChangeCoordinator()
        devices.router = self
        wifi.router = self
        more.router = self
        speedTest.router = self
        live.router = self
        changes.router = self
        if profile.passwordNeeded { state = .wrongPassword }
    }

    var name: String { profile.name }
    var isDemo: Bool { link.isDemo }
    var box: InternetBox { InternetBox(connection: link.connection) }

    // MARK: - Refreshing

    /// Reads what Home, Devices and Wi-Fi show: on appear, on pull-to-refresh and when the app comes back to the
    /// foreground (02 › The app). A refresh that's running is joined, not started again.
    func refresh() async {
        if let refreshTask {
            await refreshTask.value
            return
        }
        let task = Task { await performRefresh() }
        refreshTask = task
        isRefreshing = true
        await task.value
        refreshTask = nil
        isRefreshing = false
    }

    private func performRefresh() async {
        // A change waits for the router, and reads everything again once it answers.
        guard !state.expectsDisconnection else { return }
        retryTask?.cancel()
        if !isDemo {
            if case .loginBlocked(let until) = state, until > .now { return }
            if state != .connected { state = .connecting }
            guard await checkPresence() else { return }
            if profile.passwordNeeded {
                state = .wrongPassword
                return
            }
            await learnHomeAddress()
            guard state.allowsReads, presenceTask == nil else { return }
        } else {
            let found = await read("devices.info") { DeviceInfo(json: try await $0.devices.info().body) }
            info.apply(found)
        }
        await probeCapabilitiesIfNeeded()
        guard state.allowsReads, presenceTask == nil else { return }
        async let home: Void = refreshHome()
        async let devices: Void = devices.refresh()
        async let wifi: Void = wifi.refresh()
        _ = await (home, devices, wifi)
        // A read that lost the connection starts a presence check, which sets the state when it's done.
        guard state.allowsReads, presenceTask == nil else { return }
        if !isDemo { state = .connected }
        busyTries = 0
        lastRefresh = .now
        profile.lastSeen = .now
        profile.firmware = info.value?.softwareVersion ?? profile.firmware
        profile.model = info.value?.modelName ?? profile.model
        saveProfile()
        saveSnapshot()
    }

    /// Asks who's there before logging in (02 › Discovery): at the router's home address, if it's known, and at its
    /// saved address, both at once. The home address wins when the router answers there. False when it isn't this
    /// router: the state says what answered at the saved address.
    private func checkPresence() async -> Bool {
        let link = link
        let address = profile.address
        let home = profile.homeAddress.flatMap { $0 == address ? nil : $0 }
        async let atHome = Self.probe(link, at: home)
        async let atAddress = link.probe(address)
        if let home, case .internetBox(let found, _) = await atHome, found.serialNumber == profile.serialNumber {
            move(to: home)
            info.apply(.value(found))
            return true
        }
        let found = await atAddress
        // A change cut the connection on purpose meanwhile: it waits for the router itself.
        guard !state.expectsDisconnection else { return false }
        switch found {
        case .internetBox(let found, _):
            guard found.serialNumber == profile.serialNumber else {
                await foundOtherRouter(found)
                return false
            }
            move(to: address)
            info.apply(.value(found))
            return true
        case .untrustedCertificate(let details):
            state = .certificateFailed(details)
            return false
        case .nothing:
            state = .notAtHome
            return false
        }
    }

    private nonisolated static func probe(
        _ link: RouterLink, at address: RouterAddress?
    ) async -> Discovery.ProbeResult {
        guard let address else { return .nothing }
        return await link.probe(address)
    }

    /// Learns the router's home address (`nmc.lan_ip`) while it's reached elsewhere, and moves there when the router
    /// answers. By its name, a Pi-hole or a public DNS server sends the app to Swisscom's public address, where the
    /// router's bigger answers stall over IPv6 (02 › Discovery). Skipped when the saved address is already on a private
    /// network; a home address it already knows isn't asked again.
    private func learnHomeAddress() async {
        guard link.address == profile.address, !(IPv4Address(profile.address.host)?.isPrivate ?? false) else { return }
        let lan = await read("nmc.lan_ip") { LANAddress(json: try await $0.nmc.lanIP().body) }
        guard case .value(let found) = lan, let ip = found.address.flatMap(IPv4Address.init), ip.isPrivate,
            let home = try? RouterAddress(ip.description), home != profile.homeAddress
        else { return }
        profile.homeAddress = home
        saveProfile()
        guard case .internetBox(let there, _) = await link.probe(home), there.serialNumber == profile.serialNumber
        else {
            return
        }
        move(to: home)
    }

    /// Talks to the router at `address` from now on. The old connection logs out in the background, as its address
    /// may no longer answer, once Live has stopped reading through it.
    private func move(to address: RouterAddress) {
        guard link.address != address else { return }
        let old = link
        link = link.moved(address)
        Task {
            await live.restart()
            await old.logout()
        }
        let which = address == profile.homeAddress ? "home" : "saved"
        Self.logger.notice("Talking to the router at its \(which, privacy: .public) address")
    }

    private func foundOtherRouter(_ found: DeviceInfo) async {
        if let app, app.switchToSavedRouter(found) { return }
        state = .differentRouter(found)
    }

    private func probeCapabilitiesIfNeeded() async {
        guard capabilities?.needsRefresh(firmware: info.value?.softwareVersion) ?? true else { return }
        do {
            capabilities = try await Capabilities.probe(box)
            await live.restart()
        } catch let error as RouterError {
            connectionFailed(error)
        } catch {
            Self.logger.notice("Capabilities: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func refreshHome() async {
        async let wanStatus = read("nmc.wan_status") { WANStatus(json: try await $0.nmc.wanStatus(details: true).body) }
        async let status = read("nmc.status") { NMCStatus(json: try await $0.nmc.status().body) }
        async let conflicts = read("nmc.ip_conflicts") { IPConflict.list(in: try await $0.nmc.ipConflicts().body) }
        async let history = read("nmc.reboot_history") { BootRecord.history(in: try await $0.nmc.rebootHistory().body) }
        async let sensors = read("temperature.sensor") {
            TemperatureSensor.list(in: try await $0.temperature.sensor().body)
        }
        async let mitigation = read("mitigation.status") {
            ThermalMitigation(json: try await $0.mitigation.status().body)
        }
        async let memory = read("devices.memory_status") {
            MemoryStatus(json: try await $0.devices.memoryStatus().body)
        }
        async let fibre = readFibre()
        let results = await (wanStatus, status, conflicts, history, sensors, mitigation, memory, fibre)
        wan.apply(results.0)
        nmcStatus.apply(results.1)
        self.conflicts.apply(results.2)
        bootHistory.apply(results.3)
        self.sensors.apply(results.4)
        self.mitigation.apply(results.5)
        self.memory.apply(results.6)
        self.fibre.apply(results.7)
        noteForAlerts(wan: results.0, conflicts: results.2, history: results.3)
    }

    /// Notes what the alerts compare, as background refresh does, so what the app has shown isn't announced later
    /// (06 › Alerts). Only what was read now: a value from the cache may be older than what's known.
    private func noteForAlerts(
        wan: ReadOutcome<WANStatus>, conflicts: ReadOutcome<[IPConflict]>, history: ReadOutcome<[BootRecord]>
    ) {
        var reading = AlertReading()
        if case .value(let wan) = wan { reading.wan = wan }
        if case .value(let conflicts) = conflicts { reading.conflicts = conflicts }
        if case .value(let history) = history, let current = history.last {
            reading.bootCounter = Int64(current.number)
            reading.bootHistory = history
        }
        _ = AlertCheck.compare(reading, with: &profile, kinds: [])
    }

    /// The fibre line, only on fibre: DSL routers don't have it.
    private func readFibre() async -> ReadOutcome<FibreLine> {
        if let kind = capabilities?.line.kind, kind != .fibre { return .hidden }
        return await read("sysbus.veip") { FibreLine(json: try await $0.sysbus.veip().body) }
    }

    // MARK: - Reading

    /// Reads something for a section, and sorts out what a failure means for it (01 › *When something's missing*):
    /// a lost connection goes to the banner, a missing function hides the section, anything else is "Couldn't
    /// update".
    ///
    /// - Parameter function: the function's name in 05, e.g. "nmc.wan_status": it's noted as missing after a 404.
    func read<Value: Sendable>(
        _ function: String, _ operation: @escaping @Sendable (InternetBox) async throws -> Value
    ) async -> ReadOutcome<Value> {
        if let capabilities, !capabilities.has(function) { return .hidden }
        guard state.allowsReads else { return .connectionLost }
        let box = box
        do {
            return .value(try await operation(box))
        } catch is CancellationError {
            return .cancelled
        } catch let error as RouterError {
            switch error {
            case .unreachable, .certificate, .wrongPassword, .loginBlocked:
                connectionFailed(error)
                return .connectionLost
            case .notAvailable, .notPermitted:
                Self.logger.notice(
                    "\(function, privacy: .public) isn't available: \(error.description, privacy: .public)")
                // A function the router doesn't have is in the capabilities; one it refuses goes to the reports.
                if case .notPermitted = error { problems?.note(.read, function: function, error: error) }
                if capabilities?.has(function) == true, Capabilities.marksMissing(function) {
                    capabilities?.noteNotAvailable(function)
                }
                return .hidden
            case .rejected, .invalidInput, .unexpectedAnswer:
                Self.logger.error("\(function, privacy: .public) failed: \(error.description, privacy: .public)")
                problems?.note(.read, function: function, error: error)
                return .failed(error)
            }
        } catch {
            if Task.isCancelled { return .cancelled }
            Self.logger.error("\(function, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            problems?.note(.read, function: function, error: error)
            return .failed(nil)
        }
    }

    /// The connection as a whole failed: the banner says why (01 › *Connection states*). Not while a change cut the
    /// connection on purpose: it waits for the router itself.
    func connectionFailed(_ error: RouterError) {
        guard !isDemo, !state.expectsDisconnection else { return }
        switch error {
        case .wrongPassword:
            state = .wrongPassword
            if !profile.passwordNeeded {
                profile.passwordNeeded = true
                saveProfile()
            }
        case .loginBlocked(let seconds):
            let until = Date.now.addingTimeInterval(TimeInterval(seconds))
            state = .loginBlocked(until: until)
            retry(after: TimeInterval(seconds) + 1)
        case .certificate:
            state = .certificateFailed(nil)
            Task {
                let details = await link.certificateFailure()
                if case .certificateFailed = state { state = .certificateFailed(details) }
            }
        case .unreachable(let underlying):
            let code = (underlying as NSError).code
            Self.logger.notice("\(error.description, privacy: .public) (\(code, privacy: .public))")
            problems?.note(.connection, error: error)
            checkWhyUnreachable()
        case .notPermitted, .notAvailable, .rejected, .invalidInput, .unexpectedAnswer:
            break
        }
    }

    /// Not at home, or busy? (02 › Discovery): ask who answers at the address the connection uses.
    private func checkWhyUnreachable() {
        guard presenceTask == nil else { return }
        presenceTask = Task {
            defer { presenceTask = nil }
            let found = await link.probe(link.address)
            guard !Task.isCancelled, !state.expectsDisconnection else { return }
            switch found {
            case .internetBox(let found, _) where found.serialNumber == profile.serialNumber:
                busyTries += 1
                let wait = min(Self.longestBackoff, 5 * pow(2, Double(busyTries - 1)))
                state = .busy(retryAt: .now.addingTimeInterval(wait))
                retry(after: wait)
            case .internetBox(let found, _):
                await foundOtherRouter(found)
            case .untrustedCertificate(let details):
                state = .certificateFailed(details)
            case .nothing:
                state = .notAtHome
            }
        }
    }

    private func retry(after seconds: TimeInterval) {
        retryTask?.cancel()
        retryTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    // MARK: - Changes

    /// A change cuts this iPhone off, as its question said (01 › Safety): until `endExpectedDisconnection(reached:)`,
    /// the banner says so, nothing is read, and a lost connection isn't a problem.
    func expectDisconnection(restart: Bool) {
        retryTask?.cancel()
        presenceTask?.cancel()
        presenceTask = nil
        state = restart ? .restarting : .reconnecting
    }

    /// The wait for the router is over: it answers again, or it didn't in time, and the banner says why. Live carries
    /// on by itself: it opens a new event channel when the old one is gone (04 › The engine).
    func endExpectedDisconnection(reached: Bool) {
        guard state.expectsDisconnection else { return }
        if isDemo {
            state = .demo
        } else if reached {
            state = .connected
        } else {
            state = .connecting
            checkWhyUnreachable()
        }
    }

    /// Whether this router answers at the connection's address, without the password (02 › Discovery).
    func answersAgain() async -> Bool {
        guard case .internetBox(let found, _) = await link.probe(link.address) else { return false }
        return found.serialNumber == profile.serialNumber
    }

    // MARK: - The user's answers

    /// After *Enter password*: the password was checked (`PasswordCheck`) and saved. Logs in with it.
    func passwordChanged(_ password: String) async {
        profile.passwordNeeded = false
        saveProfile()
        await replaceLink(.http(profile, at: link.address, password: password))
    }

    /// After "Trust this router?": accept only this certificate's key from now on (02 › TLS).
    func trust(_ details: CertificateDetails) async {
        guard let pin = details.pin else { return }
        profile.pin = pin
        saveProfile()
        await replaceLink(
            .http(profile, at: link.address, password: app?.storage.password(serialNumber: profile.serialNumber)))
    }

    private func replaceLink(_ new: RouterLink) async {
        let old = link
        link = new
        state = .connecting
        await live.restart()
        await old.logout()
        await refresh()
    }

    /// Changes the profile from outside the store, e.g. what background refresh found (06 › Alerts), and saves it.
    func updateProfile<T>(_ update: (inout RouterProfile) -> T) -> T {
        let result = update(&profile)
        saveProfile()
        return result
    }

    /// Renames the router, e.g. from Settings.
    func rename(_ name: String) {
        profile.name = name
        saveProfile()
    }

    // MARK: - Devices

    /// Notes the devices seen, for the "New" badges, and finds this iPhone among them (02 › This iPhone).
    func noteDevices(_ list: [DeviceSummary], localAddress: IPv4Address?) {
        let macs = list.compactMap(\.mac)
        NewDevices.record(macs, in: &profile)
        if let mine = DeviceList.thisDevice(in: list, address: localAddress, remembered: profile.thisDeviceMAC) {
            profile.thisDeviceMAC = mine
        }
        saveProfile()
    }

    /// The device list appeared: the time it was shown before, for its "New" badges. Shown now from then on.
    func deviceListAppeared() -> Date? {
        let before = profile.deviceListShown
        profile.deviceListShown = .now
        saveProfile()
        return before
    }

    // MARK: - Lifecycle

    /// The app went to the background: keep what the screens show, stop trying again and reading for Live, and log out
    /// (02 › Session).
    func enterBackground() async {
        retryTask?.cancel()
        refreshTask?.cancel()
        // What the screens read since the last refresh, e.g. a device's new name, for Shortcuts' pickers (06 › Entities).
        if lastRefresh != nil { saveSnapshot() }
        await live.stop()
        await link.logout()
    }

    /// The store is replaced, e.g. by another router's.
    func stop() {
        retryTask?.cancel()
        refreshTask?.cancel()
        presenceTask?.cancel()
        speedTest.stop()
        let link = link
        let live = live
        Task {
            await live.stop()
            await link.logout()
        }
    }

    // MARK: - Saving

    private func saveProfile() {
        guard !isDemo else { return }
        app?.save(profile)
    }

    private func saveSnapshot() {
        guard !isDemo, let storage = app?.storage else { return }
        storage.saveSnapshot(snapshot.keepingNewer(from: storage.loadSnapshot(serialNumber: profile.serialNumber)))
    }

    /// Keeps the speed test results, but not the demo's.
    func saveSpeedTests(_ results: [SpeedTestResult]) {
        guard !isDemo, let storage = app?.storage else { return }
        storage.saveSpeedTests(results, serialNumber: profile.serialNumber)
    }

    /// What's kept for the next launch (02 › The app, *Snapshot cache*).
    var snapshot: Snapshot {
        var snapshot = Snapshot(serialNumber: profile.serialNumber)
        snapshot.capabilities = capabilities
        snapshot.info = info.cached
        snapshot.wan = wan.cached
        snapshot.nmcStatus = nmcStatus.cached
        snapshot.conflicts = conflicts.cached
        snapshot.bootHistory = bootHistory.cached
        snapshot.sensors = sensors.cached
        snapshot.mitigation = mitigation.cached
        snapshot.memory = memory.cached
        snapshot.fibre = fibre.cached
        devices.addToSnapshot(&snapshot)
        wifi.addToSnapshot(&snapshot)
        more.addToSnapshot(&snapshot)
        return snapshot
    }
}
