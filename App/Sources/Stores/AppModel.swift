import DemoRouter
import Foundation
import InternetBoxKit
import LiveMetrics
import SwiftUI
import os

/// The app as a whole (02 › The app): the saved routers, the active one's store, the demo, and the settings.
@MainActor
@Observable
final class AppModel {
    private static let logger = Logger(subsystem: "netzli", category: "app")
    /// How long the app may be in the background before App lock asks again (02 › Security and privacy).
    static let lockAfter: TimeInterval = 60

    enum Mode {
        /// Reading what's saved, or making the demo: the screen stays as it is for a moment.
        case launching
        case onboarding
        case router(RouterStore)
    }

    let storage: Storage
    /// The window in front (07 › P8.1): notifications, Shortcuts and the launch options open their screens there.
    /// Each window has its own (`navigatorForNewWindow()`).
    @ObservationIgnored private(set) var navigator = Navigator()
    /// Every window's, e.g. to go back to Home in all of them for another router.
    @ObservationIgnored private let windows = NSHashTable<Navigator>.weakObjects()
    let secrets = SecretsGate()
    /// What went wrong lately with the saved routers, and Netzli's crashes, for problem reports (02 › Problem
    /// reports).
    let problems: ProblemLog
    let crashes: CrashLog
    /// What went wrong in the demo: in memory only, new with each demo.
    private(set) var demoProblems = ProblemLog(url: nil)

    private(set) var mode = Mode.launching
    private(set) var profiles: [RouterProfile] = []
    private(set) var activeSerial: String?
    private(set) var isDemo = false

    /// Advanced mode (01 › Settings): off by default.
    var advancedMode: Bool {
        didSet { storage.advancedMode = advancedMode }
    }
    /// The alerts that are on (06 › Alerts). Background refresh runs only while one is.
    var alerts: Set<AlertKind> {
        didSet { storage.alerts = alerts }
    }
    /// When background refresh ran lately, for Settings › Alerts and the problem report.
    private(set) var backgroundChecks: [BackgroundRefresh.Check]
    /// How often Live reads (01 › Settings, *Live updates*).
    var livePace: LivePace {
        didSet {
            storage.livePace = livePace
            router?.live.setPace(livePace)
        }
    }
    /// App lock: Face ID or the passcode when the app opens.
    private(set) var appLock: Bool
    /// Whether the app lock's cover is up.
    private(set) var isLocked: Bool
    private(set) var scenePhase = ScenePhase.active
    /// The one-time tip after onboarding (01 › Onboarding): "Away from home? Set up a VPN…".
    private(set) var showsVPNTip = false
    /// Whether iOS lets Netzli reach the local network, as onboarding found out last, for problem reports.
    @ObservationIgnored var localNetwork: LocalNetworkAccess?

    /// For the App Store's screenshots (`-screenshots`).
    @ObservationIgnored let hidesDemoBanner: Bool
    @ObservationIgnored private let faults: DemoFaults
    /// Where the launch options open the app, once: `-tab` and `-open`.
    @ObservationIgnored private var launchNavigation: LaunchOptions?
    @ObservationIgnored private var backgroundSince: Date?
    @ObservationIgnored private var unlocking: Task<Void, Never>?
    @ObservationIgnored private let monitor = NetworkMonitor()
    /// The alerts' notifications (06 › Alerts).
    @ObservationIgnored let notifications = AlertNotifications()
    /// The demo starting, which an action waits for when iOS starts the app for it (`demo()`).
    @ObservationIgnored private var demoStart: Task<Void, Never>?

    init(storage: Storage = Storage(), launch: LaunchOptions = LaunchOptions(arguments: [])) {
        if launch.reset { storage.reset() }
        if launch.advanced { storage.advancedMode = true }
        self.storage = storage
        problems = ProblemLog(url: storage.problemsURL)
        crashes = CrashLog(url: storage.crashesURL)
        faults = launch.faults
        hidesDemoBanner = launch.hidesDemoBanner
        launchNavigation = launch
        advancedMode = storage.advancedMode
        alerts = storage.alerts
        backgroundChecks = storage.backgroundChecks
        livePace = storage.livePace
        appLock = storage.appLock
        isLocked = storage.appLock
        let file = storage.loadProfiles()
        profiles = file.profiles
        activeSerial = file.activeSerial
        if launch.isDemo || storage.demo {
            demoStart = Task { await startDemo() }
        } else if let profile = activeProfile {
            activate(profile)
            openLaunchNavigation()
        } else {
            mode = .onboarding
        }
        monitor.start { [weak self] in
            guard let self, scenePhase == .active, let router else { return }
            Task { await router.refresh() }
        }
        crashes.start()
        RouterAnswersFile.deleteFiles()
    }

    var router: RouterStore? {
        if case .router(let store) = mode { store } else { nil }
    }

    var activeProfile: RouterProfile? {
        profiles.first { $0.serialNumber == activeSerial } ?? profiles.first
    }

    /// How this iPhone is connected now, for problem reports.
    var phoneConnection: PhoneConnection? { monitor.connection }

    // MARK: - Windows

    /// A new window's tabs and screens. The first window takes the ones opened already, e.g. by the notification that
    /// started the app.
    func navigatorForNewWindow() -> Navigator {
        let navigator = windows.contains(navigator) ? Navigator() : navigator
        windows.add(navigator)
        return navigator
    }

    /// The window the user turned to, e.g. by tapping in it.
    func windowCameToFront(_ navigator: Navigator) {
        self.navigator = navigator
    }

    /// Back to Home in every window, e.g. for another router.
    private func resetNavigation() {
        for navigator in windows.allObjects + [navigator] {
            navigator.reset()
        }
    }

    private func closeAddingRouter() {
        for navigator in windows.allObjects + [navigator] {
            navigator.addingRouter = nil
        }
    }

    // MARK: - Routers

    /// Shows a saved router: its cached snapshot at once, then what the router says.
    func activate(_ profile: RouterProfile) {
        router?.stop()
        isDemo = false
        var profile = profile
        let password = storage.password(serialNumber: profile.serialNumber)
        if password == nil { profile.passwordNeeded = true }
        let store = RouterStore(
            profile: profile, link: .http(profile, password: password),
            snapshot: storage.loadSnapshot(serialNumber: profile.serialNumber), app: self)
        activeSerial = profile.serialNumber
        saveProfiles()
        resetNavigation()
        mode = .router(store)
    }

    /// From Settings › Routers: shows a saved router, leaving the demo.
    func show(_ profile: RouterProfile) {
        guard isDemo || profile.serialNumber != router?.profile.serialNumber else { return }
        storage.demo = false
        activate(profile)
    }

    /// After onboarding: saves the router and its password, and shows it.
    func add(_ profile: RouterProfile, password: String) throws {
        try storage.setPassword(password, serialNumber: profile.serialNumber)
        var profile = profile
        if let saved = profiles.first(where: { $0.serialNumber == profile.serialNumber }) {
            profile.seenDevices = saved.seenDevices
            profile.deviceListShown = saved.deviceListShown
            profile.thisDeviceMAC = saved.thisDeviceMAC
        }
        profiles.removeAll { $0.serialNumber == profile.serialNumber }
        profiles.append(profile)
        storage.demo = false
        if !storage.vpnTipShown { showsVPNTip = true }
        closeAddingRouter()
        activate(profile)
    }

    /// Keeps a router's profile, e.g. after a refresh.
    func save(_ profile: RouterProfile) {
        guard let index = profiles.firstIndex(where: { $0.serialNumber == profile.serialNumber }) else { return }
        profiles[index] = profile
        saveProfiles()
    }

    func rename(_ serialNumber: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = profiles.firstIndex(where: { $0.serialNumber == serialNumber }) else { return }
        profiles[index].name = name
        saveProfiles()
        if router?.profile.serialNumber == serialNumber { router?.rename(name) }
    }

    /// Forgets a router: its profile, password, VPN configurations, snapshot and speed test results.
    func remove(_ serialNumber: String) {
        storage.deletePassword(serialNumber: serialNumber)
        storage.deleteVPNConfigurations(serialNumber: serialNumber)
        storage.deleteSnapshot(serialNumber: serialNumber)
        storage.deleteSpeedTests(serialNumber: serialNumber)
        profiles.removeAll { $0.serialNumber == serialNumber }
        guard serialNumber == activeSerial else {
            saveProfiles()
            return
        }
        activeSerial = nil
        if isDemo {
            saveProfiles()
        } else if let next = profiles.first {
            activate(next)
        } else {
            saveProfiles()
            router?.stop()
            mode = .onboarding
        }
    }

    /// Another router answers at the active one's address: if it's saved, switch to it (01 › Settings, *Routers*).
    func switchToSavedRouter(_ found: DeviceInfo) -> Bool {
        guard !isDemo, let serial = found.serialNumber, serial != activeSerial,
            let profile = profiles.first(where: { $0.serialNumber == serial })
        else { return false }
        Self.logger.notice("Another saved router answers: switching to it")
        activate(profile)
        if let router { Task { await router.refresh() } }
        return true
    }

    private func openLaunchNavigation() {
        guard let launch = launchNavigation else { return }
        launchNavigation = nil
        navigator.open(launch: launch)
        #if DEBUG
            if isDemo, let kind = launch.demoAlert { Task { await notifications.sendDemo(kind) } }
        #endif
    }

    private func saveProfiles() {
        storage.saveProfiles(ProfilesFile(activeSerial: activeSerial, profiles: profiles))
    }

    // MARK: - Demo

    /// Enters the demo, from Welcome or Settings: it stays until the user leaves it.
    func enterDemo() async {
        storage.demo = true
        closeAddingRouter()
        let start = Task { await startDemo() }
        demoStart = start
        await start.value
    }

    func leaveDemo() {
        storage.demo = false
        isDemo = false
        router?.stop()
        if let profile = activeProfile {
            activate(profile)
            if let router { Task { await router.refresh() } }
        } else {
            resetNavigation()
            mode = .onboarding
        }
    }

    private func startDemo() async {
        router?.stop()
        isDemo = true
        demoProblems = ProblemLog(url: nil)
        let faults = faults
        do {
            let demo = try await Task.detached { try DemoRouter.household() }.value
            // Thomas's laptop was added on this iPhone: its configuration is kept, in memory as long as the demo.
            let kept = await demo.vpnConfiguration(of: DemoHousehold.vpnDeviceAddedHere)
            let connection: any RouterConnection = faults.isEmpty ? demo : FaultyConnection(demo, faults: faults)
            resetNavigation()
            let store = RouterStore(profile: Self.demoProfile(), link: .demo(connection), app: self)
            if let kept { store.more.vpnConfigurations.keep(kept, for: DemoHousehold.vpnDeviceAddedHere) }
            mode = .router(store)
            openLaunchNavigation()
        } catch {
            Self.logger.fault("The demo can't start: \(error, privacy: .public)")
            isDemo = false
            mode = .onboarding
        }
    }

    /// The demo's router: Anna's iPhone is this iPhone, and two devices are new since the list was last shown.
    static func demoProfile(now: Date = .now) -> RouterProfile {
        var profile = RouterProfile(serialNumber: "SN0000000001", name: RouterProfile.defaultName, address: .standard)
        profile.model = "IB4-00"
        profile.thisDeviceMAC = DemoHousehold.thisDevice
        for mac in DemoHousehold.devices where !DemoHousehold.newDevices.contains(mac) {
            profile.seenDevices[mac] = .distantPast
        }
        profile.deviceListShown = now.addingTimeInterval(-2 * 3600)
        return profile
    }

    // MARK: - Settings

    /// Turns App lock on after Face ID or the passcode, or off. An iPhone without a passcode can't have it.
    func setAppLock(_ on: Bool) async -> Authenticator.Outcome {
        guard on else {
            appLock = false
            storage.appLock = false
            return .authenticated
        }
        let outcome = await Authenticator.authenticate(reason: String(localized: "Turn on App lock"))
        if outcome == .authenticated {
            appLock = true
            storage.appLock = true
        }
        return outcome
    }

    /// Asks for Face ID or the passcode once, also when several windows ask at the same time (07 › P8.1).
    func unlock() async {
        if let unlocking { return await unlocking.value }
        let unlocking = Task {
            switch await Authenticator.authenticate(reason: String(localized: "Unlock Netzli")) {
            case .authenticated, .noPasscode: isLocked = false
            case .refused: break
            }
        }
        self.unlocking = unlocking
        await unlocking.value
        self.unlocking = nil
    }

    func dismissVPNTip() {
        showsVPNTip = false
        storage.vpnTipShown = true
    }

    // MARK: - Lifecycle

    /// Refreshes when the app comes back, logs out in the background (02 › Session), and locks after a minute away.
    func scenePhaseChanged(to phase: ScenePhase) {
        scenePhase = phase
        switch phase {
        case .background:
            guard backgroundSince == nil else { return }
            backgroundSince = .now
            secrets.lock()
            BackgroundRefresh.schedule(wantsBackgroundRefresh)
            if let router { Self.inBackground("Log out") { await router.enterBackground() } }
        case .active:
            guard let since = backgroundSince else { return }
            backgroundSince = nil
            if appLock, Date.now.timeIntervalSince(since) >= Self.lockAfter { isLocked = true }
            if let router { Task { await router.refresh() } }
        default:
            break
        }
    }

    /// Whether background refresh has anything to do: an alert is on, and a router is saved. Not in demo mode.
    var wantsBackgroundRefresh: Bool {
        !alerts.isEmpty && !profiles.isEmpty && !isDemo
    }

    /// Background refresh (06 › Alerts, *How it works*): reads what the alerts that are on need from the router that
    /// answers, compares it with what's known, and keeps what's new. Asks for the next refresh first. Stops when iOS
    /// says the time is up.
    ///
    /// - Returns: what the alerts tell, for the notifications.
    @discardableResult
    func refreshInBackground() async -> [AlertEvent] {
        await demoStart?.value
        BackgroundRefresh.schedule(wantsBackgroundRefresh)
        guard wantsBackgroundRefresh else { return [] }
        let kinds = alerts
        do {
            let (reading, serialNumber) = try await RouterAccess(host: self).run(within: BackgroundRefresh.limit) {
                box, profile in
                (try await AlertReading.read(box, known: profile, kinds: kinds), profile.serialNumber)
            } cache: { found, snapshot in
                found.0.add(to: &snapshot)
            }
            noteBackgroundCheck(reached: true)
            let events =
                updateProfile(serialNumber) { AlertCheck.compare(reading, with: &$0, kinds: kinds) } ?? []
            if let profile = profiles.first(where: { $0.serialNumber == serialNumber }) {
                await notifications.send(events, router: profile, naming: profiles.count > 1)
            }
            return events
        } catch {
            noteBackgroundCheck(reached: false)
            Self.logger.notice("Background refresh: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func noteBackgroundCheck(reached: Bool, now: Date = .now) {
        backgroundChecks = BackgroundRefresh.noting(.init(date: now, reached: reached), in: backgroundChecks)
        storage.backgroundChecks = backgroundChecks
    }

    /// A notification's screen (06 › Alerts): on its router, which the app shows if it doesn't already. Nothing when
    /// the router was removed since.
    func open(_ route: Route?, on serialNumber: String, _ navigate: ((Navigator) -> Void)? = nil) {
        if router?.profile.serialNumber != serialNumber {
            guard let profile = profiles.first(where: { $0.serialNumber == serialNumber }) else { return }
            show(profile)
        }
        if let route { navigator.open(route) }
        navigate?(navigator)
    }

    /// Changes a saved router's profile. The active router's store keeps a copy of its profile, which it saves: the
    /// change goes there then, so the store doesn't save over it later.
    func updateProfile<T>(_ serialNumber: String, _ update: (inout RouterProfile) -> T) -> T? {
        if let router, !router.isDemo, router.profile.serialNumber == serialNumber {
            return router.updateProfile(update)
        }
        guard let index = profiles.firstIndex(where: { $0.serialNumber == serialNumber }) else { return nil }
        let result = update(&profiles[index])
        saveProfiles()
        return result
    }

    /// Runs a short job that should finish although the app went to the background.
    static func inBackground(_ name: String, _ job: @escaping @MainActor () async -> Void) {
        let task = BackgroundTask(name: name)
        Task {
            await job()
            task.end()
        }
    }
}

// MARK: - Router access

/// For the actions in Shortcuts and background refresh (06 › RouterAccess).
extension AppModel: RouterAccessHost {
    func password(serialNumber: String) -> String? {
        storage.password(serialNumber: serialNumber)
    }

    func passwordRefused(serialNumber: String) {
        // The active router's store keeps a copy of the profile, which it saves.
        if let router, !router.isDemo, router.profile.serialNumber == serialNumber {
            router.connectionFailed(.wrongPassword)
            return
        }
        guard let index = profiles.firstIndex(where: { $0.serialNumber == serialNumber }),
            !profiles[index].passwordNeeded
        else { return }
        profiles[index].passwordNeeded = true
        saveProfiles()
    }

    func demo() async -> (profile: RouterProfile, connection: any RouterConnection)? {
        await demoStart?.value
        guard isDemo, let router, router.isDemo else { return nil }
        return (router.profile, router.link.connection)
    }

    /// Also reads the router again when the app shows it, so the screens show what changed.
    func updateSnapshot(of serialNumber: String?, _ update: (inout Snapshot) -> Void) {
        if let router, scenePhase == .active,
            serialNumber == nil ? router.isDemo : !router.isDemo && router.profile.serialNumber == serialNumber
        {
            Task { await router.refresh() }
        }
        guard let serialNumber, profiles.contains(where: { $0.serialNumber == serialNumber }) else { return }
        var snapshot = storage.loadSnapshot(serialNumber: serialNumber) ?? Snapshot(serialNumber: serialNumber)
        update(&snapshot)
        storage.saveSnapshot(snapshot)
    }
}

/// For Shortcuts' pickers (06 › Entities).
extension AppModel: EntitySource {
    func entityRouters() async -> [RouterProfile] {
        await demoStart?.value
        if isDemo { return router.map { [$0.profile] } ?? [] }
        var routers = profiles
        if let active = routers.firstIndex(where: { $0.serialNumber == activeSerial }) {
            routers.insert(routers.remove(at: active), at: 0)
        }
        return routers
    }

    func cachedSnapshot(of serialNumber: String) -> Snapshot? {
        isDemo ? nil : storage.loadSnapshot(serialNumber: serialNumber)
    }
}

/// For the actions in Shortcuts (06 › Actions).
extension AppModel: ActionHost {
    /// The screens' when they show that router, else the cache's. Not on mobile data: this iPhone isn't on the
    /// router's Wi-Fi then, whatever the cache last saw.
    func thisIPhoneConnection(to profile: RouterProfile) -> DeviceConnection? {
        if phoneConnection == .mobileData { return nil }
        if let router, router.profile.serialNumber == profile.serialNumber {
            return router.devices.thisDeviceConnection
        }
        guard let mac = profile.thisDeviceMAC,
            let device = storage.loadSnapshot(serialNumber: profile.serialNumber)?.devices?.value.first(where: {
                $0.mac?.caseInsensitiveCompare(mac) == .orderedSame
            }),
            device.isConnected
        else { return nil }
        return device.connection
    }

    func capabilities(of profile: RouterProfile) -> Capabilities? {
        if let router, router.profile.serialNumber == profile.serialNumber { return router.capabilities }
        return storage.loadSnapshot(serialNumber: profile.serialNumber)?.capabilities
    }

    /// *Open device*: the device's screen, on its router, which the app shows if it doesn't already.
    func open(_ device: EntityID) async throws {
        await demoStart?.value
        if !(isDemo && router?.profile.serialNumber == device.serialNumber) {
            guard let profile = profiles.first(where: { $0.serialNumber == device.serialNumber }) else {
                throw RouterAccessError.noRouter
            }
            show(profile)
        }
        navigator.open(.device(device.key))
    }
}

/// Time to finish a job after the app went to the background.
@MainActor
final class BackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

/// Onboarding for another router: from Settings, or a router that answered instead of the saved one.
struct AddRouter: Identifiable {
    let id = UUID()
    var found: FoundRouter?
}

/// A router onboarding found: where, what it said, and the certificate pin if the user chose to trust it.
struct FoundRouter: Hashable, Sendable {
    var address: RouterAddress
    var info: DeviceInfo
    var pin: CertificatePin?
    /// Where the same router answers on the home network, when it was found elsewhere, e.g. by its name: the password
    /// step looks for it (`Discovery.homeAddress(of:)`).
    var homeAddress: RouterAddress?
}
