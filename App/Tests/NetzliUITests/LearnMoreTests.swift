import XCTest

/// *Learn more…* under a section's note (01 › *Learn more*): it opens the topic's explanation in three parts, and
/// shows only where its setting does, so the Advanced ones only in Advanced mode.
final class LearnMoreTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The guest network's, on the Wi-Fi tab without Advanced mode, where band steering's doesn't show.
    @MainActor
    func testEverydayTopic() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "wifi")
        app.launch()
        XCTAssertTrue(app.switches["wifiSwitch"].waitForExistence(timeout: 10))
        let learnMore = app.buttons["learnMore-guestNetwork"]
        app.scroll(to: learnMore)
        app.scrollToEnd()
        XCTAssertFalse(app.element("learnMore-bandSteering").exists, "band steering is Advanced")
        app.scrollUp(to: learnMore)
        learnMore.tap()
        let bar = app.navigationBars["Guest network"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        for text in ["What is it?", "Why use it?", "Good to know", "but can't reach your devices at home."] {
            expect(text, in: app)
        }
        screenshot("Learn more", of: app)
        bar.buttons["Done"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
    }

    /// (A) Each of the Security screen's, with its own title.
    @MainActor
    func testAdvancedTopics() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced", "-open", "security")
        app.launch()
        for (topic, title) in [
            ("firewall", "Firewall"), ("upnp", "UPnP"), ("portForwarding", "Port forwarding"), ("dmz", "DMZ"),
        ] {
            let learnMore = app.buttons["learnMore-\(topic)"]
            app.scroll(to: learnMore)
            learnMore.tap()
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 5), title)
            expect("Good to know", in: app)
            bar.buttons["Done"].tap()
            XCTAssertTrue(bar.waitForNonExistence(timeout: 5), title)
        }
    }
}
