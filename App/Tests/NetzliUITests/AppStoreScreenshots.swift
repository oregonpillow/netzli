import XCTest

/// The App Store's screenshots (07 › P5.5, 02 › *Release*): the demo, without its banner (`-screenshots`), in the
/// order of the store. `tools/app-store-screenshots.sh` runs this on the store's sizes and saves them; on its own,
/// it runs only with `TEST_RUNNER_NETZLI_APP_STORE=1`.
final class AppStoreScreenshots: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["NETZLI_APP_STORE"] == "1" else {
            throw XCTSkip("The App Store's screenshots are made with TEST_RUNNER_NETZLI_APP_STORE=1.")
        }
    }

    @MainActor
    func testScreenshots() {
        var number = 0
        func launch(_ arguments: String...) -> XCUIApplication {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTesting", "-reset", "-demo", "-screenshots"] + arguments
            app.launch()
            return app
        }
        func keep(_ name: String, of app: XCUIApplication) {
            number += 1
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "\(number) \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        /// Waits until the element's label or value starts with `prefix`, e.g. a speed once Live has one.
        func waitUntil(_ element: XCUIElement, _ key: String, startsWith prefix: String) {
            XCTAssertTrue(element.waitForExistence(timeout: 10))
            let shown = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "\(key) BEGINSWITH %@", prefix), object: element)
            wait(for: [shown], timeout: 15)
        }

        var app = launch()
        expect("Internet is working", in: app)
        waitUntil(app.element("internetNow"), "value", startsWith: "Download")
        XCTAssertFalse(app.element("banner").exists, "no demo banner")
        sleep(3)
        keep("Home", of: app)

        app = launch("-tab", "live")
        waitUntil(app.element("internetNow"), "label", startsWith: "Download")
        // The breakdown's chart starts when Live opens.
        sleep(45)
        keep("Live", of: app)

        app = launch("-tab", "devices")
        expect("Lena's iPad", in: app)
        sleep(2)
        keep("Devices", of: app)

        app = launch("-open", "device:02:00:00:00:00:0C")
        expect("Noah's iPad", in: app)
        XCTAssertTrue(app.element("deviceSpeed").waitForExistence(timeout: 10))
        sleep(3)
        keep("Device", of: app)

        app = launch("-open", "device:02:00:00:00:00:06")
        let schedule = app.buttons["schedule"]
        app.scroll(to: schedule)
        schedule.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 10))
        sleep(1)
        keep("Schedule", of: app)

        app = launch("-tab", "wifi")
        let share = app.buttons["Share"].firstMatch
        expectEnabled(share)
        share.tap()
        // A simulator that has just started asks later.
        enterPasscodeIfAsked(timeout: 10)
        XCTAssertTrue(app.navigationBars["Share Wi-Fi"].waitForExistence(timeout: 20))
        expect("QR code to join", in: app)
        sleep(1)
        keep("Share Wi-Fi", of: app)

        app = launch("-open", "speedTest")
        let start = app.buttons["startSpeedTest"]
        expectEnabled(start)
        start.tap()
        XCTAssertTrue(app.element("speedTestProgress").waitForExistence(timeout: 10))
        XCTAssertTrue(app.element("speedTestProgress").waitForNonExistence(timeout: 60))
        expect("Last test:", in: app)
        sleep(1)
        keep("Speed test", of: app)
    }
}
