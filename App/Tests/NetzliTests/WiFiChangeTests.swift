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

    @Test("A card's bands: each with its channel, or off while its network is down")
    func bandsOnACard() {
        var home5 = Self.home5
        var home24 = Self.home24
        home5.channel = 36
        home24.channel = 0
        #expect(Words.bands([home5, home24]) == "5 GHz, channel 36\n2.4 GHz")
        home24.isUp = false
        #expect(Words.bands([home5, home24]) == "5 GHz, channel 36\n2.4 GHz, off")
    }

    @Test("Share Wi-Fi: bands whose QR codes are the same are one network; names that repeat say their bands")
    func sharedNetworks() throws {
        // An Internet Box 5 Pro: 6 GHz is WPA3 only, so each band has a card, all with the same name and password.
        let two = Self.network(
            "vap2g0priv", band: .twoPointFourGHz, ssid: "Home", password: "Sunflower-42",
            encryption: "WPA2-WPA3-Personal")
        let five = Self.network(
            "vap5g0priv", band: .fiveGHz, ssid: "Home", password: "Sunflower-42", encryption: "WPA2-WPA3-Personal")
        let six = Self.network(
            "vap6g0priv", band: .sixGHz, ssid: "Home", password: "Sunflower-42", encryption: "WPA3-Personal")
        #expect(WiFiStore.cards([two, five, six]).count == 3)
        let merged = SharedNetwork.merged(WiFiStore.cards([two, five, six]) + WiFiStore.cards([Self.guest]))
        #expect(merged.map(\.ssid) == ["Home", "Visitors"])
        #expect(merged.first?.bands == [.twoPointFourGHz, .fiveGHz, .sixGHz])
        #expect(merged.map { ShareWiFiView.label(of: $0, among: merged) } == ["Home", "Visitors"])
        // *Share* on the 6 GHz card opens the network it's merged into.
        let card = try #require(SharedNetwork(card: [six]))
        #expect(merged.first { $0.includes(card) }?.id == merged.first?.id)
        #expect(merged.last?.includes(card) == false)

        // Another password on 6 GHz: two networks with the same name, each with an ID of its own for the picker.
        let otherSix = Self.network(
            "vap6g0priv", band: .sixGHz, ssid: "Home", password: "Moonflower-7", encryption: "WPA3-Personal")
        let apart = SharedNetwork.merged(WiFiStore.cards([two, five, otherSix]))
        #expect(apart.count == 2 && Set(apart.map(\.id)).count == 2)
        #expect(
            apart.map { ShareWiFiView.label(of: $0, among: apart) } == ["Home · 2.4 GHz and 5 GHz", "Home · 6 GHz"])
    }

    @Test("Edit changes the whole home network, one band with settings of its own, 6 GHz too, or the guest network")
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
        // An Internet Box 5 Pro has 6 GHz Wi-Fi of its own: 5 GHz settings don't go to 6 GHz there.
        let six = Self.network("vap6g0priv", band: .sixGHz, ssid: "Home 6", password: "Sunflower-42")
        let ownSix = Self.summary([Self.home5, own24, six], bandsShareSettings: false)
        #expect(NetworkTarget(card: [six], in: ownSix)?.band == .sixGHz)
        #expect(NetworkTarget(card: [six], in: ownSix)?.cutOff == .homeWiFi(bands: [.sixGHz]))
        #expect(NetworkTarget(card: [Self.home5], in: ownSix)?.cutOff == .homeWiFi(bands: [.fiveGHz]))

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

    // MARK: - Radios (A)

    @Test("The radios: each band's channel and width, in words")
    func radios() async throws {
        let home = try await ChangeTests.Household()
        let wifi = home.router.wifi
        await wifi.loadAdvanced()
        #expect(wifi.radioBands == [.twoPointFourGHz, .fiveGHz])
        let fiveGHz = try #require(wifi.radio(for: .fiveGHz))
        #expect(Words.radio(fiveGHz) == "Channel 52, automatic · 160 MHz")
        #expect(Words.radioWidth(fiveGHz) == "160 MHz, automatic")
        let twoGHz = try #require(wifi.radio(for: .twoPointFourGHz))
        #expect(Words.radio(twoGHz) == "Channel 13, set by hand · 20 MHz")
        #expect(Words.radioWidth(twoGHz) == "20 MHz")
        #expect(RadioView.footer(band: .fiveGHz, radio: fiveGHz)?.contains("radar") == true, "52 is a DFS channel")
        #expect(RadioView.footer(band: .twoPointFourGHz, radio: twoGHz) == nil)

        let editor = ChannelEditor(band: .twoPointFourGHz, radio: twoGHz)
        #expect(ChannelEditor.channel(of: twoGHz) == .number(13))
        #expect(editor.channels == Array(1...13))
        #expect(editor.widths == ["20MHz", "40MHz"])
        let fiveGHzEditor = ChannelEditor(band: .fiveGHz, radio: fiveGHz)
        #expect(ChannelEditor.channel(of: fiveGHz) == .automatic)
        #expect(fiveGHzEditor.channels == InternetBox.WiFi.fiveGHzChannels, "not 116 to 140, as in the web UI")
        #expect(fiveGHzEditor.widths.map(Words.channelWidth) == ["80 MHz", "Automatic"])
        #expect(fiveGHzEditor.widthFooter.hasSuffix("Automatic: 80 or 160 MHz, as the router chooses."))
    }

    @Test("An Internet Box 5 Pro's 6 GHz radio: the radio's channels, and widths up to 320 MHz, in words")
    func sixGHzRadio() {
        let radio = RadioStatus(json: [
            "OperatingFrequencyBand": "6GHz", "Channel": 53, "AutoChannelEnable": true,
            "PossibleChannels": "1,5,9,13,17,21,25,29,33,37,41,45,49,53,57,61,65,69,73,77,81,85,89,93",
            "CurrentOperatingChannelBandwidth": "320MHz-1", "OperatingChannelBandwidth": "Auto", "RadioStatus": "Up",
        ])
        #expect(Words.radio(radio) == "Channel 53, automatic · 320 MHz")
        #expect(Words.radioWidth(radio) == "320 MHz, automatic")
        #expect(RadioView.footer(band: .sixGHz, radio: radio)?.hasPrefix("Find a better channel now") == true)
        let editor = ChannelEditor(band: .sixGHz, radio: radio)
        #expect(ChannelEditor.channel(of: radio) == .automatic)
        #expect(editor.channels == Array(stride(from: 1, through: 93, by: 4)))
        #expect(editor.widths.map(Words.channelWidth) == ["80 MHz", "160 MHz", "Automatic"])
        #expect(editor.widthFooter.hasSuffix("Automatic: 160 or 320 MHz, as the router chooses."))
        #expect(Words.channelWidth("320MHz-2") == "320 MHz")
        #expect(Words.channelWidth("320MHz-x") == "320MHz-x")
    }

    @Test("A new channel: asked first, with the warning on this iPhone's band; read back into the radio and the cards")
    func newChannel() async throws {
        let home = try await ChangeTests.Household()
        let wifi = home.router.wifi
        await wifi.loadAdvanced()
        let change = ChannelEditor.change(band: .fiveGHz, channel: .number(36), width: "80MHz")
        #expect(change.cutsOff == .radio(.fiveGHz))
        #expect(change.arguments == ["band": "5GHz", "channel": 36, "bandwidth": "80MHz"])

        let (question, outcome) = await home.perform(change)
        #expect(question?.text == FunctionCatalog.function(named: "wifi.set_channel")?.question)
        #expect(question?.warning == ChangeCoordinator.thisIPhoneWarning, "the demo's iPhone is on 5 GHz")
        #expect(question?.confirm == "Save")
        #expect(question?.details.map(\.value) == ["36", "80 MHz"])
        #expect(outcome.result != nil)
        #expect(home.waits.states.first == .reconnecting)
        let radio = try #require(wifi.radio(for: .fiveGHz))
        #expect(radio.channel == 36 && radio.isAutoChannel == false && radio.channelWidth == "80MHz")
        #expect(wifi.homeNetworks.first { $0.band == .fiveGHz }?.channel == 36, "the card shows it too")

        let automatic = ChannelEditor.change(band: .twoPointFourGHz, channel: .automatic, width: nil)
        #expect(automatic.arguments == ["band": "2.4GHz", "channel": "auto"])
        let (autoQuestion, auto) = await home.perform(automatic)
        #expect(autoQuestion?.warning == nil, "the demo's iPhone isn't on 2.4 GHz")
        #expect(autoQuestion?.details.map(\.value) == ["Automatic"])
        #expect(auto.result != nil && wifi.radio(for: .twoPointFourGHz)?.isAutoChannel == true)
    }

    @Test("A band off: asked first, with the warning on this iPhone's band; read back into the radio and the cards")
    func bandOffAndOn() async throws {
        let home = try await ChangeTests.Household()
        let wifi = home.router.wifi
        await wifi.loadAdvanced()
        let off = RadioView.turn(.twoPointFourGHz, on: false)
        #expect(off.cutsOff == .radio(.twoPointFourGHz))
        #expect(off.arguments == ["band": "2.4GHz", "enable": false])

        let (question, outcome) = await home.perform(off)
        #expect(question?.text == FunctionCatalog.function(named: "wifi.set_band_enabled")?.question)
        #expect(question?.warning == nil, "the demo's iPhone is on 5 GHz")
        #expect(question?.confirm == "Turn off")
        #expect(question?.details.map(\.value) == ["2.4 GHz"])
        #expect(outcome.result != nil)
        let radio = try #require(wifi.radio(for: .twoPointFourGHz))
        #expect(radio.isEnabled == false && radio.status == "Down")
        #expect(wifi.homeNetworks.first { $0.band == .twoPointFourGHz }?.isUp == false, "the card shows it too")
        #expect(wifi.homeNetworks.first { $0.band == .fiveGHz }?.isUp == true)

        let (onQuestion, on) = await home.perform(RadioView.turn(.twoPointFourGHz, on: true))
        #expect(onQuestion == nil, "on doesn't ask")
        #expect(on.result != nil && wifi.radio(for: .twoPointFourGHz)?.isEnabled == true)
        #expect(wifi.homeNetworks.allSatisfy { $0.isUp })

        let (fiveQuestion, cancelled) = await home.perform(RadioView.turn(.fiveGHz, on: false), confirm: false)
        #expect(fiveQuestion?.warning == ChangeCoordinator.thisIPhoneWarning, "the demo's iPhone is on 5 GHz")
        #expect(cancelled.result == nil && wifi.radio(for: .fiveGHz)?.isEnabled == true)
    }

    @Test("Find a better channel now: asked first; refused while the channel is set by hand")
    func searchChannel() async throws {
        let home = try await ChangeTests.Household()
        let (question, outcome) = await home.perform(RadioView.search(.fiveGHz))
        #expect(question?.text == FunctionCatalog.function(named: "wifi.search_channel")?.question)
        #expect(question?.warning == ChangeCoordinator.thisIPhoneWarning)
        #expect(question?.confirm == "Continue")
        #expect(outcome.result != nil)

        let (_, refused) = await home.perform(RadioView.search(.twoPointFourGHz))
        guard case .failed(let failure) = refused else {
            Issue.record("Expected a failure, got \(refused)")
            return
        }
        #expect(failure.message == "The 2.4 GHz channel is set by hand (channel 13). Let the router choose it first.")
        home.changes.failure = nil
    }

    @Test("Band steering: on asks first, with the warning, and needs the same name and password; off doesn't ask")
    func steering() async throws {
        let home = try await ChangeTests.Household()
        let wifi = home.router.wifi
        await wifi.loadSteering()
        #expect(wifi.steering.value?.isEnabled == true)
        #expect(wifi.bandsSuitSteering)

        let (offQuestion, off) = await home.perform(SteeringSwitch.change(false))
        #expect(offQuestion == nil)
        #expect(off.result != nil && wifi.steering.value?.isEnabled == false)
        let (onQuestion, on) = await home.perform(SteeringSwitch.change(true))
        #expect(onQuestion?.text == FunctionCatalog.function(named: "wifi.set_steering_enabled")?.question)
        #expect(onQuestion?.warning == ChangeCoordinator.thisIPhoneWarning)
        #expect(onQuestion?.confirm == "Turn on")
        #expect(on.result != nil && wifi.steering.value?.isEnabled == true)

        let other = WiFiStore(snapshot: nil)
        other.summary.value = Self.summary([Self.home5, Self.home24, Self.guest])
        #expect(other.bandsSuitSteering, "the guest Wi-Fi's name doesn't count")
        other.summary.value = Self.summary(
            [Self.home5, Self.network("wl1", band: .twoPointFourGHz, ssid: "Home", password: "Other-Password-7")],
            bandsShareSettings: false)
        #expect(!other.bandsSuitSteering)
    }

    @Test("Nearby networks: a scan of each band, the strongest first, with the neighbours' names")
    func scan() async throws {
        let home = try await ChangeTests.Household()
        let wifi = home.router.wifi
        let before = await home.demo.requests.count
        await wifi.scan(.twoPointFourGHz)
        let networks = try #require(wifi.neighbours[.twoPointFourGHz]?.value)
        #expect(networks.count == 18)
        #expect(networks.first?.ssid == DemoHousehold.neighbours[2], "Network 3 is the strongest")
        #expect(networks.filter(\.isHidden).count == 4)
        #expect(wifi.neighbours[.fiveGHz] == nil, "only the band asked for")
        #expect(await home.calls(since: before) == ["NeMo/Intf/wifi1_bcm:scan"])
        #expect(NeighboursView.yours(channel: 13, width: "20MHz") == "Your Wi-Fi: channel 13, 20 MHz.")
    }
}
