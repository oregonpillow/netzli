import XCTest

/// 07 › P7.3: the alerts as iOS shows them (06 › Alerts). The demo sends one with `-demoAlert`, as background refresh
/// would; the test goes to the Home Screen and waits for it.
final class AlertTests: XCTestCase {
    @MainActor private var springboard: XCUIApplication {
        XCUIApplication(bundleIdentifier: "com.apple.springboard")
    }

    override func setUp() {
        continueAfterFailure = false
    }

    /// Tapping a restart's notification opens More › Router.
    @MainActor
    func testTapOpensItsScreen() {
        let app = launch(alert: "restarted")
        notification("Your router restarted at").tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "Netzli didn't open")
        XCTAssertTrue(app.navigationBars["Router"].waitForExistence(timeout: 10), "not on More › Router")
    }

    /// A new device's *Show* opens the device.
    @MainActor
    func testShow() {
        let app = launch(alert: "newDevice")
        button("Show", of: notification("New on ")).tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "Netzli didn't open")
        XCTAssertTrue(app.navigationBars["Anna's MacBook Air"].waitForExistence(timeout: 10), "not on the device")
    }

    /// A new device's *Block internet* blocks it without opening the app, and a second notification says so. Tapping
    /// that opens the device, blocked.
    @MainActor
    func testBlockInternet() {
        let app = launch(alert: "newDevice")
        button("Block internet", of: notification("New on ")).tap()
        let answer = notification("Anna's MacBook Air can't use the internet now.")
        XCTAssertNotEqual(app.state, .runningForeground, "Netzli opened")
        answer.tap()
        XCTAssertTrue(app.navigationBars["Anna's MacBook Air"].waitForExistence(timeout: 10), "not on the device")
        expect(app.switches["blockInternet"], value: "1")
    }

    /// Starts the demo with `alert`, allows notifications if iOS asks, and goes to the Home Screen.
    @MainActor
    private func launch(alert: String) -> XCUIApplication {
        let app = XCUIApplication.netzli("-reset", "-demo", "-demoAlert", alert)
        app.launch()
        let allow = springboard.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) {
            allow.tap()
        }
        XCUIDevice.shared.press(.home)
        return app
    }

    /// The notification whose text contains `text`, as a banner.
    @MainActor
    private func notification(_ text: String) -> XCUIElement {
        let banner = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 30), "no notification with \"\(text)\"")
        return banner
    }

    /// A button of `notification`, which a long press shows.
    @MainActor
    private func button(_ title: String, of notification: XCUIElement) -> XCUIElement {
        notification.press(forDuration: 1.5)
        let button = springboard.buttons[title]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no \(title) on the notification")
        return button
    }
}
