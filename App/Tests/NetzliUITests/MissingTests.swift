import XCTest

/// 01 › *When something's missing*, in the demo with failing, missing or empty calls (`LaunchOptions`).
final class MissingTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// A read that fails with nothing to show: only "Couldn't load this.", with *Try again*. The rest carries on.
    @MainActor
    func testFailedRead() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-demoFail", "NMC:getWANStatus")
        app.launch()
        expect("Can't tell whether the internet works", in: app)
        expect("Couldn't load this.", in: app)
        XCTAssertTrue(app.buttons["Try again"].exists)
        expect("15 connected", in: app)
        XCTAssertFalse(app.element(containing: "Can't reach your router").exists, "the connection is fine")
    }

    @MainActor
    func testFailedDeviceList() {
        let app = XCUIApplication.netzli(
            "-reset", "-demo", "-tab", "devices", "-open", "device:02:00:00:00:00:06", "-demoFail", "Devices:get")
        app.launch()
        expect("Couldn't load this.", in: app)
        XCTAssertTrue(app.buttons["Try again"].exists)
        app.goBack()
        expect("Couldn't load this.", in: app)
        XCTAssertFalse(app.element(containing: "Anna's iPhone").exists, "the list's first device shows")
    }

    /// Not available: the section hides, without a word about it.
    @MainActor
    func testMissingFunction() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "router", "-demoMissing", "LED")
        app.launch()
        expect("15.21.36", in: app)
        expect("Memory used", in: app, scrolling: true)
        app.scrollToEnd()
        XCTAssertFalse(app.element(containing: "Status light").exists)
        XCTAssertFalse(app.element(containing: "Couldn't").exists)
    }

    /// Empty lists say what's normal, and offer the next step; without a DynDNS host name, *Add a VPN device* warns.
    @MainActor
    func testEmptyLists() {
        let blocking = XCUIApplication.netzli(
            "-reset", "-demo", "-open", "blocking", "-demoEmpty", "Scheduler:getCompleteSchedules", "-demoEmpty",
            "ToD:listMST")
        blocking.launch()
        expect("No device is blocked", in: blocking)
        XCTAssertEqual(
            blocking.buttons.matching(NSPredicate(format: "label == %@", "Add a device")).count, 2,
            "in the toolbar, and under the text")

        let remoteAccess = XCUIApplication.netzli(
            "-reset", "-demo", "-open", "remoteAccess", "-demoEmpty", "Client:_get", "-demoEmpty", "DynDNS:getHosts")
        remoteAccess.launch()
        expect("No VPN devices yet.", in: remoteAccess)
        let add = remoteAccess.buttons["addVPNDevice"]
        XCTAssertTrue(add.exists)
        XCTAssertFalse(remoteAccess.element(containing: "Host names").exists)
        // Without a DynDNS host name, adding a VPN device says to set one up first.
        add.tap()
        expect("Set up DynDNS first, unless you have a fixed IP address.", in: remoteAccess)
        XCTAssertTrue(remoteAccess.element("setUpDynDNS").exists)

        let devices = XCUIApplication.netzli("-reset", "-demo", "-tab", "devices", "-demoEmpty", "Devices:get")
        devices.launch()
        expect("Devices show up here once they connect to your router.", in: devices)
    }
}
