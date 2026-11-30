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
}
