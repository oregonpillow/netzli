import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// 07 › P6.3: what the actions in Shortcuts do, say and ask, against the demo's household (06 › Actions, *Testing*).
@MainActor
@Suite("Actions")
struct ActionTests {
    static let home = EntityTests.profile("SN0000000001", "Home")
    /// The demo's devices: Anna's iPhone without a schedule, Lena's laptop with one that's off, Lena's iPad blocked
    /// every night, the Switch blocked all week, and a MAC the demo doesn't have.
    static let annasIPhone = "02:00:00:00:00:07"
    static let lenasLaptop = "02:00:00:00:00:05"
    static let lenasIPad = "02:00:00:00:00:06"
    static let nintendoSwitch = "02:00:00:00:00:02"
    static let gone = "02:00:00:00:00:99"

    /// The demo's household on a Tuesday afternoon, when Lena's iPad is allowed.
    static func household() throws -> DemoRouter {
        try DemoRouter.household(now: TestDates.tuesday(at: 15), calendar: TestDates.calendar)
    }

    @Test("Check internet: working, the line, the public address, the speed now and the uptime")
    func checkInternet() async throws {
        let (actions, _) = Self.actions(FakeActionHost(demo: try Self.household()))
        let (status, sentence) = try await actions.checkInternet(on: nil)
        #expect(status.isWorking)
        #expect(status.connectionType?.isEmpty == false)
        #expect(status.publicIPv4Address?.isEmpty == false)
        let download = try #require(status.download)
        #expect(download > 0 && download == (download * 10).rounded() / 10)
        #expect(status.upload != nil)
        #expect((status.uptime?.value ?? 0) > 0)
        #expect(String(localized: sentence).hasPrefix("Your internet is working. Right now it's using "))
        #expect(Actions.mbps(123_456_789) == 123.5)
    }

    @Test("Get devices: filtered as the list is, and how many are connected")
    func devices() async throws {
        let (actions, _) = Self.actions(FakeActionHost(demo: try Self.household()))
        let (connected, sentence) = try await actions.devices(.all, connectedOnly: true, on: nil)
        #expect(!connected.isEmpty && connected.allSatisfy(\.isConnected))
        let (all, _) = try await actions.devices(.all, connectedOnly: false, on: nil)
        #expect(all.count == 18 && all.count > connected.count)
        // On the home or the guest Wi-Fi.
        let wifi = connected.filter { $0.network.contains("Wi-Fi") }.count
        #expect(
            String(localized: sentence)
                == "\(connected.count) devices are connected: \(wifi) on Wi-Fi and \(connected.count - wifi) wired.")
        let (wired, wiredSentence) = try await actions.devices(.wired, connectedOnly: false, on: nil)
        #expect(!wired.isEmpty && String(localized: wiredSentence) == "\(wired.count) devices")
    }

    @Test("Is device connected: how, or not, or gone")
    func isConnected() async throws {
        let (actions, _) = Self.actions(FakeActionHost(demo: try Self.household()))
        let iPhone = try await Self.device(Self.annasIPhone)
        let (connected, sentence) = try await actions.isConnected(iPhone)
        #expect(connected && String(localized: sentence).hasPrefix("\(iPhone.name) is connected, on "))
        let laptop = try await Self.device(Self.lenasLaptop)
        let (offline, offlineSentence) = try await actions.isConnected(laptop)
        #expect(!offline && String(localized: offlineSentence) == "\(laptop.name) isn't connected.")
        let gone = DeviceEntity(gone: EntityID(serialNumber: AppModel.demoProfile().serialNumber, key: Self.gone))
        await #expect(throws: RouterAccessError.deviceGone(Self.gone)) { try await actions.isConnected(gone) }
    }

    @Test("Block and allow internet, as the device's switch does")
    func blockAndAllow() async throws {
        let demo = try Self.household()
        let (actions, questions) = Self.actions(FakeActionHost(demo: demo))
        let iPhone = try await Self.device(Self.annasIPhone)
        #expect(String(localized: try await actions.block(iPhone)) == "\(iPhone.name) can't use the internet now.")
        #expect(await Self.endpoints(demo).contains("Scheduler:addSchedule"))
        #expect(String(localized: try await actions.allow(iPhone)) == "\(iPhone.name) can use the internet again.")
        // A schedule of its own: it follows it again, and it allows the iPad on a Tuesday afternoon.
        let iPad = try await Self.device(Self.lenasIPad)
        #expect(
            String(localized: try await actions.block(iPad))
                == "\(iPad.name) follows its schedule again. It's allowed now.")
        #expect(questions.asked.isEmpty)
    }

    @Test("Change schedule for now: only with a schedule of the device's own, that's on and changes")
    func changeSchedule() async throws {
        let demo = try Self.household()
        let (actions, _) = Self.actions(FakeActionHost(demo: demo))
        let iPad = try await Self.device(Self.lenasIPad)
        #expect(
            String(localized: try await actions.changeSchedule(iPad, to: .blockUntilNextChange))
                == "\(iPad.name) is blocked until its schedule next allows.")
        #expect(
            String(localized: try await actions.changeSchedule(iPad, to: .follow))
                == "\(iPad.name) follows its schedule again. It's allowed now.")

        let iPhone = try await Self.device(Self.annasIPhone)
        await #expect(throws: ActionError.noSchedule(iPhone.name)) {
            try await actions.changeSchedule(iPhone, to: .follow)
        }
        let laptop = try await Self.device(Self.lenasLaptop)
        await #expect(throws: ActionError.scheduleOff(laptop.name)) {
            try await actions.changeSchedule(laptop, to: .allowUntilNextChange)
        }
        #expect(
            String(localized: try await actions.changeSchedule(laptop, to: .follow))
                == "\(laptop.name) can use the internet again.")
        // Blocked all week: it never changes.
        let console = try await Self.device(Self.nintendoSwitch)
        let before = await demo.changes.count
        await #expect(throws: ActionError.noSchedule(console.name)) {
            try await actions.changeSchedule(console, to: .allowUntilNextChange)
        }
        #expect(await demo.changes.count == before)
    }

    @Test("Wake device; a device the cache doesn't list is looked for first")
    func wake() async throws {
        let demo = try Self.household()
        let (actions, _) = Self.actions(FakeActionHost(demo: demo))
        let serial = AppModel.demoProfile().serialNumber
        let unlisted = DeviceEntity(gone: EntityID(serialNumber: serial, key: Self.annasIPhone))
        #expect(
            String(localized: try await actions.wake(unlisted))
                == "Sent. The device shows as connected once it's awake.")
        #expect(await Self.endpoints(demo) == ["WOL:sendWakeOnLan"])
        let gone = DeviceEntity(gone: EntityID(serialNumber: serial, key: Self.gone))
        await #expect(throws: RouterAccessError.deviceGone(Self.gone)) { try await actions.wake(gone) }
        #expect(await Self.endpoints(demo).count == 1)
    }

    @Test("The guest Wi-Fi: off asks first, with the warning when this iPhone is on it; on for a while")
    func guestWiFi() async throws {
        let demo = try Self.household()
        let host = FakeActionHost(demo: demo, connection: .wifi(band: .fiveGHz, guest: true))
        let (actions, questions) = Self.actions(host)
        let (on, _) = try await actions.guestWiFi(on: nil)
        #expect(on.isOn && on.name?.isEmpty == false && !on.devices.isEmpty)

        questions.answer = false
        await #expect(throws: CancellationError.self) {
            try await actions.setGuestWiFi(false, for: .fourHours, askFirst: true, on: nil)
        }
        #expect(await Self.endpoints(demo).isEmpty)
        #expect(
            questions.asked == [
                ActionQuestion(
                    text: "Turn off the guest Wi-Fi? Devices on it will lose their connection.",
                    warning: "This iPhone will lose its connection to the router too.", confirm: "Turn off")
            ])
        questions.answer = true
        let off = try await actions.setGuestWiFi(false, for: .fourHours, askFirst: true, on: nil)
        #expect(String(localized: off) == "The guest Wi-Fi is off.")
        let (status, sentence) = try await actions.guestWiFi(on: nil)
        #expect(!status.isOn && status.turnsOff == nil && String(localized: sentence) == "The guest Wi-Fi is off.")

        let sentOn = try await actions.setGuestWiFi(true, for: .fourHours, askFirst: true, on: nil)
        #expect(String(localized: sentOn).hasPrefix("The guest Wi-Fi is on. It turns off "))
        #expect(questions.asked.count == 2, "turning it on asks nothing")
        let (later, _) = try await actions.guestWiFi(on: nil)
        let turnsOff = try #require(later.turnsOff)
        #expect(later.isOn && abs(turnsOff.timeIntervalSinceNow - 4 * 3600) < 60)
        let forever = try await actions.setGuestWiFi(true, for: .untilTurnedOff, askFirst: false, on: nil)
        #expect(String(localized: forever) == "The guest Wi-Fi is on.")
    }

    @Test("When the guest Wi-Fi turns off, in words")
    func guestOn() {
        let now = TestDates.tuesday(at: 15)
        let calendar = TestDates.calendar
        func sentence(_ hours: Double) -> String {
            String(
                localized: Actions.guestOn(until: now.addingTimeInterval(hours * 3600), now: now, calendar: calendar))
        }
        #expect(sentence(4).hasPrefix("The guest Wi-Fi is on. It turns off at "))
        #expect(sentence(12).hasPrefix("The guest Wi-Fi is on. It turns off tomorrow at "))
        #expect(sentence(48).hasPrefix("The guest Wi-Fi is on. It turns off on "))
    }

    @Test("Share Wi-Fi: the guest network while it's on, otherwise the home network")
    func sharedNetwork() async throws {
        let (actions, _) = Self.actions(FakeActionHost(demo: try Self.household()))
        let guest = try await actions.sharedNetwork(nil, on: nil)
        let home = try await actions.sharedNetwork(.home, on: nil)
        #expect(guest.isGuest && !home.isGuest && guest.ssid != home.ssid)
        #expect(guest.password?.isEmpty == false && home.password?.isEmpty == false)
        _ = try await actions.setGuestWiFi(false, for: .fourHours, askFirst: false, on: nil)
        #expect(try await actions.sharedNetwork(nil, on: nil).ssid == home.ssid)
        #expect(try await actions.sharedNetwork(.guest, on: nil).ssid == guest.ssid)
    }

    @Test("Turn Wi-Fi off: asks first unless told not to, and warns only a device on Wi-Fi")
    func wifi() async throws {
        let demo = try Self.household()
        let (actions, questions) = Self.actions(FakeActionHost(demo: demo, connection: .ethernet(port: "ETH1")))
        try await actions.setWiFi(false, askFirst: true, on: nil)
        #expect(
            questions.asked == [
                ActionQuestion(
                    text: "Turn off all Wi-Fi networks? Every wireless device will lose its connection.", warning: nil,
                    confirm: "Turn off")
            ])
        try await actions.setWiFi(true, askFirst: true, on: nil)
        try await actions.setWiFi(false, askFirst: false, on: nil)
        #expect(questions.asked.count == 1)
        #expect(await Self.endpoints(demo) == ["NMC/Wifi:set", "NMC/Wifi:set", "NMC/Wifi:set"])
    }

    @Test("Router lights: below 30 percent, off")
    func lights() async throws {
        let demo = try Self.household()
        let (actions, _) = Self.actions(FakeActionHost(demo: demo))
        try await actions.setLights(.both, brightness: 20, on: nil)
        try await actions.setLights(.wifi, brightness: 60, on: nil)
        let calls = await Self.calls(demo)
        #expect(
            calls.map(\.endpoint) == ["LEDs/LED/Status:set", "LEDs/LED/Wireless:set", "LEDs/LED/Wireless:set"])
        #expect(calls.map { $0.parameters["Brightness"] } == [0, 0, 60])
    }

    @Test("Turn a VPN device on or off")
    func vpnClient() async throws {
        let demo = try Self.household()
        let host = FakeActionHost(demo: demo)
        let (actions, _) = Self.actions(host)
        let clients: [VPNClientEntity] = await EntityCatalog(source: host).all()
        let client = try #require(clients.first)
        try await actions.setVPNClient(client, on: false)
        #expect(await Self.calls(demo).last?.parameters["parameters"]?["Enable"] == false)
    }

    @Test("Restart: asks first, always with the warning; cancelled, it changes nothing")
    func restart() async throws {
        let demo = try Self.household()
        let (actions, questions) = Self.actions(FakeActionHost(demo: demo, connection: nil))
        questions.answer = false
        await #expect(throws: CancellationError.self) { try await actions.restart(askFirst: true, on: nil) }
        #expect(await Self.endpoints(demo).isEmpty)
        #expect(
            questions.asked == [
                ActionQuestion(
                    text: "Restart the router? Internet and Wi-Fi will be down for a few minutes.",
                    warning: "This iPhone will lose its connection to the router too.", confirm: "Restart")
            ])
        questions.answer = true
        let sentence = try await actions.restart(askFirst: true, on: nil)
        #expect(
            String(localized: sentence) == "Your router is restarting. Internet and Wi-Fi are back in about 3 minutes.")
        #expect(await Self.endpoints(demo) == ["NMC:reboot"])
    }

    @Test("A saved router: what changed goes into its cache")
    func cache() async throws {
        let demo = try Self.household()
        let host = FakeActionHost(profiles: [Self.home])
        var (actions, _) = Self.actions(host)
        actions.access.link = { profile, _ in EntityTests.link(profile, connection: demo, answers: true) }
        var snapshot = Snapshot(serialNumber: Self.home.serialNumber)
        snapshot.devices = Cached(value: try await InternetBox(connection: demo).devices.summary(), updated: .now)
        host.snapshots[Self.home.serialNumber] = snapshot
        let iPhone = try #require(
            DeviceEntity.entities(of: Self.home, in: snapshot, namingRouter: false).first {
                $0.macAddress == Self.annasIPhone
            })
        #expect(iPhone.isListed && iPhone.serialNumber == Self.home.serialNumber)

        _ = try await actions.block(iPhone)
        let schedule = host.snapshots[Self.home.serialNumber]?.schedules?.value.first { $0.id == Self.annasIPhone }
        #expect(schedule?.isEnabled == true && schedule?.blocksAllWeek == true)
        _ = try await actions.setGuestWiFi(false, for: .oneHour, askFirst: false, on: nil)
        #expect(host.snapshots[Self.home.serialNumber]?.guest?.value.isEnabled == false)
        _ = try await actions.checkInternet(on: Self.home.serialNumber)
        #expect(host.snapshots[Self.home.serialNumber]?.wan?.value.isConnected == true)
        // *Get guest Wi-Fi* reads the devices and their schedules.
        _ = try await actions.guestWiFi(on: nil)
        #expect((host.snapshots[Self.home.serialNumber]?.schedules?.value.count ?? 0) > 1)
    }

    @Test("Cut off by its own change: done. Otherwise, the router isn't answering")
    func cutOff() async throws {
        let demo = try Self.household()
        let host = FakeActionHost(profiles: [Self.home])
        var (actions, _) = Self.actions(host)
        let connection = CuttingOff(demo: demo)
        actions.access.link = { profile, _ in EntityTests.link(profile, connection: connection, answers: true) }
        _ = try await actions.restart(askFirst: false, on: nil)
        try await actions.setWiFi(false, askFirst: false, on: nil)
        _ = try await actions.setGuestWiFi(false, for: .oneHour, askFirst: false, on: nil)
        await #expect(throws: RouterAccessError.notAnswering) {
            try await actions.setLights(.status, brightness: 100, on: nil)
        }
    }

    @Test("Asking first only once the router answers")
    func unreachable() async throws {
        let demo = try Self.household()
        let (actions, questions) = Self.actions(FakeActionHost(profiles: [Self.home]))
        var unanswered = actions
        unanswered.access.link = { profile, _ in EntityTests.link(profile, connection: demo, answers: false) }
        await #expect(throws: RouterAccessError.unreachable) { try await unanswered.restart(askFirst: true, on: nil) }
        await #expect(throws: RouterAccessError.noRouter) {
            try await unanswered.restart(askFirst: true, on: "SN0000000009")
        }
        #expect(questions.asked.isEmpty)
        #expect(await demo.changes.isEmpty)
    }

    @Test("The Advanced actions run only while Advanced mode is on, and ask the router nothing otherwise")
    func advancedModeOff() async throws {
        let demo = try Self.household()
        let host = FakeActionHost(demo: demo)
        let rules: [PortForwardEntity] = await EntityCatalog(source: host).all()
        let rule = try #require(rules.first)
        let requests = await demo.requests.count
        host.advancedMode = false
        let (actions, _) = Self.actions(host)
        await #expect(throws: ActionError.advancedModeOff) { try await actions.setPortForwarding(rule, on: false) }
        await #expect(throws: ActionError.advancedModeOff) { try await actions.setDNSServers([], on: nil) }
        #expect(await demo.requests.count == requests)
    }

    @Test("Turn port forwarding on or off: the rules go into the cache")
    func portForwarding() async throws {
        let demo = try Self.household()
        let host = FakeActionHost(profiles: [Self.home])
        var (actions, _) = Self.actions(host)
        actions.access.link = { profile, _ in EntityTests.link(profile, connection: demo, answers: true) }
        var snapshot = Snapshot(serialNumber: Self.home.serialNumber)
        let rules = PortForwardingRule.list(in: try await InternetBox(connection: demo).firewall.portForwarding().body)
        snapshot.portForwarding = Cached(value: rules, updated: .now)
        let entities = PortForwardEntity.entities(of: Self.home, in: snapshot, namingRouter: false)
        let rule = try #require(entities.first { $0.isOn })
        try await actions.setPortForwarding(rule, on: false)
        #expect(await Self.endpoints(demo) == ["Firewall:setPortForwarding", "Firewall:commit"])
        let cached = host.snapshots[Self.home.serialNumber]?.portForwarding?.value.first { $0.id == rule.ruleID }
        #expect(cached?.isEnabled == false)
    }

    @Test("Set DNS servers for devices: checked first, as the router's web page checks them")
    func dnsServers() async throws {
        let demo = try Self.household()
        let (actions, _) = Self.actions(FakeActionHost(demo: demo))
        let set = try await actions.setDNSServers([" 192.168.1.53 ", ""], on: nil)
        #expect(String(localized: set) == "Devices use the new DNS servers when they next reconnect.")
        let reset = try await actions.setDNSServers([], on: nil)
        #expect(String(localized: reset) == "Devices ask the router again when they next reconnect.")
        #expect(await Self.calls(demo).map { $0.parameters["DNSServers"] } == ["192.168.1.53", ""])
        await #expect(throws: RouterAccessError.invalidInput("“192.168.1” isn't an IPv4 address.")) {
            try await actions.setDNSServers(["192.168.1"], on: nil)
        }
        await #expect(throws: RouterAccessError.invalidInput("Give at most 2 DNS servers, not 3.")) {
            try await actions.setDNSServers(["1.1.1.1", "8.8.8.8", "9.9.9.9"], on: nil)
        }
        #expect(await Self.calls(demo).count == 2)
    }

    // MARK: - Helpers

    /// Actions that record the questions they ask, and answer them with `questions.answer`.
    static func actions(_ host: FakeActionHost) -> (Actions, Questions) {
        let questions = Questions()
        let actions = Actions(host: host) { question in
            questions.asked.append(question)
            guard questions.answer else { throw CancellationError() }
        }
        return (actions, questions)
    }

    /// One of the demo's devices, as Shortcuts' picker gives it.
    static func device(_ mac: String) async throws -> DeviceEntity {
        let host = FakeActionHost(demo: try household())
        let devices: [DeviceEntity] = await EntityCatalog(source: host).all()
        return try #require(devices.first { $0.macAddress == mac })
    }

    /// The changes the demo was asked to make.
    static func calls(_ demo: DemoRouter) async -> [RouterCall] {
        await demo.changes.compactMap { (request: RouterRequest) -> RouterCall? in
            guard case .call(let call) = request else { return nil }
            return call
        }
    }

    static func endpoints(_ demo: DemoRouter) async -> [String] {
        await calls(demo).map(\.endpoint)
    }
}

/// The questions an action asked, and the answer to them.
@MainActor
final class Questions {
    var asked: [ActionQuestion] = []
    var answer = true
}

/// The app, as the actions see it.
@MainActor
final class FakeActionHost: ActionHost {
    var profiles: [RouterProfile]
    var activeSerial: String?
    var snapshots: [String: Snapshot] = [:]
    let demoRouter: DemoRouter?
    /// How this iPhone is connected to the router.
    var connection: DeviceConnection?
    var advancedMode = true

    init(
        profiles: [RouterProfile] = [], demo: DemoRouter? = nil,
        connection: DeviceConnection? = .wifi(band: .fiveGHz, guest: false)
    ) {
        self.profiles = profiles
        activeSerial = profiles.first?.serialNumber
        demoRouter = demo
        self.connection = connection
    }

    func entityRouters() async -> [RouterProfile] { demoRouter == nil ? profiles : [AppModel.demoProfile()] }
    func cachedSnapshot(of serialNumber: String) -> Snapshot? { demoRouter == nil ? snapshots[serialNumber] : nil }
    func password(serialNumber: String) -> String? { "secret" }
    func passwordRefused(serialNumber: String) {}

    func demo() async -> (profile: RouterProfile, connection: any RouterConnection)? {
        demoRouter.map { (AppModel.demoProfile(), $0) }
    }

    func updateSnapshot(of serialNumber: String?, _ update: (inout Snapshot) -> Void) {
        guard let serialNumber else { return }
        var snapshot = snapshots[serialNumber] ?? Snapshot(serialNumber: serialNumber)
        update(&snapshot)
        snapshots[serialNumber] = snapshot
    }

    func thisIPhoneConnection(to router: RouterProfile) -> DeviceConnection? { connection }
    func capabilities(of router: RouterProfile) -> Capabilities? { nil }
}

/// The demo, except that changes which cut a connection off lose it before the answer, as on Wi-Fi; and so do the
/// lights.
private struct CuttingOff: RouterConnection {
    let demo: DemoRouter

    func call(_ call: RouterCall) async throws -> RouterAnswer {
        if DemoRouter.isRead(call) { return try await demo.call(call) }
        _ = try await demo.call(call)
        throw RouterError.unreachable(underlying: URLError(.networkConnectionLost))
    }

    func download(path: String) async throws -> Data { try await demo.download(path: path) }
    func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        try await demo.upload(path: path, field: field, filename: filename, data: data)
    }
}
