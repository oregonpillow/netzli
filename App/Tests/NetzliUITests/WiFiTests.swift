import XCTest

/// The Wi-Fi tab's controls in demo mode (07 › P3.3, 01 › Wi-Fi): each change goes through the demo's router and is
/// read back. Times aren't checked: the simulator's language decides between 21:00 and 9:00 PM.
final class WiFiTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// *Edit* on the home network: the name's rules, the new password's checklist, the question with the *This
    /// iPhone* warning, then the page that says how devices join again, with *Share new Wi-Fi*.
    @MainActor
    func testEditNetworkAndShareNewWiFi() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "wifi")
        app.launch()
        let edit = app.buttons["editNetwork"]
        app.scroll(to: edit)
        expectEnabled(edit)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Home network"].waitForExistence(timeout: 5))
        let save = app.buttons["Save"]
        XCTAssertFalse(save.isEnabled, "nothing changed yet")

        let name = app.textFields["networkName"]
        name.replaceText(with: "Mueller ")
        expect("The name can't start or end with a space.", in: app)
        XCTAssertFalse(save.isEnabled)
        name.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(app.element("networkProblem").waitForNonExistence(timeout: 5))

        let password = app.textFields["newPassword"]
        password.tap()
        password.typeText("Gartenhaus")
        expect(rule("12 to 63 characters"), value: "Not met")
        expect(rule("An upper-case letter"), value: "Met")
        expect(rule("A digit"), value: "Not met")
        XCTAssertFalse(save.isEnabled, "the password doesn't meet the rules yet")
        password.typeText("-17")
        for text in [
            "12 to 63 characters", "A lower-case letter", "An upper-case letter", "A digit", "A symbol, such as - or !",
            "No accents or emoji",
        ] {
            expect(rule(text), value: "Met")
        }
        screenshot("Edit network", of: app)
        save.tap()

        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Save")
        expectNow("Change the Wi-Fi settings?", in: app)
        expectNow("This iPhone will lose its connection to the router too.", in: app)
        confirm.tap()
        expect("Reconnecting…", in: app)
        XCTAssertTrue(app.element("networkSaved").waitForExistence(timeout: 30))
        expect("Devices must now join “Mueller” with the new password.", in: app)
        expect("This iPhone too: open Settings › Wi-Fi and choose “Mueller”.", in: app)
        screenshot("New Wi-Fi saved", of: app)

        app.buttons["shareNewWiFi"].tap()
        enterPasscodeIfAsked(before: app.navigationBars["Share Wi-Fi"])
        XCTAssertTrue(app.navigationBars["Share Wi-Fi"].waitForExistence(timeout: 10))
        expect("QR code to join Mueller", in: app)
        expect("Gartenhaus-17", in: app)
        app.navigationBars["Share Wi-Fi"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Share Wi-Fi"].waitForNonExistence(timeout: 5))
        app.navigationBars["Home network"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Home network"].waitForNonExistence(timeout: 5))
        expect("Mueller", in: app)
    }

    /// *Edit* on the guest network: a new name and a new password at once, saved without the *This iPhone* warning,
    /// as the demo's iPhone is on the home Wi-Fi.
    @MainActor
    func testEditGuestNetwork() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "wifi")
        app.launch()
        let edit = app.buttons["editGuestNetwork"]
        app.scroll(to: edit)
        expectEnabled(edit)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Guest network"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["hiddenNetwork"].exists, "the guest network can't be hidden")
        let save = app.buttons["Save"]
        XCTAssertFalse(save.isEnabled, "nothing changed yet")

        app.textFields["networkName"].replaceText(with: "Gaeste")
        expectEnabled(save)
        let password = app.textFields["newPassword"]
        password.tap()
        password.typeText("Gartenhaus-17")
        expectEnabled(save)
        screenshot("Edit guest network", of: app)
        save.tap()

        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Save")
        expectNow("Change the guest Wi-Fi settings?", in: app)
        XCTAssertFalse(app.element("thisIPhoneWarning").exists, "the demo's iPhone is on the home Wi-Fi")
        confirm.tap()
        XCTAssertTrue(app.element("networkSaved").waitForExistence(timeout: 30))
        expect("Devices must now join “Gaeste” with the new password.", in: app)
        app.navigationBars["Guest network"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Guest network"].waitForNonExistence(timeout: 5))
        expect("Gaeste", in: app)
    }

    /// The guest Wi-Fi's switch, on Home and on the Wi-Fi tab: off asks first; on asks how long it stays on.
    @MainActor
    func testGuestWiFi() {
        let app = XCUIApplication.netzli("-reset", "-demo")
        app.launch()
        let home = app.switches["guestSwitch"]
        app.scroll(to: home)
        expect(home, value: "1")
        home.flip()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Turn off")
        expectNow("Turn off the guest Wi-Fi?", in: app)
        XCTAssertFalse(app.element("thisIPhoneWarning").exists, "the demo's iPhone is on the home Wi-Fi")
        confirm.tap()
        expect(home, value: "0")

        app.showTab("Wi-Fi")
        let guest = app.switches["guestSwitch"]
        app.scroll(to: guest)
        expect(guest, value: "0")
        guest.flip()
        let day = app.buttons["1 day"]
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        expectNow("How long should the guest Wi-Fi stay on?", in: app)
        screenshot("Guest Wi-Fi on", of: app)
        day.tap()
        XCTAssertFalse(confirm.waitForExistence(timeout: 2), "turning it on doesn't ask")
        expect(guest, value: "1")
        expect("After 1 day", in: app)
    }

    /// The Wi-Fi schedule: set with a preset, which turns it on and asks first, off and on again with its switch, and
    /// deleted.
    @MainActor
    func testWiFiSchedule() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "wifi")
        app.launch()
        let set = app.buttons["setWiFiSchedule"]
        app.scroll(to: set)
        expectEnabled(set)
        set.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 5))
        expect("Wi-Fi always on", in: app)
        XCTAssertFalse(app.buttons["All week"].exists, "Wi-Fi's switch turns it off for good")
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        app.buttons["Every night"].tap()
        expect("Wi-Fi off every night", in: app)
        screenshot("Wi-Fi schedule", of: app)
        app.buttons["Save"].tap()

        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Turn on")
        expectNow("This iPhone will lose its connection to the router too.", in: app)
        confirm.tap()
        // At night, Wi-Fi goes off at once, and the app waits for the router.
        XCTAssertTrue(app.navigationBars["Schedule"].waitForNonExistence(timeout: 30))
        let schedule = app.switches["wifiSchedule"]
        app.scroll(to: schedule)
        expect(schedule, value: "1", timeout: 30)
        let times = app.buttons["wifiScheduleTimes"]
        XCTAssertTrue(times.label.contains("Every night"), times.label)

        schedule.flip()
        XCTAssertFalse(confirm.waitForExistence(timeout: 2), "turning it off doesn't ask")
        expect(schedule, value: "0")
        times.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 5))
        expect("The Wi-Fi schedule is off now. Saving turns it on.", in: app)
        XCTAssertTrue(app.buttons["Save"].isEnabled, "saving turns it on")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForNonExistence(timeout: 5))

        schedule.flip()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Turn on")
        confirm.tap()
        expect(schedule, value: "1", timeout: 30)

        let delete = app.buttons["deleteWiFiSchedule"]
        app.scroll(to: delete)
        expectEnabled(delete)
        delete.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Delete")
        expectNow("Delete the Wi-Fi schedule?", in: app)
        confirm.tap()
        XCTAssertTrue(app.buttons["setWiFiSchedule"].waitForExistence(timeout: 10))
        XCTAssertFalse(schedule.exists)
    }

    /// (A) A band off and on again on its radio's screen (owner): off asks first, without the *This iPhone* warning
    /// for 2.4 GHz, as the demo's iPhone is on 5 GHz, and the band then shows as off on the Wi-Fi tab; on doesn't ask.
    /// 5 GHz off warns, and is cancelled.
    @MainActor
    func testBandSwitch() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced", "-tab", "wifi")
        app.launch()
        let radio = app.buttons["radio-2.4GHz"]
        app.scroll(to: radio)
        radio.tap()
        XCTAssertTrue(app.navigationBars["Wi-Fi 2.4 GHz"].waitForExistence(timeout: 5))
        let band = app.switches["bandSwitch"]
        expectEnabled(band)
        expect(band, value: "1")
        band.flip()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Turn off")
        expectNow("Turn off this Wi-Fi band?", in: app)
        XCTAssertFalse(app.element("thisIPhoneWarning").exists, "the demo's iPhone is on 5 GHz")
        screenshot("Turn off a band", of: app)
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        expectEnabled(band)
        expect(band, value: "0")

        app.goBack()
        XCTAssertTrue(radio.waitForExistence(timeout: 5))
        XCTAssertTrue(radio.label.contains("Off"), radio.label)
        app.scrollUp(to: app.buttons["editNetwork"])
        expect("2.4 GHz, off", in: app)
        app.scroll(to: radio)
        radio.tap()
        expectEnabled(band)
        band.flip()
        expectEnabled(band)
        XCTAssertFalse(confirm.exists, "on doesn't ask")
        expect(band, value: "1")
        app.goBack()
        XCTAssertTrue(app.element(containing: "2.4 GHz, off").waitForNonExistence(timeout: 5))

        let fiveGHz = app.buttons["radio-5GHz"]
        app.scroll(to: fiveGHz)
        fiveGHz.tap()
        expectEnabled(band)
        band.flip()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.element("thisIPhoneWarning").exists, "the demo's iPhone is on 5 GHz")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        expect(band, value: "1")
    }

    /// (A) The radios (07 › P4.1): hidden while Advanced mode is off. With it on: the 5 GHz radio's screen, a new
    /// channel and width, asked first with the *This iPhone* warning, as the demo's iPhone is on 5 GHz; the nearby
    /// networks on each band; and band steering, which asks first only when it's turned on.
    @MainActor
    func testRadios() {
        let everyday = XCUIApplication.netzli("-reset", "-demo", "-tab", "wifi")
        everyday.launch()
        XCTAssertTrue(everyday.switches["wifiSwitch"].waitForExistence(timeout: 10))
        everyday.scrollToEnd()
        for identifier in ["radio-5GHz", "neighbours", "steeringSwitch"] {
            XCTAssertFalse(everyday.element(identifier).exists, "\(identifier) shows without Advanced mode")
        }

        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced", "-tab", "wifi")
        app.launch()
        let radio = app.buttons["radio-5GHz"]
        app.scroll(to: radio)
        expect("Channel 52, automatic · 160 MHz", in: app)
        radio.tap()
        XCTAssertTrue(app.navigationBars["Wi-Fi 5 GHz"].waitForExistence(timeout: 5))
        expect("52, automatic", in: app)
        expect("160 MHz, automatic", in: app)
        expect("Busy", in: app)
        XCTAssertTrue(app.buttons["searchChannel"].exists, "the router chooses the channel")
        screenshot("5 GHz radio", of: app)

        let change = app.buttons["changeChannel"]
        expectEnabled(change)
        change.tap()
        let save = app.buttons["saveChannel"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled, "nothing changed yet")
        app.buttons["channelPicker"].tap()
        app.buttons["36"].tap()
        app.buttons["widthPicker"].tap()
        app.buttons["80 MHz"].tap()
        expect("Devices on 5 GHz lose their connection for a moment when the channel changes.", in: app)
        screenshot("Change channel", of: app)
        expectEnabled(save)
        save.tap()

        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Save")
        expectNow("Change the Wi-Fi channel?", in: app)
        expectNow("This iPhone will lose its connection to the router too.", in: app)
        confirm.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 30))
        expect("36, set by hand", in: app)
        expect("80 MHz", in: app)
        XCTAssertFalse(app.buttons["searchChannel"].exists, "the channel is set by hand now")

        app.open("Nearby networks")
        XCTAssertTrue(app.navigationBars["Nearby networks"].waitForExistence(timeout: 5))
        expect("Steiner", in: app)
        expect("Your Wi-Fi: channel 36, 80 MHz.", in: app, scrolling: true)
        let twoGHz = app.buttons["2.4 GHz"]
        app.scrollUp(to: twoGHz)
        twoGHz.tap()
        expect("WG Sonnenhof", in: app)
        expect("Hidden network", in: app, scrolling: true)
        screenshot("Nearby networks", of: app)
        app.goBack()
        app.goBack()

        let steering = app.switches["steeringSwitch"]
        app.scroll(to: steering)
        expect(steering, value: "1")
        steering.flip()
        XCTAssertFalse(confirm.waitForExistence(timeout: 2), "turning it off doesn't ask")
        expect(steering, value: "0")
        steering.flip()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Turn on")
        expectNow("Turn band steering on?", in: app)
        expectNow("This iPhone will lose its connection to the router too.", in: app)
        confirm.tap()
        expect(steering, value: "1", timeout: 30)
    }

    /// A rule of the new password's checklist: its value is "Met" or "Not met".
    @MainActor
    private func rule(_ label: String) -> XCUIElement {
        XCUIApplication().descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label == %@", "passwordRule", label)).firstMatch
    }
}
