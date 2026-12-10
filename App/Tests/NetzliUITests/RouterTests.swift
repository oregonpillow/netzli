import XCTest

/// Onboarding with a real Internet Box, then every tab (07 › P1, *Done when*). It only reads. Run it with
/// `tools/router-ui-test.sh`, which gives the app the router's password, `IB_PASSWORD`; without it, it's skipped.
///
/// - The password reaches the app through a named pipe whose path is in the environment: Xcode keeps the environment
///   in the test results and the simulator's log, and a typed password could lose a character. The router counts
///   wrong passwords (08 › H2), so the test logs in once, and stops if the router refuses.
/// - The test never sees the password. What it sees, the router's data, stays in the test results, and in the
///   simulator's log, where XCTest's queries leave the labels they saw, and the password field's dots: the script
///   deletes the results, and runs the test in a simulator of its own, which it deletes afterwards.
final class RouterTests: XCTestCase {
    @MainActor
    func testOnboardingAndEveryTab() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let pipe = environment["NETZLI_PASSWORD_PIPE"] else {
            throw XCTSkip("Needs the router's password: run tools/router-ui-test.sh.")
        }
        continueAfterFailure = false
        let app = XCUIApplication.netzli("-reset")
        app.launchEnvironment["NETZLI_TEST_PASSWORD_PIPE"] = pipe
        app.launch()

        // Welcome, then Local Network: the simulator doesn't ask for it.
        XCTAssertTrue(app.buttons["Get started"].waitForExistence(timeout: 10))
        app.buttons["Get started"].tap()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()

        // Finding the router, by itself unless it's given.
        let found = app.element("foundRouter")
        if !found.waitForExistence(timeout: 30) {
            let hostname = try XCTUnwrap(
                environment["IB_HOSTNAME"], "The router wasn't found by itself: give it in TEST_RUNNER_IB_HOSTNAME.")
            app.buttons["Enter address"].tap()
            let field = app.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText(hostname)
            app.buttons["Connect"].tap()
            XCTAssertTrue(found.waitForExistence(timeout: 10), "no Internet-Box at the given address")
        }
        XCTAssertTrue(found.label.hasPrefix("Internet-Box"), found.label)
        // e.g. "Internet-Box 5 Pro found at internetbox.swisscom.ch"
        let model = found.label.components(separatedBy: " found at ").first
        app.buttons["Continue"].tap()

        // The password is filled in. One try: if the router refuses, the test stops.
        let logIn = app.buttons["logIn"]
        XCTAssertTrue(logIn.waitForExistence(timeout: 10))
        XCTAssertTrue(logIn.isEnabled, "the password didn't reach the app")
        logIn.tap()
        let name = app.textFields["routerName"]
        guard name.waitForExistence(timeout: 30) else {
            let refused = app.element(containing: "didn't accept").exists
            XCTFail(refused ? "The router didn't accept the password." : "The password check didn't finish.")
            return
        }
        // A new router is named after its model.
        XCTAssertEqual(name.value as? String, model)
        app.buttons["finishOnboarding"].tap()

        // Home, then every tab: each shows the router's data, without problems.
        expect("Internet is working", in: app, timeout: 30)
        expect("Internet now", in: app, timeout: 30)
        expect("connected ·", in: app, timeout: 30, scrolling: true)
        // The router's model, e.g. "Internet-Box 5 Pro".
        expect("Internet-Box", in: app, scrolling: true)
        expectNoProblems(in: app)

        // Live: the internet's speed with history within 2 s (01 › Live, *Acceptance*), then every part.
        app.showTab("Live")
        let internet = app.element("internetNow")
        XCTAssertTrue(internet.waitForExistence(timeout: 10))
        let speed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH 'Download'"), object: internet)
        wait(for: [speed], timeout: 5)
        expectNoProblems(in: app)
        // The breakdown's row, before scrolling on: "Wired" is a filter too, and the row has its speed after a comma.
        let wired = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Wired,'")).firstMatch
        XCTAssertTrue(wired.waitForExistence(timeout: 10))
        wired.tap()
        // The ports, e.g. "ETH4".
        expect("ETH", in: app)
        expectNoProblems(in: app)
        app.goBack()
        expect("Top devices", in: app, scrolling: true)
        expect("Memory", in: app, scrolling: true)
        expectNoProblems(in: app)

        app.showTab("Devices")
        expect("Connected", in: app, timeout: 30)
        expectNoProblems(in: app)

        app.showTab("Wi-Fi")
        expect("Home network", in: app, timeout: 30)
        // After a card for each band, e.g. three with 6 GHz.
        expect("Guest network", in: app, scrolling: true)
        expectNoProblems(in: app)

        app.showTab("More")
        var screens: [(row: String, shows: String)] = [
            ("Internet", "Public IPv4 address"), ("Internet blocking", "Internet blocking"),
            ("Network", "Router's address"), ("Router", "Firmware"), ("Settings", "Advanced mode"),
        ]
        if app.buttons["Remote access"].waitForExistence(timeout: 5) {
            screens.insert(("Remote access", "VPN"), at: 2)
        }
        for screen in screens {
            app.open(screen.row)
            expect(screen.shows, in: app, timeout: 30)
            expectNoProblems(in: app)
            app.goBack()
        }
    }

    /// No banner, and no section that couldn't load, a moment after the screen showed.
    @MainActor
    private func expectNoProblems(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        sleep(2)
        XCTAssertFalse(app.element("banner").exists, "the connection banner shows", file: file, line: line)
        XCTAssertFalse(app.element(containing: "Couldn't").exists, "a section couldn't load", file: file, line: line)
    }
}
