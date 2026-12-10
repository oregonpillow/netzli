import XCTest

/// From a cold start to Home with the router's cached data, in under 1 second on a recent iPhone (07 › P5.3).
///
/// It starts the app as it is, with the router saved in it: it resets nothing, and the app only reads from the router,
/// as whenever it opens. Without a saved router, in the demo, or behind App lock, it's skipped, as in CI.
///
/// - On an iPhone: open Netzli with your router (not the demo), turn App lock off, then run this test on the iPhone
///   from Xcode. Its report shows the time to Home, the average of 5 starts.
/// - `tools/router-ui-test.sh` runs it in its simulator after onboarding, which saves the router.
final class LaunchTests: XCTestCase {
    @MainActor
    func testColdStartToHome() throws {
        let app = XCUIApplication.netzli()
        app.launch()
        // Home's title is the router's name, e.g. "Internet-Box 5 Pro": its tab shows it's open.
        let home = app.tabBars.buttons["Home"]
        guard home.waitForExistence(timeout: 10), home.isSelected else {
            throw XCTSkip("Needs a router saved in the app, with App lock off: Home didn't open.")
        }
        if app.element(containing: "Demo: these aren't real devices.").exists {
            throw XCTSkip("Measures a saved router, not the demo: leave the demo first.")
        }
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
            app.launch()
        }
    }
}
