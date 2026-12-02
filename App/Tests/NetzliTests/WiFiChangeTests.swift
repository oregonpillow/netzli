import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// The Wi-Fi tab's changes (07 › P3.3, 01 › Wi-Fi): what *Edit network* sends and checks, and, with the demo's router,
/// what the tab shows once each change is read back.
@MainActor
@Suite("Wi-Fi changes")
struct WiFiChangeTests {
    /// A band of the home or guest network, as the router lists its access point.
    static func network(
        _ accessPoint: String, band: WiFiBand?, ssid: String, password: String?, guest: Bool = false,
        encryption: String = "WPA2-Personal"
    ) -> WiFiNetwork {
        var security: [String: JSONValue] = ["ModeEnabled": .string(encryption)]
        if let password { security["KeyPassPhrase"] = .string(password) }
        return WiFiNetwork(
            accessPoint: AccessPoint(
                name: accessPoint, isGuest: guest, radio: nil,
                settings: [
                    "SSID": .string(ssid), "Security": .object(security), "Band": JSONValue(band?.rawValue),
                    "SSIDAdvertisementEnabled": true, "VAPStatus": "Up",
                ]))
    }

    static let home5 = network("wl0", band: .fiveGHz, ssid: "Home", password: "Sunflower-42")
    static let home24 = network("wl1", band: .twoPointFourGHz, ssid: "Home", password: "Sunflower-42")
    static let guest = network(
        "wlguest2", band: .twoPointFourGHz, ssid: "Visitors", password: "Welcome-to-us-1", guest: true)

    static func summary(_ networks: [WiFiNetwork], bandsShareSettings: Bool = true) -> WiFiSummary {
        WiFiSummary(enabled: true, bandsShareSettings: bandsShareSettings, wps: false, networks: networks)
    }

    /// A Wednesday at 23:00, during the Wi-Fi's off times every night, 21:00–07:00.
    static var wednesdayNight: Date {
        Calendar.current.nextDate(
            after: .now, matching: DateComponents(hour: 23, minute: 0, weekday: 4), matchingPolicy: .nextTime) ?? .now
    }

    // MARK: - Edit network

    @Test("Edit changes the whole home network, one band with settings of its own, or the guest network")
    func targets() throws {
        let shared = Self.summary([Self.home5, Self.home24, Self.guest])
        let home = try #require(NetworkTarget(card: [Self.home5, Self.home24], in: shared))
        #expect(home.band == nil && !home.isGuest && home.name == "Home" && home.password == "Sunflower-42")
        #expect(home.function == "wifi.set_network" && home.cutOff == .allHomeWiFi)
        #expect(NetworkTarget(card: [Self.home24], in: shared) == nil, "one band of several that share their settings")

        let own24 = Self.network("wl1", band: .twoPointFourGHz, ssid: "Home 2.4", password: "Sunflower-42")
        let apart = Self.summary([Self.home5, own24, Self.guest], bandsShareSettings: false)
        #expect(NetworkTarget(card: [own24], in: apart)?.band == .twoPointFourGHz)
        #expect(NetworkTarget(card: [own24], in: apart)?.cutOff == .homeWiFi(bands: [.twoPointFourGHz]))
        #expect(NetworkTarget(card: [Self.home5], in: apart)?.cutOff == .homeWiFi(bands: [.fiveGHz, .sixGHz]))
        let six = Self.network("wl2", band: .sixGHz, ssid: "Home 6", password: "Sunflower-42")
        #expect(
            NetworkTarget(card: [six], in: Self.summary([Self.home5, six], bandsShareSettings: false)) == nil,
            "wifi.set_network can't change 6 GHz alone")

        let guest = try #require(NetworkTarget(card: [Self.guest], in: shared))
        #expect(guest.isGuest && guest.band == nil)
        #expect(guest.function == "wifi.set_guest_network" && guest.cutOff == .guestWiFi)

        #expect(home.knowsPassword)
        let cached = Self.network("wl0", band: .fiveGHz, ssid: "Home", password: nil)
        #expect(
            NetworkTarget(card: [cached], in: Self.summary([cached]))?.knowsPassword == false,
            "the snapshot leaves the password out: Edit waits for the router")
    }

    @Test("Only what changed is sent, never the password among the arguments; an empty or current password keeps it")
    func onlyChanges() throws {
        let networks = [Self.home5, Self.home24, Self.guest]
        let target = try #require(NetworkTarget(card: [Self.home5, Self.home24], in: Self.summary(networks)))
        var edit = NetworkEdit(target)
        #expect(!edit.hasChanges && !edit.canSave(among: networks))
        edit.password = "Sunflower-42"
        #expect(edit.isCurrentPassword && edit.newPassword == nil && !edit.hasChanges)
        edit.isHidden = true
        #expect(edit.newVisibility == false && edit.canSave(among: networks) && !edit.changesHowToJoin)

        edit.name = "Home 2"
        edit.password = "Moonflower-43"
        #expect(edit.changesHowToJoin)
        let change = edit.change
        #expect(change.function == "wifi.set_network" && change.cutsOff == .allHomeWiFi)
        #expect(change.arguments == ["ssid": "Home 2", "visible": false])
        #expect(
            change.details == [
                ChangeDetail(label: "Name", value: "Home 2"), .secret("Password"),
                ChangeDetail(label: "Hidden network", value: "Yes"),
            ])
        let shared = edit.shared
        #expect(shared.ssid == "Home 2" && shared.password == "Moonflower-43" && shared.isHidden && !shared.isGuest)
    }

    @Test("A new name or password is checked as the web UI checks it, and must differ from the other network's")
    func checks() throws {
        let networks = [Self.home5, Self.home24, Self.guest]
        var edit = NetworkEdit(
            try #require(NetworkTarget(card: [Self.home5, Self.home24], in: Self.summary(networks))))
        edit.name = "Café"
        #expect(edit.nameProblem(among: networks) == .rule(.characters))
        edit.name = "Home "
        #expect(edit.nameProblem(among: networks) == .rule(.spaceAtEnd))
        edit.name = "Visitors"
        #expect(edit.nameProblem(among: networks) == .otherNetwork)
        edit.name = "Home"
        #expect(edit.nameProblem(among: networks) == nil)

        edit.password = "Short-1a"
        #expect(edit.passwordProblem(among: networks) == .rules)
        edit.password = "Welcome-to-us-1"
        #expect(edit.passwordProblem(among: networks) == .otherNetwork)
        #expect(!edit.canSave(among: networks))
        edit.password = "Moonflower-43"
        #expect(edit.passwordProblem(among: networks) == nil && edit.canSave(among: networks))

        // A name the web UI wouldn't take, but that the network has already, isn't checked (wifi.py: _check_changes).
        let accents = Self.network("wl0", band: .fiveGHz, ssid: "Müller", password: "Sonnenblume-42")
        var current = NetworkEdit(try #require(NetworkTarget(card: [accents], in: Self.summary([accents]))))
        current.password = "Moonflower-43"
        #expect(current.nameProblem(among: [accents]) == nil && current.canSave(among: [accents]))
    }

    @Test("Bands with the same name need the same password")
    func sameNameSamePassword() throws {
        let own24 = Self.network("wl1", band: .twoPointFourGHz, ssid: "Home 2.4", password: "Other-pass-24")
        let networks = [Self.home5, own24, Self.guest]
        let target = try #require(NetworkTarget(card: [own24], in: Self.summary(networks, bandsShareSettings: false)))
        var edit = NetworkEdit(target)
        edit.name = "Home"
        #expect(edit.nameProblem(among: networks) == .otherBand(.fiveGHz))
        edit.password = "Sunflower-42"
        #expect(edit.nameProblem(among: networks) == nil)
        #expect(edit.change.arguments == ["ssid": "Home", "band": "2.4GHz"])
        #expect(edit.change.details.first == ChangeDetail(label: "Band", value: "2.4 GHz"))
    }

    @Test("A network without encryption has no password, and the guest network can't be hidden")
    func openGuestNetwork() throws {
        let open = Self.network(
            "wlguest2", band: .twoPointFourGHz, ssid: "Visitors", password: nil, guest: true, encryption: "None")
        let target = try #require(NetworkTarget(card: [open], in: Self.summary([Self.home5, open])))
        #expect(target.isOpen && target.knowsPassword)
        var edit = NetworkEdit(target)
        edit.password = "Moonflower-43"
        edit.isHidden = true
        #expect(edit.newPassword == nil && edit.newVisibility == nil && !edit.hasChanges)
        edit.name = "Guests"
        #expect(edit.change.function == "wifi.set_guest_network" && edit.change.cutsOff == .guestWiFi)
        #expect(edit.shared.isOpen && edit.shared.canShare)
    }

    @Test("A new name and password: asked first with the warning, sent, and read back")
    func newNameAndPassword() async throws {
        let home = try await ChangeTests.Household()
        let wifi = home.router.wifi
        let card = try #require(wifi.homeCards.first)
        let target = try #require(NetworkTarget(card: card, in: wifi.summary.value))
        #expect(target.band == nil && target.name == "Müller" && wifi.homeCards.count == 1)
        var edit = NetworkEdit(target)
        edit.name = "Mueller"
        edit.password = "Gartenhaus-17"
        #expect(edit.canSave(among: wifi.summary.value?.networks ?? []))

        let (question, outcome) = await home.perform(edit.change)
        #expect(question?.text == FunctionCatalog.function(named: "wifi.set_network")?.question)
        #expect(question?.warning == ChangeCoordinator.thisIPhoneWarning, "the demo's iPhone is on the home Wi-Fi")
        #expect(question?.confirm == "Save")
        #expect(question?.details.contains(.secret("Password")) == true)
        #expect(outcome.result != nil)
        #expect(home.waits.states.first == .reconnecting, "it waited for the router, as this iPhone lost its Wi-Fi")
        #expect(wifi.homeNetworks.allSatisfy { $0.ssid == "Mueller" && $0.password == "Gartenhaus-17" })
        #expect(edit.isApplied(in: wifi.summary.value?.networks ?? []))
        #expect(wifi.guestNetworks.allSatisfy { $0.ssid == "Müller Gäste" }, "the guest network has its own")
    }

    // MARK: - Guest Wi-Fi

    @Test("The guest Wi-Fi: off asks first; on for a day doesn't")
    func guestOnAndOff() async throws {
        let home = try await ChangeTests.Household()
        let wifi = home.router.wifi
        #expect(wifi.isGuestOn == true)

        let (offQuestion, off) = await home.perform(GuestSwitch.change(false))
        #expect(offQuestion?.text == FunctionCatalog.function(named: "wifi.set_guest_enabled")?.question)
        #expect(offQuestion?.warning == nil, "the demo's iPhone is on the home Wi-Fi")
        #expect(off.result != nil && wifi.isGuestOn == false)

        let (onQuestion, on) = await home.perform(GuestSwitch.change(true, hours: 24))
        #expect(onQuestion == nil)
        #expect(on.result != nil && wifi.isGuestOn == true)
        #expect(wifi.guestTimer.value.map(Words.guestTimer(seconds:)) == "After 1 day")
    }

    @Test("When the guest Wi-Fi turns off by itself, in words: the time left on its timer")
    func guestTimerWords() {
        #expect(Words.guestTimer(seconds: 0) == "Stays on")
        #expect(Words.guestTimer(seconds: 30) == "After 1 minute")
        #expect(Words.guestTimer(seconds: 2400) == "After 40 minutes")
        #expect(Words.guestTimer(seconds: 3540) == "After 59 minutes")
        #expect(Words.guestTimer(seconds: 3595) == "After 1 hour")
        #expect(Words.guestTimer(seconds: 12_000) == "After 3 hours", "3 hours and 20 minutes")
        #expect(Words.guestTimer(seconds: 86_399) == "After 1 day")
        #expect(Words.guestTimer(seconds: 172_800) == "After 2 days")
        #expect(Words.guestTimer(seconds: 129_600) == "After 36 hours")
    }

    // MARK: - Wi-Fi schedule

    @Test("The Wi-Fi schedule: set, which turns it on, then off, on again, and deleted")
    func schedule() async throws {
        let afternoon = DeviceChangeTests.wednesdayAfternoon
        let home = try await ChangeTests.Household(now: afternoon)
        let wifi = home.router.wifi
        #expect(wifi.schedule.value == .some(nil), "the demo has none")

        let set = WiFiScheduleEditor.change(WeekGrid(.everyNight), isOn: false, now: afternoon)
        #expect(set.cutsOff == .wifiSchedule(offNow: false))
        let (question, outcome) = await home.perform(set)
        #expect(question?.text == FunctionCatalog.function(named: "scheduler.set_wifi_schedule")?.question)
        #expect(question?.warning == ChangeCoordinator.thisIPhoneWarning)
        #expect(question?.confirm == "Turn on")
        #expect(outcome.result != nil)
        #expect(home.waits.states.isEmpty, "Wi-Fi stays on until 21:00: no lost connection to wait for")
        let schedule = try #require(wifi.schedule.value ?? nil)
        #expect(schedule.isEnabled && WeekGrid(periods: schedule.periods) == WeekGrid(.everyNight))
        #expect(!wifi.offBySchedule(now: afternoon).off)
        #expect(WiFiScheduleEditor.change(WeekGrid(.schoolNights), isOn: true).confirm == "Save")

        let (offQuestion, off) = await home.perform(WiFiScheduleToggle.change(false, schedule: schedule))
        #expect(offQuestion == nil && off.result != nil)
        #expect((wifi.schedule.value ?? nil)?.isEnabled == false)

        let on = WiFiScheduleToggle.change(true, schedule: schedule, now: afternoon)
        #expect(on.cutsOff == .wifiSchedule(offNow: false))
        let (onQuestion, onOutcome) = await home.perform(on)
        #expect(onQuestion?.confirm == "Turn on" && onOutcome.result != nil)
        #expect((wifi.schedule.value ?? nil)?.isEnabled == true)

        let (deleteQuestion, deleted) = await home.perform(DeleteWiFiScheduleButton.change)
        #expect(deleteQuestion?.confirm == "Delete" && deleteQuestion?.warning == nil)
        #expect(deleted.result != nil)
        #expect(wifi.schedule.value == .some(nil))
    }

    @Test("A Wi-Fi schedule turned on while it has Wi-Fi off: the connection goes at once")
    func scheduleOffNow() async throws {
        let night = Self.wednesdayNight
        let home = try await ChangeTests.Household(now: night)
        let set = WiFiScheduleEditor.change(WeekGrid(.everyNight), isOn: false, now: night)
        #expect(set.cutsOff == .wifiSchedule(offNow: true))
        let (question, outcome) = await home.perform(set)
        #expect(question?.warning == ChangeCoordinator.thisIPhoneWarning)
        #expect(outcome.result != nil)
        #expect(home.waits.states.first == .reconnecting)
        #expect(home.router.wifi.offBySchedule(now: night).off)
    }

    @Test("The Wi-Fi schedule's editor and its week grid say Wi-Fi off and on")
    func scheduleWords() {
        #expect(ScheduleEditor.summary(of: WeekGrid(), kind: .wifi) == "Wi-Fi always on")
        #expect(ScheduleEditor.summary(of: WeekGrid(), kind: .internet) == "Nothing blocked")
        let grid = WeekGrid(.everyNight)
        #expect(WeekGridView.state(of: 22, on: .monday, in: grid, kind: .wifi) == "Wi-Fi off")
        #expect(WeekGridView.state(of: 12, on: .monday, in: grid, kind: .wifi) == "Wi-Fi on")
        #expect(WeekGridView.state(of: 22, on: .monday, in: grid) == "Blocked")
    }
}
