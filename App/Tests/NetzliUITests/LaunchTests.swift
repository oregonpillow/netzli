import XCTest

/// UI tests run in demo mode, without a router (02 › Demo).
final class LaunchTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testStartsInDemoMode() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Netzli"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Demo"].exists)
    }
}
