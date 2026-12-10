import DemoRouter
import Foundation
import InternetBoxKit
import Synchronization
import Testing

@testable import Netzli

/// The demo's router behind a connection a test can take down, as while the router restarts or this iPhone is off its
/// Wi-Fi, and that makes changes take a while.
actor TestConnection: RouterConnection {
    /// A call that takes the connection down, e.g. "NMC:reboot", or an upload, e.g. "/restore": whether it reaches the
    /// demo, whether its answer comes back, and for how many calls after it nothing answers (`Int.max`: it stays down).
    struct Outage {
        var endpoint: String
        var reachesRouter: Bool
        var answered: Bool
        var calls: Int
        /// When it doesn't reach the demo: whether the router counts a start anyway, as after a restart.
        var restarts = false
    }

    let base: DemoRouter
    private var outage: Outage?
    /// How long each change takes.
    private var changeTime: Duration = .zero
    private var down = 0
    private var changesRunning = 0
    /// The most changes that ran at the same time.
    private(set) var mostChangesRunning = 0
    /// The calls that found the connection down.
    private(set) var unanswered = 0
    /// The paths of the files sent, e.g. "/restore".
    private(set) var uploads: [String] = []
    /// The starts counted by outages that restart, added to the demo's (`NMC/Reboot:get`).
    private var starts: Int64 = 0

    init(_ base: DemoRouter) {
        self.base = base
    }

    func set(outage: Outage?) {
        self.outage = outage
    }

    func set(changeTime: Duration) {
        self.changeTime = changeTime
    }

    func call(_ call: RouterCall) async throws -> RouterAnswer {
        if down > 0 {
            down -= 1
            unanswered += 1
            throw RouterError.unreachable(underlying: URLError(.cannotConnectToHost))
        }
        if let outage, call.endpoint == outage.endpoint {
            down = outage.calls
            if outage.restarts, !outage.reachesRouter { starts += 1 }
            let answer = outage.reachesRouter ? try await base.call(call) : RouterAnswer(json: ["status": true])
            guard outage.answered else { throw RouterError.unreachable(underlying: URLError(.networkConnectionLost)) }
            return answer
        }
        guard !DemoRouter.isRead(call) else { return counted(try await base.call(call), for: call) }
        changesRunning += 1
        mostChangesRunning = max(mostChangesRunning, changesRunning)
        defer { changesRunning -= 1 }
        try await Task.sleep(for: changeTime)
        return try await base.call(call)
    }

    /// The answer with the starts of the outages that restart added to its count.
    private func counted(_ answer: RouterAnswer, for call: RouterCall) -> RouterAnswer {
        guard starts > 0, call.endpoint == "NMC/Reboot:get", var json = answer.json.objectValue,
            var status = json["status"]?.objectValue, let counter = status["BootCounter"]?.intValue
        else { return answer }
        status["BootCounter"] = .int(counter + starts)
        json["status"] = .object(status)
        return RouterAnswer(json: .object(json))
    }

    func download(path: String) async throws -> Data {
        try await base.download(path: path)
    }

    func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        uploads.append(path)
        if let outage, path == outage.endpoint {
            down = outage.calls
            if outage.restarts, !outage.reachesRouter { starts += 1 }
            let answer =
                outage.reachesRouter
                ? try await base.upload(path: path, field: field, filename: filename, data: data)
                : "<script>parent.fire('sah:models:System:state', 'restore-success');</script>"
            guard outage.answered else { throw RouterError.unreachable(underlying: URLError(.networkConnectionLost)) }
            return answer
        }
        return try await base.upload(path: path, field: field, filename: filename, data: data)
    }
}

/// The coordinator's time: waiting moves it on at once.
final class TestTime: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 1_800_000_000))

    var now: Date { date.withLock { $0 } }

    func advance(by duration: Duration) {
        let parts = duration.components
        date.withLock { $0 = $0.addingTimeInterval(Double(parts.seconds) + Double(parts.attoseconds) / 1e18) }
    }
}

/// The connection's state each time the coordinator waited for the router.
@MainActor
final class WaitLog {
    var states: [ConnectionState] = []
}

/// How often a change's `shows` looked at the stores, and whether its control was busy meanwhile.
@MainActor
final class Looks {
    var count = 0
    var busy = false
}

/// `ChangeCoordinator` (07 › P3.1, 01 › Safety) with the demo's router.
@MainActor
@Suite("Changes")
struct ChangeTests {
    /// The demo's household behind a `TestConnection` at `now`, read once, with a coordinator whose waits take no time.
    @MainActor
    struct Household {
        let router: RouterStore
        let connection: TestConnection
        let demo: DemoRouter
        let waits: WaitLog

        var changes: ChangeCoordinator { router.changes }

        /// - Parameter thisDevice: this iPhone's MAC address; nil when it isn't on the home network, e.g. away from
        ///   home, using the VPN.
        init(now: Date = .now, thisDevice: String? = DemoHousehold.thisDevice) async throws {
            demo = try DemoRouter.household(now: now)
            connection = TestConnection(demo)
            var profile = AppModel.demoProfile()
            profile.thisDeviceMAC = thisDevice
            let router = RouterStore(profile: profile, link: .demo(connection))
            await router.refresh()
            let time = TestTime()
            let waits = WaitLog()
            router.changes.clock = { time.now }
            router.changes.sleep = { @MainActor duration in
                time.advance(by: duration)
                waits.states.append(router.state)
            }
            self.router = router
            self.waits = waits
        }

        /// Makes a change and gives the question it asked, answered with `confirm`.
        func perform<Result: Sendable>(
            _ change: Change<Result>, confirm: Bool = true
        ) async -> (question: ChangeQuestion?, outcome: ChangeOutcome<Result>) {
            let changes = changes
            let task = Task { await changes.perform(change) }
            let asked = await ChangeTests.yield { changes.question != nil }
            let question = changes.question
            if asked { changes.answer(confirm) }
            return (question, await task.value)
        }

        /// The endpoints of the calls the demo got since the `since`th.
        func calls(since: Int) async -> [String] {
            await demo.requests.dropFirst(since).compactMap { request in
                guard case .call(let call) = request else { return nil }
                return call.endpoint
            }
        }
    }

    /// Lets the other tasks run until `condition` holds; false if it doesn't.
    static func yield(until condition: () -> Bool) async -> Bool {
        for _ in 0..<10_000 {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }

    static func wifi(_ on: Bool) -> Change<RouterAnswer> {
        WiFiView.turn(on)
    }

    static let restart = RestartButton.change

    // MARK: - This iPhone

    @Test("The This iPhone warning: Wi-Fi off or its schedule on, while this iPhone is on Wi-Fi")
    func wifiOff() {
        for cutOff in [CutOff.wifi, .wifiSchedule(offNow: true), .wifiSchedule(offNow: false)] {
            #expect(cutOff.cutsOff(.wifi(band: .fiveGHz, guest: false)))
            #expect(cutOff.cutsOff(.wifi(band: .twoPointFourGHz, guest: true)))
            #expect(cutOff.cutsOff(.wifi(band: nil, guest: false)))
            #expect(!cutOff.cutsOff(.ethernet(port: "ETH1")))
            #expect(!cutOff.cutsOff(nil), "not connected to the router itself, e.g. through the VPN")
        }
        #expect(CutOff.wifi.isImmediate && CutOff.wifiSchedule(offNow: true).isImmediate)
        #expect(!CutOff.wifiSchedule(offNow: false).isImmediate, "Wi-Fi goes off later, by the schedule")
    }

    @Test("The This iPhone warning: a new name or password, or band steering, on this iPhone's network and band")
    func homeWiFi() {
        let fiveGHz = CutOff.homeWiFi(bands: [.fiveGHz, .sixGHz])
        #expect(fiveGHz.cutsOff(.wifi(band: .fiveGHz, guest: false)))
        #expect(fiveGHz.cutsOff(.wifi(band: .sixGHz, guest: false)), "5 GHz settings also go to 6 GHz")
        #expect(fiveGHz.cutsOff(.wifi(band: nil, guest: false)), "a band it doesn't know could be 5 GHz")
        #expect(!fiveGHz.cutsOff(.wifi(band: .twoPointFourGHz, guest: false)))
        #expect(!fiveGHz.cutsOff(.wifi(band: .fiveGHz, guest: true)), "the guest Wi-Fi has settings of its own")
        #expect(!fiveGHz.cutsOff(.ethernet(port: "ETH1")))
        #expect(!fiveGHz.cutsOff(nil))
        for band in WiFiBand.allCases {
            #expect(CutOff.allHomeWiFi.cutsOff(.wifi(band: band, guest: false)))
        }
        #expect(CutOff.homeWiFi(band: nil) == .allHomeWiFi)
        #expect(CutOff.homeWiFi(band: .fiveGHz) == fiveGHz)
        #expect(CutOff.homeWiFi(band: .fiveGHz, copiesTo6GHz: false) == .homeWiFi(bands: [.fiveGHz]))
        #expect(CutOff.homeWiFi(band: .twoPointFourGHz) == .homeWiFi(bands: [.twoPointFourGHz]))
    }

    @Test("The This iPhone warning: a new channel on this iPhone's band, on the home or the guest Wi-Fi")
    func radio() {
        let fiveGHz = CutOff.radio(.fiveGHz)
        #expect(fiveGHz.cutsOff(.wifi(band: .fiveGHz, guest: false)))
        #expect(fiveGHz.cutsOff(.wifi(band: .fiveGHz, guest: true)), "the guest Wi-Fi uses the same radio")
        #expect(fiveGHz.cutsOff(.wifi(band: nil, guest: true)), "a band it doesn't know could be 5 GHz")
        #expect(!fiveGHz.cutsOff(.wifi(band: .twoPointFourGHz, guest: false)))
        #expect(!fiveGHz.cutsOff(.wifi(band: .sixGHz, guest: false)), "6 GHz has a radio of its own")
        #expect(!fiveGHz.cutsOff(.ethernet(port: "ETH1")))
        #expect(!fiveGHz.cutsOff(nil))
        #expect(fiveGHz.isImmediate)
    }

    @Test("The This iPhone warning: the guest Wi-Fi off or changed, while this iPhone is on it")
    func guestWiFi() {
        #expect(CutOff.guestWiFi.cutsOff(.wifi(band: .twoPointFourGHz, guest: true)))
        #expect(!CutOff.guestWiFi.cutsOff(.wifi(band: .twoPointFourGHz, guest: false)))
        #expect(!CutOff.guestWiFi.cutsOff(.ethernet(port: "ETH1")))
        #expect(!CutOff.guestWiFi.cutsOff(nil))
    }

    @Test("The This iPhone warning: the VPN server off, while this iPhone isn't connected to the router itself")
    func vpn() {
        #expect(CutOff.vpn.cutsOff(nil), "away from home, through the VPN")
        #expect(!CutOff.vpn.cutsOff(.wifi(band: .fiveGHz, guest: false)))
        #expect(!CutOff.vpn.cutsOff(.wifi(band: nil, guest: true)))
        #expect(!CutOff.vpn.cutsOff(.ethernet(port: "ETH1")))
        #expect(CutOff.vpn.isImmediate)
    }

    @Test("The This iPhone warning: a restart or a restore, always")
    func restartCutsOff() {
        for connection: DeviceConnection? in [
            .wifi(band: .fiveGHz, guest: false), .wifi(band: nil, guest: true), .ethernet(port: "ETH1"),
            .other(interface: "wg0"), nil,
        ] {
            #expect(CutOff.restart.cutsOff(connection))
            #expect(!CutOff.nothing.cutsOff(connection))
        }
    }

    // MARK: - Asking

    @Test("Turning Wi-Fi off asks first, with the warning: No sends nothing, Yes makes the change and reads it back")
    func askFirst() async throws {
        let home = try await Household()
        guard case .wifi(_, guest: false) = home.router.devices.thisDeviceConnection else {
            Issue.record(
                "The demo's iPhone isn't on Wi-Fi: \(String(describing: home.router.devices.thisDeviceConnection))")
            return
        }
        let (asked, cancelled) = await home.perform(Self.wifi(false), confirm: false)
        let question = try #require(asked)
        #expect(question.text == FunctionCatalog.function(named: "wifi.set_enabled")?.question)
        #expect(question.warning == ChangeCoordinator.thisIPhoneWarning)
        #expect(question.confirm == "Turn off")
        guard case .cancelled = cancelled else {
            Issue.record("\(cancelled)")
            return
        }
        #expect(await home.demo.changes.isEmpty)

        let (_, outcome) = await home.perform(Self.wifi(false))
        guard case .done = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(await home.demo.changes.count == 1)
        #expect(home.router.wifi.isOn == false, "read back")
        #expect(home.waits.states.first == .reconnecting, "it waited for the router, as this iPhone is on Wi-Fi")
        #expect(home.router.state == .demo)
        #expect(home.changes.running == nil && home.changes.failure == nil)

        let (onQuestion, on) = await home.perform(Self.wifi(true))
        #expect(onQuestion == nil, "turning it on doesn't ask")
        #expect(on.result != nil)
        #expect(home.router.wifi.isOn == true)
    }

    @Test("A question of the screen's own, and no warning when the change doesn't cut this iPhone off")
    func ownQuestion() async throws {
        let home = try await Household()
        let change = Change(
            "wireguard.delete_client", arguments: ["name": "Anna-iPhone"], question: "Delete “Anna-iPhone”?",
            confirm: "Delete", details: [ChangeDetail(label: "VPN device", value: "Anna-iPhone")]
        ) { try await $0.wireguard.deleteClient(name: "Anna-iPhone") }
        let (question, outcome) = await home.perform(change)
        #expect(question?.text == "Delete “Anna-iPhone”?")
        #expect(question?.confirm == "Delete")
        #expect(question != nil && question?.warning == nil)
        #expect(question?.details == [ChangeDetail(label: "VPN device", value: "Anna-iPhone")])
        #expect(outcome.result != nil)
        #expect(home.router.more.vpnClients.value?.map(\.alias) == ["Thomas-Laptop"], "read back")
    }

    @Test("The confirm button says what it does, and secrets don't show")
    func confirmTitles() {
        let title = { ChangeCoordinator.confirmTitle(for: FunctionCatalog.function(named: $0)) }
        #expect(title("wifi.set_enabled") == "Turn off")
        #expect(title("wifi.set_guest_enabled") == "Turn off")
        #expect(title("wireguard.set_server_enabled") == "Turn off")
        #expect(title("scheduler.enable_wifi_schedule") == "Turn on")
        #expect(title("scheduler.set_wifi_schedule") == "Turn on")
        #expect(title("nmc.reboot") == "Restart")
        #expect(title("wifi.set_network") == "Save")
        #expect(title("wifi.set_guest_network") == "Save")
        #expect(ChangeDetail.secret("Password").value == "••••••••")
    }

    @Test("Questions and failures show in the topmost view; a question there goes when it goes")
    func hosts() async throws {
        let home = try await Household()
        let changes = home.changes
        let main = UUID()
        let sheet = UUID()
        changes.hostAppeared(main)
        changes.hostAppeared(sheet)
        let task = Task { await changes.perform(Self.wifi(false)) }
        #expect(await Self.yield { changes.question != nil })
        #expect(changes.question?.host == sheet)
        changes.hostDisappeared(sheet)
        guard case .cancelled = await task.value else {
            Issue.record("The question went with its view")
            return
        }
        #expect(await home.demo.changes.isEmpty)

        changes.hostAppeared(sheet)
        let failed = await changes.perform(
            Change("dhcp.add_static_lease", arguments: ["mac": "02:00:00:00:00:0D"]) {
                try await $0.dhcp.addStaticLease(mac: "02:00:00:00:00:0D", ip: "192.168.1.60")
            })
        guard case .failed = failed else {
            Issue.record("\(failed)")
            return
        }
        #expect(changes.failure?.host == sheet)
        changes.hostDisappeared(sheet)
        #expect(changes.failure?.host == main)
    }

    @Test("A new question answers the one on show \"no\", and an answer to a question that's gone is ignored")
    func newQuestion() async throws {
        let home = try await Household()
        let changes = home.changes
        let first = Task { await changes.perform(Self.wifi(false)) }
        #expect(await Self.yield { changes.question != nil })
        let old = try #require(changes.question?.id)
        let second = Task { await changes.perform(Self.wifi(false)) }
        #expect(await Self.yield { changes.question.map { $0.id != old } ?? false })
        guard case .cancelled = await first.value else {
            Issue.record("The first question wasn't answered")
            return
        }
        changes.answer(true, to: old)
        #expect(changes.question != nil, "the old sheet's answer doesn't count")
        changes.answer(false)
        guard case .cancelled = await second.value else {
            Issue.record("The second question wasn't answered")
            return
        }
        #expect(await home.demo.changes.isEmpty)
    }

    // MARK: - One at a time

    @Test("One change at a time: the next waits until the one before is read back")
    func oneAtATime() async throws {
        let home = try await Household()
        await home.connection.set(changeTime: .milliseconds(30))
        let rename = { (mac: String, name: String) in
            Change("devices.rename", arguments: ["key": .string(mac), "name": .string(name)], key: mac) {
                try await $0.devices.rename(key: mac, name: name)
            }
        }
        let changes = home.changes
        let first = Task { await changes.perform(rename("02:00:00:00:00:0E", "Home server")) }
        let second = Task { await changes.perform(rename("02:00:00:00:00:0D", "Office printer")) }
        #expect(await Self.yield { !changes.waiting.isEmpty })
        #expect(changes.isBusy("02:00:00:00:00:0E") && changes.isBusy("02:00:00:00:00:0D"))
        _ = await (first.value, second.value)
        #expect(await home.connection.mostChangesRunning == 1)
        #expect(home.router.devices.device("02:00:00:00:00:0E")?.name == "Home server")
        #expect(home.router.devices.device("02:00:00:00:00:0D")?.name == "Office printer")
        #expect(!changes.isBusy("02:00:00:00:00:0E") && !changes.isBusy("02:00:00:00:00:0D"))
    }

    // MARK: - Read back

    @Test("A change the router makes after it answers: read back until the stores show it, the control busy meanwhile")
    func readBackUntilShown() async throws {
        let home = try await Household()
        let looks = Looks()
        var change = GuestSwitch.change(true, hours: 1)
        let shows = try #require(change.shows)
        // An Internet Box 5 Pro turns the guest Wi-Fi on a moment after it answers: here, at the third look.
        change.shows = { router in
            looks.count += 1
            if looks.count == 2 { looks.busy = router.changes.isBusy("wifi.set_guest_enabled") }
            return looks.count >= 3 && shows(router)
        }
        let before = await home.demo.requests.count
        let (_, outcome) = await home.perform(change)
        #expect(outcome.result != nil)
        #expect(looks.count == 3 && looks.busy)
        #expect(await home.calls(since: before).filter { $0 == "NMC/Guest:get" }.count == 3)
        #expect(home.waits.states.count == 2, "it waited before reading again")
        #expect(home.router.wifi.isGuestOn == true)
    }

    @Test("A change that doesn't show: read back again for 30 seconds, then left as the router says")
    func readBackGivesUp() async throws {
        let home = try await Household()
        let looks = Looks()
        var change = WiFiView.turn(true)
        change.shows = { _ in
            looks.count += 1
            return false
        }
        let (_, outcome) = await home.perform(change)
        #expect(outcome.result != nil)
        #expect(looks.count == 16, "at once, then every 2 seconds for 30 seconds")
        #expect(home.changes.failure == nil)
        #expect(!home.changes.isBusy("wifi.set_enabled"))
    }

    @Test("The Wi-Fi switches show their change once the access points follow, not just the setting")
    func showsAccessPoints() async throws {
        let home = try await Household()
        let wifi = home.router.wifi
        let wifiOn = try #require(WiFiView.turn(true).shows)
        let wifiOff = try #require(WiFiView.turn(false).shows)
        let guestOn = try #require(GuestSwitch.change(true, hours: 0).shows)
        var summary = try #require(wifi.summary.value)
        #expect(wifiOn(home.router))
        #expect(!wifiOff(home.router))
        // An Internet Box 5 Pro has the new setting at once, and switches its access points a few seconds later.
        summary.enabled = false
        wifi.summary.value = summary
        #expect(!wifiOff(home.router))
        summary.networks = summary.networks.map { network in
            var network = network
            network.isUp = false
            return network
        }
        wifi.summary.value = summary
        #expect(wifiOff(home.router))
        wifi.guest.value?.isEnabled = true
        #expect(!guestOn(home.router))
        summary.networks = summary.networks.map { network in
            var network = network
            network.isUp = network.isGuest
            return network
        }
        wifi.summary.value = summary
        #expect(guestOn(home.router))
    }

    // MARK: - Expected disconnections

    @Test("A restart: the router goes away and answers again, then everything is read again")
    func restartAndBack() async throws {
        let home = try await Household()
        await home.connection.set(
            outage: .init(endpoint: "NMC:reboot", reachesRouter: false, answered: true, calls: 3))
        let before = await home.demo.requests.count
        let (question, outcome) = await home.perform(Self.restart)
        #expect(question?.warning == ChangeCoordinator.thisIPhoneWarning)
        #expect(question?.confirm == "Restart")
        guard case .done = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(await home.connection.unanswered == 3)
        #expect(home.waits.states.count == 3 && home.waits.states.allSatisfy { $0 == .restarting })
        #expect(home.router.state == .demo)
        let calls = await home.calls(since: before)
        #expect(calls.contains("NMC/Reboot:get"), "the Router screen's starts")
        #expect(calls.contains("Scheduler:getCompleteSchedules"), "the devices' schedules")
        #expect(home.changes.failure == nil)
    }

    @Test("A router that doesn't answer again in time: the change can't be checked, and a failure says so")
    func restartNotBack() async throws {
        let home = try await Household()
        await home.connection.set(
            outage: .init(endpoint: "NMC:reboot", reachesRouter: false, answered: true, calls: .max))
        let (_, outcome) = await home.perform(Self.restart)
        guard case .unconfirmed = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect((80...95).contains(home.waits.states.count), "3 minutes, a try every 2 s")
        #expect(home.changes.failure?.message == ChangeFailure.notReachedAgain(restart: true).message)
        #expect(home.router.state == .demo)
    }

    @Test("An answer lost with the connection, as expected: what the router did is read back, without a failure")
    func lostAnswer() async throws {
        let home = try await Household()
        await home.connection.set(
            outage: .init(endpoint: "NMC/Wifi:set", reachesRouter: true, answered: false, calls: 2))
        let (_, outcome) = await home.perform(Self.wifi(false))
        guard case .unconfirmed = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(home.waits.states == [.reconnecting, .reconnecting, .reconnecting], "5 s to settle, then 2 tries")
        #expect(await home.demo.changes.count == 1)
        #expect(home.router.wifi.isOn == false, "read back")
        #expect(home.changes.failure == nil)
    }

    // MARK: - Failures

    @Test("Failures in plain words, with the router's reasons under Details")
    func failures() async throws {
        let home = try await Household()
        let lease = await home.changes.perform(
            Change("dhcp.add_static_lease", arguments: ["mac": "02:00:00:00:00:0D"]) {
                try await $0.dhcp.addStaticLease(mac: "02:00:00:00:00:0D", ip: "192.168.1.60")
            })
        guard case .failed(let refused) = lease else {
            Issue.record("\(lease)")
            return
        }
        #expect(refused.message == "The router didn't accept this change.")
        #expect(refused.details == "Function execution failed (addStaticLease)")
        #expect(home.changes.failure?.id == refused.id)

        // The app's own checks, before anything is sent.
        let sent = await home.demo.changes.count
        let named = await home.changes.perform(
            Change("wireguard.add_client", arguments: ["name": "x"]) { try await $0.wireguard.addClient(name: "x") })
        guard case .failed(let wrongName) = named else {
            Issue.record("\(named)")
            return
        }
        #expect(wrongName.message.hasPrefix("The VPN device's name must be 3 to 16"))
        #expect(wrongName.details == nil)
        #expect(await home.demo.changes.count == sent)

        // A lost connection when none was expected.
        await home.connection.set(
            outage: .init(endpoint: "LEDs/LED/Status:set", reachesRouter: false, answered: false, calls: 0))
        let light = await home.changes.perform(
            Change("led.set", arguments: ["type": "Status"]) { try await $0.led.set(.status, brightness: 20) })
        guard case .failed(let lost) = light else {
            Issue.record("\(light)")
            return
        }
        #expect(lost.message == "Netzli lost the connection to the router.")
        #expect(lost.explanation == "The change may not have been made.")
    }

    @Test("Not sent while the connection fails as a whole")
    func notSent() async throws {
        let home = try await Household()
        home.router.expectDisconnection(restart: false)
        let outcome = await home.changes.perform(
            Change("led.set", arguments: ["type": "Status"]) { try await $0.led.set(.status, brightness: 20) })
        guard case .failed(let failure) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(failure.message == ChangeFailure.notSent.message)
        #expect(await home.demo.changes.isEmpty)
        home.router.endExpectedDisconnection(reached: true)
        #expect(home.router.state == .demo)
    }

    // MARK: - Reading back

    @Test("A time limit's change reaches the device's screen and Internet blocking's list of devices with a limit")
    func timeLimitReadBack() async throws {
        let home = try await Household()
        let devices = home.router.devices
        await devices.loadAllTimeLimits()
        #expect(devices.allTimeLimits.value?["02:00:00:00:00:06"]?.limit?.hasLimit == true, "Lena's hour")

        let deleted = await home.changes.perform(
            Change("mst.delete", arguments: ["mac": "02:00:00:00:00:06"]) {
                try await $0.mst.delete(mac: "02:00:00:00:00:06")
            })
        #expect(deleted.result != nil)
        #expect(devices.timeLimits["02:00:00:00:00:06"]?.value == DeviceTimeLimit())
        #expect(devices.allTimeLimits.value?.keys.contains("02:00:00:00:00:06") == false)

        let set = await home.changes.perform(
            Change("mst.set", arguments: ["mac": "02:00:00:00:00:0E"]) {
                try await $0.mst.set(mac: "02:00:00:00:00:0E", minutesPerDay: 90)
            })
        #expect(set.result != nil)
        #expect(devices.allTimeLimits.value?["02:00:00:00:00:0E"]?.limit?.hasLimit == true)
    }

    @Test("Every Everyday and Advanced change says what to read back, and the stores can read it")
    func readBack() throws {
        let changes = FunctionCatalog.functions.filter {
            [.everyday, .advanced].contains($0.tier) && $0.changesSomething
        }
        #expect(changes.count > 20)
        let arguments: [String: JSONValue] = ["mac": "02:00:00:00:00:06"]
        for function in changes {
            let reads = function.readBack?.functions ?? []
            for read in reads {
                #expect(
                    Reload.reload(reading: read, arguments: arguments) != nil || Reload.readByScreens.contains(read),
                    "\(function.name): \(read)")
            }
            #expect(
                !Reload.after(function, arguments: arguments).isEmpty
                    || reads.contains(where: Reload.readByScreens.contains)
                    || ["devices.wake_on_lan", "wifi.scan"].contains(function.name),
                "\(function.name) reads nothing back")
        }
        let block = try #require(FunctionCatalog.function(named: "devices.block"))
        #expect(Reload.after(block, arguments: arguments) == [.schedules, .timeLimit(mac: "02:00:00:00:00:06")])
        let channel = try #require(FunctionCatalog.function(named: "wifi.set_channel"))
        #expect(Reload.after(channel, arguments: ["band": "5GHz", "channel": 36]) == [.radios, .wifi])
    }
}
