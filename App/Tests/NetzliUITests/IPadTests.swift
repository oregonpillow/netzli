import XCTest

/// The iPad (07 › P8.1): tabs at the top, lists next to what's chosen in them, the keyboard's shortcuts and several
/// windows. The other UI tests run on the iPhone, where these skip; `tools/ci-local.sh` runs them on an iPad.
final class IPadTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(_ arguments: String...) throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "This runs on an iPad.")
        let app = XCUIApplication.netzli("-reset", "-demo")
        app.launchArguments += arguments
        app.launch()
        return app
    }

    /// Devices, Live and More show their list and what's chosen in it side by side, in both orientations.
    @MainActor
    func testSideBySide() throws {
        let app = try launch("-tab", "devices")
        expect("Choose a device", in: app, timeout: 20)
        let lena = app.button(containing: "Lena's iPad")
        XCTAssertTrue(lena.waitForExistence(timeout: 10))
        lena.tap()
        expect("Connected via Wi-Fi 2.4 GHz", in: app)
        XCTAssertTrue(app.button(containing: "Anna's MacBook Air").isHittable, "the list stays")

        XCUIDevice.shared.orientation = .landscapeLeft
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        expect("Connected via Wi-Fi 2.4 GHz", in: app)
        app.button(containing: "Apple TV").tap()
        expect("Connected via Ethernet", in: app)
        XCTAssertFalse(app.element(containing: "Connected via Wi-Fi 2.4 GHz").exists)

        // In landscape, the tabs are in a sidebar.
        XCTAssertTrue(app.cells["Live"].exists, "no sidebar")
        app.cells["Live"].tap()
        expect("Choose a row", in: app)
        app.button(containing: "Wi-Fi 5 GHz").tap()
        XCTAssertTrue(app.navigationBars["Wi-Fi 5 GHz"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.button(containing: "Wired").isHittable, "the breakdown stays")

        app.cells["More"].tap()
        expect("Choose a row", in: app)
        app.buttons["Settings"].firstMatch.tap()
        app.open("Alerts")
        expect("New device", in: app)
        XCTAssertTrue(app.buttons["Internet"].firstMatch.isHittable, "More's list stays")
    }

    /// A notification, or Shortcuts' *Open device*, opens the device next to the list.
    @MainActor
    func testOpenDevice() throws {
        let app = try launch("-open", "device:02:00:00:00:00:06")
        expect("Connected via Wi-Fi 2.4 GHz", in: app, timeout: 20)
        XCTAssertTrue(app.button(containing: "Lena's iPad").isSelected, "the list shows which one it is")
    }

    /// More › Shortcuts leaves out what an iPad doesn't have, the Action button and NFC (07 › P8.2).
    @MainActor
    func testShortcuts() throws {
        let app = try launch("-open", "shortcuts")
        expect("In Control Center: Wake device.", in: app, timeout: 20)
        expect("Add the Shortcuts control, then choose the shortcut.", in: app, scrolling: true)
        expect("need an unlocked iPad", in: app)
        XCTAssertFalse(app.element(containing: "Action button").exists, "an iPad has no Action button")
        XCTAssertFalse(app.element(containing: "NFC").exists, "an iPad can't read NFC tags")
    }

    /// ⌘1 to ⌘5 show the tabs, and ⌘R refreshes the screen in front.
    @MainActor
    func testKeyboard() throws {
        let app = try launch()
        expect("Internet is working", in: app, timeout: 20)
        app.typeKey("3", modifierFlags: .command)
        expect("Choose a device", in: app)
        app.typeKey("2", modifierFlags: .command)
        expect("Choose a row", in: app)
        app.typeKey("1", modifierFlags: .command)
        // Home's "Updated" moves on every 30 seconds.
        XCTAssertTrue(app.element(containing: "Updated 30 seconds ago").waitForExistence(timeout: 40))
        app.typeKey("r", modifierFlags: .command)
        expect("Updated now", in: app)
    }
}
