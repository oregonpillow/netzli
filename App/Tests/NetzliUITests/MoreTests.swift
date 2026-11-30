import XCTest

/// More's controls in demo mode (07 › P3.4, 01 › More): each change goes through the demo's router and is read back.
final class MoreTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The speed test: the gauges while it runs, then its result, kept in the list; *Delete all results* asks first.
    /// The demo's test takes 26 s.
    @MainActor
    func testSpeedTest() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "speedTest")
        app.launch()
        expect("It takes about a minute and uses the whole connection", in: app)
        let download = app.element("downloadGauge")
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        XCTAssertEqual(download.value as? String, "None yet")
        let start = app.buttons["startSpeedTest"]
        expectEnabled(start)
        start.tap()

        XCTAssertTrue(app.element("speedTestProgress").waitForExistence(timeout: 10))
        XCTAssertFalse(start.isEnabled, "one test at a time")
        let measuring = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS 'Gbit/s'"), object: download)
        wait(for: [measuring], timeout: 20)
        screenshot("Speed test", of: app)

        XCTAssertTrue(app.element("speedTestProgress").waitForNonExistence(timeout: 45))
        expect("Last test:", in: app)
        XCTAssertTrue((app.element("uploadGauge").value as? String ?? "").contains("Gbit/s"))
        XCTAssertTrue((app.element("pingGauge").value as? String ?? "").contains("ms"))
        expectEnabled(start)
        expect("Kept on this iPhone", in: app, scrolling: true)
        screenshot("Speed test result", of: app)

        let deleteAll = app.buttons["Delete all results"]
        app.scroll(to: deleteAll)
        deleteAll.tap()
        let confirm = app.buttons["Delete all"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(deleteAll.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.element(containing: "Last test:").exists)
    }

    /// *Restart router* asks first, with the *This iPhone* warning. "Restarting…" shows until the demo answers again,
    /// after 30 s; *Hide* shows the app meanwhile, with the banner.
    @MainActor
    func testRestart() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "router")
        app.launch()
        let restart = app.buttons["restart"]
        app.scroll(to: restart)
        expectEnabled(restart)
        restart.tap()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Restart")
        expectNow("Restart the router? Internet and Wi-Fi will be down for a few minutes.", in: app)
        expectNow("This iPhone will lose its connection to the router too.", in: app)
        confirm.tap()

        let restarting = app.element("restarting")
        XCTAssertTrue(restarting.waitForExistence(timeout: 10))
        expect("Internet and Wi-Fi are back in about 3 minutes.", in: app)
        screenshot("Restarting", of: app)
        app.buttons["Hide"].tap()
        XCTAssertTrue(restarting.waitForNonExistence(timeout: 5))
        expect("This takes a few minutes.", in: app)
        XCTAssertTrue(app.element(containing: "This takes a few minutes.").waitForNonExistence(timeout: 60))
        XCTAssertFalse(restarting.exists)
        expectEnabled(restart)
        expect("Running for", in: app)
    }

    /// The lights: a slider each, in steps of 10 %, sent when it's let go. The router has them when Router opens again.
    @MainActor
    func testLights() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "router")
        app.launch()
        let status = app.sliders["StatusLight"]
        app.scroll(to: status)
        expectEnabled(status)
        status.adjust(toNormalizedSliderPosition: 0)
        expect(status, value: "Off")
        expectEnabled(status)
        // Where the middle is depends on the slider's frame: about 50 %.
        status.adjust(toNormalizedSliderPosition: 0.5)
        let dimmed = NSPredicate(format: "value != %@ AND value != %@", "Off", 1.0.formatted(.percent))
        wait(for: [XCTNSPredicateExpectation(predicate: dimmed, object: status)], timeout: 10)
        expectEnabled(status)
        let brightness = status.value as? String ?? ""
        screenshot("Lights", of: app)

        app.goBack()
        app.open("Router")
        let again = app.sliders["StatusLight"]
        app.scroll(to: again)
        expect(again, value: brightness)
        expect(app.sliders["WirelessLight"], value: 1.0.formatted(.percent))
    }

    /// Home's quick actions: *Speed test* opens its screen, *Share Wi-Fi* and *Restart router* are there.
    @MainActor
    func testQuickActions() {
        let app = XCUIApplication.netzli("-reset", "-demo")
        app.launch()
        let share = app.buttons["Share Wi-Fi"]
        app.scroll(to: share)
        expectEnabled(share)
        XCTAssertTrue(app.buttons["restart"].exists)
        screenshot("Quick actions", of: app)
        app.open("Speed test")
        XCTAssertTrue(app.buttons["startSpeedTest"].waitForExistence(timeout: 5))
    }
}
