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
        XCTAssertTrue(app.staticTexts["Demo: these aren't real devices."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Internet is working"].waitForExistence(timeout: 10))
    }
}
