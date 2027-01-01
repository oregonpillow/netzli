import XCTest

/// The App Store's screenshots (07 › P5.5, 02 › *Release*): the demo, without its banner (`-screenshots`), in the
/// order of the store. `tools/app-store-screenshots.sh` runs this on the store's sizes and in each language, with
/// `TEST_RUNNER_NETZLI_LANGUAGE=de`, `fr` or `it` (07 › P9.4), and saves them; on its own, it runs only with
/// `TEST_RUNNER_NETZLI_APP_STORE=1`, in English.
///
/// It finds what it waits for by identifiers, or by words every language keeps, e.g. "Apple TV", as the demo's names
/// are translated too.
final class AppStoreScreenshots: XCTestCase {
    /// The only label it taps, in each language.
    static let share = ["en": "Share", "de": "Teilen", "fr": "Partager", "it": "Condividi"]

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["NETZLI_APP_STORE"] == "1" else {
            throw XCTSkip("The App Store's screenshots are made with TEST_RUNNER_NETZLI_APP_STORE=1.")
        }
    }

    @MainActor
    func testScreenshots() throws {
        let language = ProcessInfo.processInfo.environment["NETZLI_LANGUAGE"] ?? "en"
        let shareLabel = try XCTUnwrap(Self.share[language], "no screenshots in \(language)")
        // The iPad shows lists next to what's chosen in them (07 › P8.1).
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        var number = 0
        func launch(_ arguments: String...) -> XCUIApplication {
            let app = XCUIApplication.netzli("-reset", "-demo", "-screenshots", language: language)
            // Swiss formats, e.g. for the times, in German, French and Italian.
            if language != "en" { app.launchArguments += ["-AppleLocale", "\(language)_CH"] }
            app.launchArguments += arguments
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
        XCTAssertTrue(app.element("status").waitForExistence(timeout: 10))
        waitUntil(app.element("internetNow"), "value", startsWith: "Download")
        XCTAssertFalse(app.element("banner").exists, "no demo banner")
        sleep(3)
        keep("Home", of: app)

        app = isPad ? launch("-open", "band:5GHz") : launch("-tab", "live")
        waitUntil(app.element("internetNow"), "label", startsWith: "Download")
        // The breakdown's chart starts when Live opens.
        sleep(45)
        keep("Live", of: app)

        if !isPad {
            app = launch("-tab", "devices")
            // Near the top in every language: the list makes its rows as they show.
            XCTAssertTrue(app.element(containing: "Apple TV").waitForExistence(timeout: 10))
            sleep(2)
            keep("Devices", of: app)
        }

        // On the iPad, next to the list.
        app = launch("-open", "device:02:00:00:00:00:0C")
        XCTAssertTrue(app.element(containing: "Noah").waitForExistence(timeout: 10))
        XCTAssertTrue(app.element("deviceSpeed").waitForExistence(timeout: 10))
        sleep(3)
        keep(isPad ? "Devices" : "Device", of: app)

        app = launch("-open", "device:02:00:00:00:00:06")
        let schedule = app.buttons["schedule"]
        app.scroll(to: schedule)
        schedule.tap()
        XCTAssertTrue(app.element("weekGrid").waitForExistence(timeout: 10))
        sleep(1)
        keep("Schedule", of: app)

        app = launch("-tab", "wifi")
        let share = app.buttons[shareLabel].firstMatch
        expectEnabled(share)
        // A simulator that has just started asks later.
        let code = app.images.matching(NSPredicate(format: "label CONTAINS 'QR'")).firstMatch
        tapAndUnlock(share, until: code)
        XCTAssertTrue(code.waitForExistence(timeout: 20))
        sleep(1)
        keep("Share Wi-Fi", of: app)

        app = launch("-open", "speedTest")
        let start = app.buttons["startSpeedTest"]
        expectEnabled(start)
        start.tap()
        XCTAssertTrue(app.element("speedTestProgress").waitForExistence(timeout: 10))
        XCTAssertTrue(app.element("speedTestProgress").waitForNonExistence(timeout: 60))
        XCTAssertFalse(app.element("speedTestFailure").exists)
        sleep(1)
        keep("Speed test", of: app)
    }
}
