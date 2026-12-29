import Foundation
import InternetBoxKit
import os

/// Runs every change on the router (02 › The app, 01 › Safety):
///
/// 1. Asks first when the change's question applies (`FunctionCatalog`, or the screen's own), with the *This iPhone*
///    warning when the change cuts this iPhone off.
/// 2. One change at a time: the others wait their turn.
/// 3. Makes the change. After one that cuts this iPhone off, a lost connection is expected: it waits until the router
///    answers again, up to 3 minutes after a restart.
/// 4. Reads the setting back into the stores, as the catalog says, and again until they show it, if the change says
///    what to look for.
/// 5. Shows a failure in plain words, with the router's reasons under *Details*.
///
/// The questions and failures show in the topmost view with `changeHost()`.
@MainActor
@Observable
final class ChangeCoordinator {
    private static let logger = Logger(subsystem: "netzli", category: "changes")
    static let thisIPhoneWarning = String(localized: "This iPhone will lose its connection to the router too.")

    /// What a control's change is doing.
    enum Phase: Equatable, Sendable {
        /// Waiting for the change before it.
        case waiting
        case sending
        /// This iPhone lost its connection, as expected: waiting until the router answers again.
        case reconnecting
        /// The router restarts: waiting until it answers again.
        case restarting
        /// Reading the setting back.
        case checking
    }

    /// The change that runs: its control, and what it's doing.
    struct Running: Equatable {
        var key: String
        var phase: Phase
    }

    /// How long it waits for the router after a change that cuts this iPhone off, in seconds.
    struct Waits: Sendable {
        /// For the change to take effect, before checking whether the router still answers.
        var settle: TimeInterval = 5
        /// Between tries.
        var retry: TimeInterval = 2
        /// Until the router answers again.
        var reconnect: TimeInterval = 60
        /// Until it answers again after a restart (02 › The app).
        var restart: TimeInterval = 180
        /// Until it goes away after being asked to restart: one that doesn't, didn't restart.
        var goingDown: TimeInterval = 60
        /// Until the stores show a change the router made after it answered (`Change.shows`).
        var shows: TimeInterval = 30
    }

    @ObservationIgnored weak var router: RouterStore?
    /// The question on show.
    private(set) var question: ChangeQuestion?
    /// The last failure, until it's dismissed.
    var failure: ChangeFailure?
    private(set) var running: Running?
    /// The changes that wait their turn, by their control's key.
    private(set) var waiting: [String: Int] = [:]

    @ObservationIgnored var waits = Waits()
    @ObservationIgnored var clock: @Sendable () -> Date = { .now }
    @ObservationIgnored var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    /// The views that show questions and failures, the topmost last.
    @ObservationIgnored private var hosts: [UUID] = []
    @ObservationIgnored private var pendingAnswer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var turns: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var hasRunner = false

    /// What the change of a control is doing; nil when it has none.
    func phase(of key: String) -> Phase? {
        if let running, running.key == key { return running.phase }
        return waiting[key, default: 0] > 0 ? .waiting : nil
    }

    /// Whether a control's change waits or runs: the control shows progress and is turned off (01 › Safety).
    func isBusy(_ key: String) -> Bool {
        phase(of: key) != nil
    }

    // MARK: - Running a change

    /// Makes a change safely (01 › Safety): asks first, waits its turn, makes it, and reads it back.
    @discardableResult
    func perform<Result: Sendable>(_ change: Change<Result>) async -> ChangeOutcome<Result> {
        guard let router else { return .cancelled }
        let function = FunctionCatalog.function(named: change.function)
        let cutsOffThisIPhone = change.cutsOff.cutsOff(router.devices.thisDeviceConnection)
        let text =
            change.question
            ?? function?.question(for: change.arguments).map { String(localized: String.LocalizationValue($0)) }
        if let text {
            let question = ChangeQuestion(
                text: text, warning: cutsOffThisIPhone ? Self.thisIPhoneWarning : nil, details: change.details,
                confirm: change.confirm ?? Self.confirmTitle(for: function), host: hosts.last)
            guard await ask(question) else { return .cancelled }
        }
        waiting[change.key, default: 0] += 1
        await waitForTurn()
        waiting[change.key, default: 1] -= 1
        if waiting[change.key] == 0 { waiting[change.key] = nil }
        defer { endTurn() }
        // Not while the connection fails as a whole, e.g. with a password the router refused: the change would log in
        // with it again (08 › H2).
        guard router.state.allowsReads else {
            let failure = ChangeFailure.notSent
            show(failure)
            return .failed(failure)
        }
        running = Running(key: change.key, phase: .sending)
        defer { running = nil }
        Self.logger.notice("Change: \(change.function, privacy: .public)")
        return await make(
            change, on: router, expectsDrop: cutsOffThisIPhone && change.cutsOff.isImmediate,
            secretResult: function?.secretResult)
    }

    private func make<Result: Sendable>(
        _ change: Change<Result>, on router: RouterStore, expectsDrop: Bool, secretResult: Bool?
    ) async -> ChangeOutcome<Result> {
        let restart = change.cutsOff == .restart
        do {
            let result = try await change.run(router.box)
            if expectsDrop {
                guard await reconnect(router, restart: restart) else { return .unconfirmed }
            }
            await readBack(change, on: router)
            return .done(result)
        } catch {
            if expectsDrop, let error = error as? RouterError, case .unreachable = error {
                // The connection went before the answer came: what the router did shows when it's read back.
                if await reconnect(router, restart: restart) { await readBack(change, on: router) }
                return .unconfirmed
            }
            if let error = error as? RouterError { router.connectionFailed(error) }
            router.problems?.note(.change, function: change.function, error: error)
            let failure = ChangeFailure(error, secretResult: secretResult ?? false)
            Self.logger.error(
                """
                \(change.function, privacy: .public) failed: \(failure.message, privacy: .public) \
                \(failure.details ?? "", privacy: .private)
                """)
            show(failure)
            return .failed(failure)
        }
    }

    /// Waits for the router after a change that cut this iPhone off (01 › Safety): after a restart until it went away
    /// and answers again, otherwise until it answers again once the change has had a moment to take effect. False if
    /// it didn't answer in time: the banner says why, and a failure says what it means for the change.
    private func reconnect(_ router: RouterStore, restart: Bool) async -> Bool {
        router.expectDisconnection(restart: restart)
        running?.phase = restart ? .restarting : .reconnecting
        let start = clock()
        let deadline = start.addingTimeInterval(restart ? waits.restart : waits.reconnect)
        if !restart { try? await sleep(.seconds(waits.settle)) }
        var wentAway = false
        while !Task.isCancelled {
            let answers = await router.answersAgain()
            wentAway = wentAway || !answers
            // A router that's still there a minute after being asked to restart didn't: reading it back shows that.
            if answers, !restart || wentAway || clock() >= start.addingTimeInterval(waits.goingDown) {
                router.endExpectedDisconnection(reached: true)
                return true
            }
            guard clock() < deadline else { break }
            try? await sleep(.seconds(waits.retry))
        }
        router.endExpectedDisconnection(reached: false)
        show(.notReachedAgain(restart: restart))
        return false
    }

    /// Reads the setting back into the stores, as the catalog says (01 › Safety), and again until they show the change
    /// (`Change.shows`), for a while.
    private func readBack<Result: Sendable>(_ change: Change<Result>, on router: RouterStore) async {
        guard let function = FunctionCatalog.function(named: change.function) else { return }
        running?.phase = .checking
        let deadline = clock().addingTimeInterval(waits.shows)
        while !Task.isCancelled {
            await withTaskGroup(of: Void.self) { group in
                for reload in Reload.after(function, arguments: change.arguments) {
                    group.addTask { await reload.run(on: router) }
                }
            }
            guard let shows = change.shows, !shows(router), clock() < deadline else { return }
            try? await sleep(.seconds(waits.retry))
        }
    }

    // MARK: - Asking

    private func ask(_ question: ChangeQuestion) async -> Bool {
        // A question still on show is answered "no".
        answer(false)
        self.question = question
        return await withCheckedContinuation { pendingAnswer = $0 }
    }

    /// The answer to the question on show. With `question`, only if it's still that one: a sheet that's going away
    /// can't answer the next.
    func answer(_ confirmed: Bool, to question: UUID? = nil) {
        guard question == nil || question == self.question?.id else { return }
        self.question = nil
        let pending = pendingAnswer
        pendingAnswer = nil
        pending?.resume(returning: confirmed)
    }

    /// The confirm button's title for a catalog question: "Turn off", "Turn on", "Restart", "Save" or "Continue".
    static func confirmTitle(for function: CatalogFunction?) -> String {
        switch function?.name {
        case "nmc.reboot": return String(localized: "Restart")
        case "nmc.restore": return String(localized: "Restore")
        case "wifi.set_network", "wifi.set_guest_network", "wifi.set_channel": return String(localized: "Save")
        default: break
        }
        switch function?.askWhen {
        case .whenArgument(_, let value)?: return value ? String(localized: "Turn on") : String(localized: "Turn off")
        case .rule(.onWithOffPeriods)?: return String(localized: "Turn on")
        default: return String(localized: "Continue")
        }
    }

    // MARK: - One at a time

    private func waitForTurn() async {
        guard hasRunner else {
            hasRunner = true
            return
        }
        await withCheckedContinuation { turns.append($0) }
    }

    private func endTurn() {
        if turns.isEmpty {
            hasRunner = false
        } else {
            turns.removeFirst().resume()
        }
    }

    // MARK: - Where questions and failures show

    /// A view that shows questions and failures appeared (`changeHost()`): the newest shows them.
    func hostAppeared(_ id: UUID) {
        hosts.removeAll { $0 == id }
        hosts.append(id)
    }

    /// It went away: its question is answered "no", and its failure shows in the view below.
    func hostDisappeared(_ id: UUID) {
        hosts.removeAll { $0 == id }
        if question?.host == id { answer(false) }
        if failure?.host == id { failure?.host = hosts.last }
    }

    private func show(_ failure: ChangeFailure) {
        var failure = failure
        failure.host = hosts.last
        self.failure = failure
    }
}

/// What the stores read again after a change, from the catalog's read-back (01 › Safety, 05).
enum Reload: Hashable, Sendable {
    /// Everything, as after a restart.
    case everything
    /// The device list, and every device's schedule.
    case devices
    /// Every device's schedule.
    case schedules
    /// A device's time limit, by its MAC address.
    case timeLimit(mac: String)
    /// Wi-Fi, the guest Wi-Fi and the Wi-Fi schedule.
    case wifi
    /// (A) The Wi-Fi radios: their channels and widths.
    case radios
    /// (A) Band steering.
    case steering
    case fixedAddresses
    /// The VPN server and its devices.
    case remoteAccess
    case lights
    /// (A) The firewall's IPv4 and IPv6 levels, which make its mode.
    case firewallLevels
    /// (A) The firewall's state, with UPnP.
    case firewallStatus
    /// The port forwarding rules, which Remote access reads too.
    case portForwarding
    /// (A) The DMZ.
    case dmz
    /// (A) The DNS servers for devices, for IPv4 and IPv6.
    case deviceDNS

    /// Reads whose read-back the screen does itself: the speed test's screen reads its status every second while the
    /// test runs (03).
    static let readByScreens: Set<String> = ["speedtest.status"]
    /// Changes that answer with the device's schedule, which the list of schedules has too.
    static let returningSchedule: Set<String> = [
        "devices.block", "devices.unblock", "scheduler.override_device_schedule",
    ]

    static func after(_ function: CatalogFunction, arguments: [String: JSONValue]) -> Set<Reload> {
        var reloads = Set((function.readBack?.functions ?? []).compactMap { reload(reading: $0, arguments: arguments) })
        if returningSchedule.contains(function.name) { reloads.insert(.schedules) }
        if function.name == "devices.remove" {
            // It deletes the device's fixed IP address and time limit too, which the device list doesn't have.
            reloads.insert(.fixedAddresses)
            if let mac = arguments["mac"]?.stringValue { reloads.insert(.timeLimit(mac: mac)) }
        }
        return reloads
    }

    /// The reload that reads again what a read function reads, if the app has one.
    static func reload(reading function: String, arguments: [String: JSONValue]) -> Reload? {
        switch function {
        case "devices.info": .everything
        case "devices.summary": .devices
        case "scheduler.device_schedule": .schedules
        case "mst.get", "mst.config": arguments["mac"]?.stringValue.map { .timeLimit(mac: $0) }
        case "wifi.status", "wifi.summary", "wifi.guest", "wifi.activation_timer", "scheduler.wifi_schedule": .wifi
        case "wifi.radio": .radios
        case "wifi.steering": .steering
        case "dhcp.static_leases": .fixedAddresses
        case "wireguard.clients", "wireguard.server_status": .remoteAccess
        case "led.status": .lights
        case "firewall.level", "firewall.ipv6_level": .firewallLevels
        case "firewall.status": .firewallStatus
        case "firewall.port_forwarding": .portForwarding
        case "firewall.dmz": .dmz
        case "dns.user", "dns.user_ipv6": .deviceDNS
        default: nil
        }
    }

    @MainActor
    func run(on router: RouterStore) async {
        switch self {
        case .everything:
            await router.refresh()
            await router.more.loadRouter()
        case .devices: await router.devices.refresh()
        case .schedules: await router.devices.reloadSchedules()
        case .timeLimit(let mac): await router.devices.loadTimeLimit(for: mac)
        case .wifi: await router.wifi.refresh()
        case .radios: await router.wifi.loadRadios()
        case .steering: await router.wifi.loadSteering()
        case .fixedAddresses: await router.devices.loadFixedAddresses()
        case .remoteAccess: await router.more.loadRemoteAccess()
        case .lights: await router.more.loadLights()
        case .firewallLevels: await router.more.loadFirewallLevels()
        case .firewallStatus: await router.more.loadFirewallStatus()
        case .portForwarding: await router.more.loadPortForwarding()
        case .dmz: await router.more.loadDMZ()
        case .deviceDNS: await router.more.loadDeviceDNS()
        }
    }
}
