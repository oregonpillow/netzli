import XCTest

/// A device's controls in demo mode (07 › P3.2, 01 › Devices): each change goes through the demo's router and is read
/// back. Times aren't checked: the simulator's language decides between 21:00 and 9:00 PM.
final class DeviceTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// *Block internet* doesn't ask, and gives the device a time limit without a limit, which shows as none; the daily
    /// time limit's editor sets one.
    @MainActor
    func testBlockInternetAndTimeLimit() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "device:02:00:00:00:00:0E")
        app.launch()
        expect("Raspberry Pi", in: app)
        let block = app.switches["blockInternet"]
        app.scroll(to: block)
        expect(block, value: "0")
        block.flip()
        XCTAssertFalse(app.buttons["confirmChange"].waitForExistence(timeout: 2), "blocking doesn't ask")
        expect(block, value: "1")
        expect("Blocks this device's internet until you turn this off.", in: app)
        expect("No time limit", in: app)
        screenshot("Block internet", of: app)
        block.flip()
        expect(block, value: "0")

        let limit = app.buttons["timeLimit"]
        app.scroll(to: limit)
        limit.tap()
        XCTAssertTrue(app.navigationBars["Daily time limit"].waitForExistence(timeout: 5))
        app.buttons["Every day"].tap()
        screenshot("Daily time limit", of: app)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Daily time limit"].waitForNonExistence(timeout: 10))
        // "2 hrs every day": the hours' words depend on the simulator's language.
        XCTAssertTrue(app.element(containing: " every day").waitForExistence(timeout: 10), "the new limit isn't shown")
    }

    /// *Schedule* from "Always", with a preset and a drag over the grid, *Right now*, and *Delete schedule*, which asks
    /// first.
    @MainActor
    func testSchedule() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "device:02:00:00:00:00:0E")
        app.launch()
        let schedule = app.buttons["schedule"]
        app.scroll(to: schedule)
        XCTAssertTrue(schedule.label.contains("Always"), schedule.label)
        let block = app.switches["blockInternet"]
        expect(block, value: "0")
        schedule.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 5))
        expect("Blocked all week", in: app)
        expect("Block internet is off now. Saving turns it on.", in: app)
        XCTAssertFalse(app.buttons["Save"].isEnabled, "Block internet does that")
        app.buttons["Clear"].tap()
        expect("Nothing blocked", in: app)
        XCTAssertFalse(app.buttons["Save"].isEnabled, "nothing to save")

        let grid = app.element("weekGrid")
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        // From Monday at about 01:00 to Tuesday at about 07:00.
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.19, dy: 0.05))
            .press(forDuration: 0.1, thenDragTo: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.31, dy: 0.3)))
        expect("Blocked Mon–Tue", in: app)

        app.buttons["School nights"].tap()
        expect("Blocked Sun–Thu", in: app)
        screenshot("Schedule editor", of: app)
        app.buttons["Save"].tap()

        XCTAssertTrue(app.navigationBars["Schedule"].waitForNonExistence(timeout: 10))
        expect(block, value: "1")
        XCTAssertTrue(app.buttons["schedule"].label.contains("Sun–Thu"), app.buttons["schedule"].label)

        // The button does the opposite of what the schedule does now, which depends on the time.
        let rightNow = app.buttons["rightNow"]
        app.scroll(to: rightNow)
        let blocksNow = rightNow.label.hasPrefix("Allow")
        rightNow.tap()
        let state = blocksNow ? "Allowed until the schedule next blocks" : "Blocked until the schedule next allows"
        expect(state, in: app)
        expect(rightNow, label: "Follow the schedule")
        screenshot("Right now", of: app)
        rightNow.tap()
        XCTAssertTrue(app.element(containing: state).waitForNonExistence(timeout: 10))
        expect(
            rightNow, label: blocksNow ? "Allow until the schedule next blocks" : "Block until the schedule next allows"
        )

        let delete = app.buttons["deleteSchedule"]
        app.scroll(to: delete)
        delete.tap()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Delete")
        confirm.tap()
        XCTAssertTrue(delete.waitForNonExistence(timeout: 10))
        expect(block, value: "0")
        XCTAssertTrue(app.buttons["schedule"].label.contains("Always"), app.buttons["schedule"].label)
    }

    /// The address is checked before it's sent: in the home network, and not another device's. Tapping it changes it.
    @MainActor
    func testFixedIPAddress() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "device:02:00:00:00:00:0D")
        app.launch()
        let fixed = app.switches["fixedIP"]
        app.scroll(to: fixed)
        expect(fixed, value: "0")
        fixed.flip()
        XCTAssertTrue(app.navigationBars["Fixed IP address"].waitForExistence(timeout: 5))
        let field = app.textFields["fixedAddress"]
        expect("On the home network, 192.168.0.0/24.", in: app)

        field.replaceText(with: "192.168.1.60")
        expect("That address isn't on the home network, 192.168.0.0/24.", in: app)
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        field.replaceText(with: "192.168.0.53")
        expect("That's already the fixed IP address of Raspberry Pi.", in: app)
        field.replaceText(with: "192.168.0.60")
        expect("On the home network, 192.168.0.0/24.", in: app)
        screenshot("Fixed IP address", of: app)
        app.buttons["Save"].tap()

        XCTAssertTrue(app.navigationBars["Fixed IP address"].waitForNonExistence(timeout: 10))
        expect(fixed, value: "1")
        let address = app.buttons["fixedAddressRow"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        XCTAssertTrue(address.label.contains("192.168.0.60"), address.label)
        app.collectionViews.firstMatch.swipeUp()
        screenshot("Fixed IP address on the device", of: app)

        address.press(forDuration: 1)
        let copy = app.buttons["Copy IP address"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "its menu copies it")
        copy.tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 5))

        address.tap()
        XCTAssertTrue(app.navigationBars["Fixed IP address"].waitForExistence(timeout: 5))
        expect("On the home network, 192.168.0.0/24.", in: app)
        XCTAssertEqual(field.value as? String, "192.168.0.60")
        XCTAssertFalse(app.buttons["Save"].isEnabled, "the address it has")
        field.replaceText(with: "192.168.0.61")
        expect("On the home network, 192.168.0.0/24.", in: app)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Fixed IP address"].waitForNonExistence(timeout: 10))
        expect(fixed, value: "1")
        XCTAssertTrue(app.element(containing: "192.168.0.61").waitForExistence(timeout: 10))

        fixed.flip()
        expect(fixed, value: "0")
        XCTAssertTrue(app.element(containing: "192.168.0.61").waitForNonExistence(timeout: 10))
    }

    @MainActor
    func testRenameAndIcon() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "device:02:00:00:00:00:0E")
        app.launch()
        let name = app.buttons["deviceName"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        let alert = app.alerts["Rename device"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.textFields.firstMatch.replaceText(with: "Pi-hole")
        alert.tapButton("Rename")
        XCTAssertTrue(app.navigationBars["Pi-hole"].waitForExistence(timeout: 10))

        app.buttons["deviceType"].tap()
        XCTAssertTrue(app.navigationBars["Icon"].waitForExistence(timeout: 5))
        screenshot("Icon", of: app)
        app.button(containing: "Network storage").tap()
        XCTAssertTrue(app.navigationBars["Icon"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["deviceType"].label.contains("Network storage"), app.buttons["deviceType"].label)
    }

    /// An offline device: *Wake up*, and *Forget device*, which asks first and goes back to the list.
    @MainActor
    func testWakeAndForget() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "device:02:00:00:00:00:05")
        app.launch()
        let wake = app.buttons["wakeUp"]
        app.scroll(to: wake)
        wake.tap()
        expect("Sent. The device shows as connected once it's awake.", in: app)

        app.buttons["forgetDevice"].tap()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Forget")
        expect("Forget “Lena's laptop”?", in: app)
        screenshot("Forget device", of: app)
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Lena's laptop"].waitForNonExistence(timeout: 10))
        expect("2 offline devices", in: app, scrolling: true)
    }
}
