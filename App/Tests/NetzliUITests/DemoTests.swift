import XCTest

/// The app in demo mode, without a router (02 › Demo, 07 › P1.11).
final class DemoTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testOnboardingToHome() {
        let app = XCUIApplication.netzli("-reset")
        app.launch()
        XCTAssertTrue(app.buttons["Get started"].waitForExistence(timeout: 10))
        expect("Netzli isn't from Swisscom.", in: app)
        screenshot("Welcome", of: app)
        app.buttons["Try the demo"].tap()

        expect("Demo: these aren't real devices.", in: app)
        expect("Internet is working", in: app)
        let internet = app.element("internetNow")
        XCTAssertTrue(internet.waitForExistence(timeout: 10))
        let speed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value BEGINSWITH 'Download'"), object: internet)
        wait(for: [speed], timeout: 10)
        screenshot("Home", of: app)
        expect("15 connected · 6 on Wi-Fi, 9 wired", in: app, scrolling: true)
        expect("2 new since you last looked", in: app)
        expect("Wi-Fi on · Guest on", in: app, scrolling: true)
        expect("Internet-Box 4", in: app, scrolling: true)

        // Without a saved router, leaving the demo goes back to Welcome.
        app.buttons["Leave demo"].tap()
        XCTAssertTrue(app.buttons["Get started"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testEveryTab() {
        let app = XCUIApplication.netzli("-reset", "-demo")
        app.launch()
        expect("Internet is working", in: app)

        app.showTab("Live")
        expect("Live · every 2 s", in: app)

        app.showTab("Devices")
        expect("Lena's iPad", in: app)
        expect("Anna's iPhone", in: app)
        expect("3 offline devices", in: app, scrolling: true)
        screenshot("Devices", of: app)

        app.showTab("Wi-Fi")
        expect("Müller", in: app)
        expect("Müller Gäste", in: app)
        expect("After 3 hours", in: app)
        screenshot("Wi-Fi", of: app)

        app.showTab("More")
        let screens: [(row: String, shows: String)] = [
            ("Internet", "203.0.113.1"), ("Speed test", "Start test"), ("Internet blocking", "Noah's iPad"),
            ("Remote access", "Thomas-Laptop"), ("Network", "192.168.0.254"), ("Router", "15.21.36"),
            ("Settings", "Advanced mode"),
        ]
        for screen in screens {
            app.open(screen.row)
            expect(screen.shows, in: app)
            screenshot(screen.row, of: app)
            app.goBack()
        }
        app.open("Router")
        expect("Status light", in: app, scrolling: true)
    }

    @MainActor
    func testDeviceScreen() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "device:02:00:00:00:00:06")
        app.launch()
        expect("Lena's iPad", in: app)
        let speed = app.element("deviceSpeed")
        XCTAssertTrue(speed.waitForExistence(timeout: 10))
        XCTAssertTrue(speed.label.hasPrefix("Download"), speed.label)
        expect("Excellent", in: app)
        screenshot("Device", of: app)
        expect("Link rate", in: app, scrolling: true)
        expect("Last week", in: app, scrolling: true)
        expect("Block internet", in: app, scrolling: true)
        let schedule = app.buttons["schedule"]
        app.scroll(to: schedule)
        XCTAssertTrue(schedule.label.contains("Every night"), schedule.label)
        expect("Daily time limit", in: app, scrolling: true)
        expect("Used up today", in: app, scrolling: true)
        expect("02:00:00:00:00:06", in: app, scrolling: true)
    }

    /// The router keeps no history for a device on the guest Wi-Fi (08 › H11), nor does the demo, but its access point
    /// lists it (S7): its speed, signal and link rate, as on the main Wi-Fi (04 › Guest Wi-Fi).
    @MainActor
    func testGuestDeviceScreen() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "device:02:00:00:00:00:0F")
        app.launch()
        expect("Visitor's phone", in: app)
        let speed = app.element("deviceSpeed")
        XCTAssertTrue(speed.waitForExistence(timeout: 10))
        // Without a history, the first speed comes from the access point's second read, 2 s later.
        let measured = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH 'Download'"), object: speed)
        wait(for: [measured], timeout: 10)
        expect("Signal", in: app)
        expect("Link rate", in: app, scrolling: true)
        screenshot("Guest device", of: app)
        expect("Live · every 5 s", in: app, scrolling: true)

        // The 2.4 GHz band's screen lists its main Wi-Fi's devices, as its total, not the guest Wi-Fi's.
        let band = XCUIApplication.netzli("-reset", "-demo", "-open", "band:2.4GHz")
        band.launch()
        expect("Lena's iPad", in: band)
        let visitor = band.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Visitor's phone"))
        XCTAssertEqual(visitor.count, 0)
    }

    /// Internet blocking (01): *On* with the *Blocked* badge while a device is blocked now, an override and a used-up
    /// time limit; *Off* with a schedule that's kept.
    @MainActor
    func testInternetBlocking() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "blocking")
        app.launch()
        func row(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        let ipad = row("Lena's iPad")
        XCTAssertTrue(ipad.waitForExistence(timeout: 10))
        XCTAssertTrue(ipad.label.contains("Blocked") && ipad.label.contains("Used up today"), ipad.label)
        let tv = row("Kids' TV")
        XCTAssertTrue(tv.label.contains("Always, Allowed until you choose Follow the schedule"), tv.label)
        XCTAssertFalse(tv.label.contains("Blocked"), tv.label)
        screenshot("Internet blocking", of: app)
        let laptop = row("Lena's laptop")
        app.scroll(to: laptop)
        XCTAssertTrue(laptop.label.contains("Sun–Thu"), laptop.label)
        XCTAssertFalse(laptop.label.contains("Blocked"), laptop.label)
        laptop.tap()
        XCTAssertTrue(app.navigationBars["Lena's laptop"].waitForExistence(timeout: 5))
    }

    /// Live (07 › P2): the internet's speed, the breakdown with its band and port screens, top devices, router health,
    /// and usage.
    @MainActor
    func testLive() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "live")
        app.launch()
        let internet = app.element("internetNow")
        XCTAssertTrue(internet.waitForExistence(timeout: 10))
        let speed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH 'Download'"), object: internet)
        wait(for: [speed], timeout: 10)
        // Side by side at the default text size, whatever the speeds: the row is one line high, not two.
        XCTAssertLessThan(internet.frame.height, 100, "\(internet.frame)")
        screenshot("Live", of: app)

        app.open("Wi-Fi 5 GHz")
        XCTAssertTrue(app.navigationBars["Wi-Fi 5 GHz"].waitForExistence(timeout: 10))
        expect("Anna's iPhone", in: app)
        expect("Noah's iPad", in: app)
        screenshot("Band", of: app)
        app.goBack()

        // "Wired" is a filter too: the row has its speed after a comma.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Wired,'")).firstMatch.tap()
        expect("ETH3", in: app)
        app.open("ETH4")
        expect("Kids' TV", in: app)
        expect("The router measures traffic per port, not per wired device.", in: app, scrolling: true)
        screenshot("Port", of: app)
        app.goBack()
        app.goBack()

        expect("Top devices", in: app, scrolling: true)
        screenshot("Live, breakdown", of: app)
        expect("Sonos Arc", in: app, scrolling: true)
        let health = app.element("routerHealth")
        app.scroll(to: health)
        screenshot("Live, top devices", of: app)
        health.tap()
        XCTAssertTrue(app.navigationBars["Router health"].waitForExistence(timeout: 10))
        expect("Memory", in: app)
        screenshot("Router health", of: app)
        app.goBack()

        let usage = app.buttons["Usage"]
        app.scrollUp(to: usage)
        usage.tap()
        expect("Lena's iPad", in: app)
        expect("The router doesn't count data for wired devices.", in: app, scrolling: true)
        expect("The router updates these totals every 10 minutes.", in: app)
        screenshot("Usage", of: app)
    }

    @MainActor
    func testCopyAddresses() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "internet")
        app.launch()
        app.button(containing: "203.0.113.3").tap()
        expectNow("Copied", in: app)
        app.goBack()
        app.open("Network")
        app.button(containing: "192.168.0.0/24").tap()
        expectNow("Copied", in: app)
    }

    @MainActor
    func testWiFiPasswordAndShareWiFi() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "wifi")
        app.launch()
        expect("Müller", in: app)
        XCTAssertFalse(app.element(containing: "Sonnenblume-42").exists, "the password is hidden")

        tapAndUnlock(app.button(containing: "Show password"), until: app.element(containing: "Sonnenblume-42"))
        expect("Sonnenblume-42", in: app)
        app.button(containing: "Hide password").tap()
        XCTAssertTrue(app.button(containing: "Show password").waitForExistence(timeout: 5))
        XCTAssertFalse(app.element(containing: "Sonnenblume-42").exists)

        tapAndUnlock(app.buttons["Share"].firstMatch, until: app.navigationBars["Share Wi-Fi"])
        XCTAssertTrue(app.navigationBars["Share Wi-Fi"].waitForExistence(timeout: 10))
        expect("QR code to join Müller", in: app)
        expect("Sonnenblume-42", in: app)
        screenshot("Share Wi-Fi", of: app)
        app.buttons["Done"].tap()
        XCTAssertFalse(app.navigationBars["Share Wi-Fi"].waitForExistence(timeout: 2))
    }

    /// The share sheet offers *Save Image* for the QR code, and iOS asks to add it to Photos: only with Info.plist's
    /// `NSPhotoLibraryAddUsageDescription`, without which iOS 27 doesn't offer it.
    @MainActor
    func testSaveQRCodeToPhotos() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "wifi")
        app.launch()
        tapAndUnlock(app.buttons["Share"].firstMatch, until: app.navigationBars["Share Wi-Fi"])
        XCTAssertTrue(app.navigationBars["Share Wi-Fi"].waitForExistence(timeout: 10))
        app.toolbars.buttons["Share"].tap()
        // The share sheet shows a few actions, and the others under View More.
        let more = app.cells.matching(NSPredicate(format: "label == 'View More'")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 20), "no share sheet")
        let save = app.cells.matching(NSPredicate(format: "label == 'Save Image'")).firstMatch
        if !save.exists {
            more.tap()
        }
        XCTAssertTrue(save.waitForExistence(timeout: 10), "the share sheet doesn't offer Save Image")
        save.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Allow'")).firstMatch
        if allow.waitForExistence(timeout: 5) {
            allow.tap()
        }
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground, "Netzli closed")
    }

    /// The first change through `ChangeCoordinator` (07 › P3.1): turning Wi-Fi off asks first, with the warning, as the
    /// demo's iPhone is on Wi-Fi. Cancel changes nothing. After *Turn off*, the app waits for the router as this iPhone
    /// would lose its connection, then reads the setting back. Turning it on doesn't ask.
    @MainActor
    func testWiFiSwitch() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "wifi")
        app.launch()
        let wifi = app.switches["wifiSwitch"]
        XCTAssertTrue(wifi.waitForExistence(timeout: 10))
        expect(wifi, value: "1")

        wifi.flip()
        expect("Every wireless device will lose its connection.", in: app)
        expectNow("This iPhone will lose its connection to the router too.", in: app)
        screenshot("Turn off Wi-Fi", of: app)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["confirmChange"].waitForNonExistence(timeout: 5))
        expect(wifi, value: "1")

        wifi.flip()
        let confirm = app.buttons["confirmChange"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Turn off")
        confirm.tap()
        expect("Reconnecting to", in: app)
        expect(wifi, value: "0", timeout: 20)
        XCTAssertTrue(app.element(containing: "Reconnecting to").waitForNonExistence(timeout: 10))
        let guest = app.switches["guestSwitch"]
        app.scroll(to: guest)
        expect("Turn on Wi-Fi first.", in: app)
        XCTAssertFalse(guest.isEnabled, "the guest Wi-Fi needs Wi-Fi")
        app.scrollUp(to: wifi)

        wifi.flip()
        XCTAssertFalse(app.buttons["confirmChange"].waitForExistence(timeout: 2), "turning it on doesn't ask")
        expect(wifi, value: "1")
    }

    @MainActor
    func testSettings() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "settings")
        app.launch()
        let advanced = app.switches["advancedMode"]
        XCTAssertTrue(advanced.waitForExistence(timeout: 10))
        XCTAssertEqual(advanced.value as? String, "0", "Advanced mode is off at first")
        let pace = app.buttons["livePace"]
        XCTAssertTrue(pace.waitForExistence(timeout: 5))
        XCTAssertTrue(pace.label.contains("Normal"), pace.label)
        pace.tap()
        app.buttons["Fast"].tap()
        XCTAssertTrue(pace.label.contains("Fast"), pace.label)

        app.open("Routers")
        expect("A made-up household", in: app)
        XCTAssertTrue(app.buttons["Add a router"].exists)
        app.goBack()
        app.open("About Netzli")
        expect("Not affiliated with or endorsed by Swisscom.", in: app)
    }

    /// Settings › Alerts (07 › P7.2): every alert is off at first. Turning one on asks iOS for permission the first
    /// time on this simulator; then it's on, and Settings says so.
    @MainActor
    func testAlerts() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "settings")
        app.launch()
        app.open("Alerts")
        XCTAssertTrue(app.navigationBars["Alerts"].waitForExistence(timeout: 10))
        for kind in ["newDevice", "restarted", "ipConflict", "publicAddress"] {
            expect(app.switches["alert-\(kind)"], value: "0")
        }
        expect("The demo sends no alerts", in: app)
        let newDevice = app.switches["alert-newDevice"]
        newDevice.flip()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 5) {
            allow.tap()
        }
        expect(newDevice, value: "1")
        newDevice.flip()
        expect(newDevice, value: "0")
        let restarted = app.switches["alert-restarted"]
        restarted.flip()
        expect(restarted, value: "1")
        app.goBack()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Alerts'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("On"), row.label)
    }
}
