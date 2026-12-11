import XCTest

extension XCUIApplication {
    /// The app, started with `arguments` (`LaunchOptions`), e.g. `-demo`. In English, as the tests find elements by
    /// their English labels, whatever the simulator's language; or in `language`, e.g. "de", for a test that doesn't.
    static func netzli(_ arguments: String..., language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(\(language))"] + arguments
        return app
    }

    /// The first element of any kind whose label contains `text`.
    func element(containing text: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The first button whose label contains `text`, e.g. "Show password" in "Password, Show password".
    func button(containing text: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).element(boundBy: 0)
    }

    /// The first element of any kind with this identifier.
    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func showTab(_ name: String) {
        tabBars.buttons[name].tap()
    }

    /// Opens a row that pushes a screen, e.g. "Internet" in More, or "Routers" with its value.
    func open(_ row: String) {
        let button = buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", row, "\(row),"))
            .firstMatch
        scroll(to: button)
        XCTAssertTrue(button.waitForExistence(timeout: 10), "no row “\(row)”")
        button.tap()
    }

    /// Scrolls the list down until `element` is there: lists make their rows as they show.
    func scroll(to element: XCUIElement, swipes: Int = 6) {
        guard !element.waitForExistence(timeout: 3) else { return }
        var left = swipes
        while !element.exists, left > 0 {
            collectionViews.firstMatch.swipeUp()
            left -= 1
        }
    }

    /// Scrolls the list back up until `element` can be tapped, e.g. a control at the top.
    func scrollUp(to element: XCUIElement, swipes: Int = 8) {
        var left = swipes
        while !(element.exists && element.isHittable), left > 0 {
            collectionViews.firstMatch.swipeDown()
            left -= 1
        }
    }

    /// Scrolls to the end of the list, e.g. before checking that a row isn't there.
    func scrollToEnd(swipes: Int = 4) {
        for _ in 0..<swipes {
            collectionViews.firstMatch.swipeUp()
        }
    }

    func goBack() {
        navigationBars.buttons.element(boundBy: 0).tap()
    }
}

extension XCUIElement {
    /// Flips a switch in a list: a tap on the switch itself, as a tap on its label doesn't flip it.
    func flip() {
        let inner = switches.firstMatch
        if inner.exists {
            inner.tap()
        } else {
            coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
    }

    /// Replaces a text field's text with `text`.
    func replaceText(with text: String) {
        tap()
        let current = (value as? String) ?? ""
        typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + text)
    }

    /// Taps one of this alert's buttons until the alert closes. Some simulators hide the keyboard while a test types,
    /// and show it again a moment later, which moves the alert: a tap then can miss its button.
    func tapButton(_ label: String) {
        for _ in 0..<3 where exists {
            buttons[label].tap()
            _ = waitForNonExistence(timeout: 2)
        }
    }
}

extension XCTestCase {
    /// Waits for an element with `text` in its label, and fails if it doesn't show.
    @MainActor
    func expect(
        _ text: String, in app: XCUIApplication, timeout: TimeInterval = 10, scrolling: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        if scrolling { app.scroll(to: app.element(containing: text)) }
        XCTAssertTrue(
            app.element(containing: text).waitForExistence(timeout: timeout), "“\(text)” isn't shown", file: file,
            line: line)
    }

    /// Fails unless an element with `text` in its label is there now: for what shows only briefly, e.g. "Copied" for
    /// 1.5 s. A wait looks the first time after about a second, which can be too late.
    @MainActor
    func expectNow(_ text: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.element(containing: text).exists, "“\(text)” isn't shown", file: file, line: line)
    }

    /// Waits until `element`'s value is `value`, e.g. "0" for a switch that's off.
    @MainActor
    func expect(
        _ element: XCUIElement, value: String, timeout: TimeInterval = 10, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(
            XCTWaiter().wait(for: [found], timeout: timeout), .completed,
            "\(element.identifier) is “\(String(describing: element.value))”, not “\(value)”", file: file, line: line)
    }

    /// Waits until `element`'s label is `label`, e.g. a button that changes what it does.
    @MainActor
    func expect(
        _ element: XCUIElement, label: String, timeout: TimeInterval = 10, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        XCTAssertEqual(
            XCTWaiter().wait(for: [found], timeout: timeout), .completed,
            "\(element.identifier) says “\(element.label)”, not “\(label)”", file: file, line: line)
    }

    /// Waits until `element` can be used, e.g. a button that waits for the router's settings.
    @MainActor
    func expectEnabled(
        _ element: XCUIElement, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line
    ) {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)
        XCTAssertEqual(
            XCTWaiter().wait(for: [enabled], timeout: timeout), .completed, "\(element.identifier) stays off",
            file: file, line: line)
    }

    /// Answers the system's question for Face ID or the passcode (01 › Secrets) if it comes. The simulator asks for
    /// its passcode, and takes any. It may take a few seconds to come, e.g. while another simulator runs tests too
    /// (ci-local.sh), so it waits until `next`, what shows without the question, e.g. after Face ID a moment ago.
    /// Returns whether it asked.
    @MainActor
    @discardableResult
    func enterPasscodeIfAsked(before next: XCUIElement? = nil, timeout: TimeInterval = 15) -> Bool {
        let field = XCUIApplication(bundleIdentifier: "com.apple.springboard").secureTextFields["Passcode field"]
        let deadline = Date.now.addingTimeInterval(timeout)
        repeat {
            if field.waitForExistence(timeout: 1) {
                field.typeText("1234\n")
                return true
            }
        } while next?.exists != true && Date.now < deadline
        return false
    }

    /// Taps `button`, which asks for Face ID or the passcode, and answers it, so that `next` shows, e.g. a password.
    /// The system's question can fail to show, the first time after the simulator starts or while it's busy ("UI
    /// activation timed out after 5 seconds"), and the app then does nothing, as when it's cancelled: then it taps
    /// again, once.
    @MainActor
    func tapAndUnlock(_ button: XCUIElement, until next: XCUIElement) {
        button.tap()
        if !enterPasscodeIfAsked(before: next), !next.waitForExistence(timeout: 5) {
            button.tap()
            enterPasscodeIfAsked(before: next)
        }
    }

    /// A screenshot in the results, for a look at the screens: only with `TEST_RUNNER_NETZLI_SCREENSHOTS=1`, and
    /// only in demo mode.
    @MainActor
    func screenshot(_ name: String, of app: XCUIApplication) {
        guard ProcessInfo.processInfo.environment["NETZLI_SCREENSHOTS"] == "1" else { return }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
