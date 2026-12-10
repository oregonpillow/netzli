import XCTest

/// Accessibility (07 › P5.2, 01 › *Accessibility and languages*): Xcode's accessibility audit on every screen and
/// sheet of the demo, with Advanced mode on, at the standard text size and at the largest.
///
/// The audit checks descriptions, the size of what can be tapped and traits. Contrast, Dynamic Type and clipped text
/// aren't checked: the audit reports the system's own colours and text styles there (01 › *Look*), and the rows under
/// the tab bar or the banner as clipped. The largest size is checked by eye instead, on the screenshots that
/// `testLargestTextSize` makes with `TEST_RUNNER_NETZLI_SCREENSHOTS=1` (08, 2026-12-03). With
/// `TEST_RUNNER_NETZLI_LANGUAGE=de`, `fr` or `it` it makes them in that language, for the longer texts (07 › P9.2).
///
/// The audits take about 22 minutes, for layouts that rarely change: they run only with
/// `TEST_RUNNER_NETZLI_ACCESSIBILITY=1`, e.g. before a release (02 › *Release*). The other tests always run.
final class AccessibilityTests: XCTestCase {
    static let checked: XCUIAccessibilityAuditType = [.sufficientElementDescription, .hitRegion, .trait]
    static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    static let tappable: Set<XCUIElement.ElementType> = [
        .button, .switch, .toggle, .link, .textField, .secureTextField, .searchField, .slider, .stepper,
        .segmentedControl, .picker, .menuButton,
    ]

    /// A sheet, opened from a screen with the element `opener` (a predicate's format).
    struct Sheet {
        var launch: [String]
        var opener: String
        var title: String
        /// It asks for Face ID or the passcode first (01 › Secrets).
        var asksPasscode = false
    }

    static let sheets: [Sheet] = [
        Sheet(launch: ["-tab", "wifi"], opener: "identifier == 'editNetwork'", title: "Home network"),
        Sheet(launch: ["-tab", "wifi"], opener: "identifier == 'setWiFiSchedule'", title: "Schedule"),
        Sheet(launch: ["-tab", "wifi"], opener: "label == 'Share'", title: "Share Wi-Fi", asksPasscode: true),
        Sheet(launch: ["-open", "device:02:00:00:00:00:0E"], opener: "identifier == 'schedule'", title: "Schedule"),
        Sheet(
            launch: ["-open", "device:02:00:00:00:00:0E"], opener: "identifier == 'timeLimit'",
            title: "Daily time limit"),
        Sheet(launch: ["-open", "device:02:00:00:00:00:0E"], opener: "identifier == 'deviceType'", title: "Icon"),
        Sheet(
            launch: ["-open", "device:02:00:00:00:00:0D"], opener: "identifier == 'fixedIP'", title: "Fixed IP address"
        ),
        Sheet(launch: ["-open", "remoteAccess"], opener: "identifier == 'addVPNDevice'", title: "Add a VPN device"),
        Sheet(launch: ["-open", "security"], opener: "identifier == 'addRule'", title: "Add a rule"),
        Sheet(launch: ["-open", "security"], opener: "identifier == 'dmzDevice'", title: "Exposed device"),
        Sheet(launch: ["-open", "network"], opener: "identifier == 'dns-ipv4'", title: "DNS servers for IPv4"),
        Sheet(launch: ["-open", "blocking"], opener: "identifier == 'addBlockedDevice'", title: "Add a device"),
        Sheet(launch: ["-tab", "wifi"], opener: "identifier == 'learnMore-guestNetwork'", title: "Guest network"),
    ]

    /// The screens and sheets whose layout changes at the accessibility text sizes: rows with a speed, the banner,
    /// charts, the week grid, and onboarding, which scrolls only then.
    static let largeScreens: Set<String> = [
        "Home", "Live", "Wi-Fi 5 GHz", "Ports", "ETH4", "Router health", "Devices", "Raspberry Pi", "Schedule",
    ]

    @MainActor
    func testEveryScreen() throws {
        try Self.skipUnlessAsked()
        for screen in AdvancedModeTests.screens + AdvancedModeTests.advancedScreens {
            try audit(open(screen), name: screen.title)
        }
        for sheet in Self.sheets {
            try audit(open(sheet), name: sheet.title)
        }
        let onboarding = XCUIApplication.netzli("-reset")
        onboarding.launch()
        XCTAssertTrue(onboarding.buttons["Try the demo"].waitForExistence(timeout: 10))
        try audit(onboarding, name: "Onboarding")
    }

    @MainActor
    func testLargestTextSize() throws {
        try Self.skipUnlessAsked()
        let language = ProcessInfo.processInfo.environment["NETZLI_LANGUAGE"] ?? "en"
        for screen in AdvancedModeTests.screens where Self.largeScreens.contains(screen.title) {
            let app = open(screen, arguments: Self.largest, language: language)
            try audit(app, name: "\(screen.title) (\(language))", screenshots: true)
        }
        for sheet in Self.sheets where Self.largeScreens.contains(sheet.title) {
            let app = open(sheet, arguments: Self.largest, language: language)
            try audit(app, name: "\(sheet.title) (\(language))", screenshots: true)
        }
        let onboarding = XCUIApplication.netzli("-reset", language: language)
        onboarding.launchArguments += Self.largest
        onboarding.launch()
        let start = language == "en" ? onboarding.buttons["Try the demo"] : onboarding.buttons.firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        try audit(onboarding, name: "Onboarding (\(language))", screenshots: true)
    }

    /// A section's placeholder shows sample values, e.g. Home's "203.0.113.1": VoiceOver doesn't read them, until the
    /// router's answer is there.
    @MainActor
    func testPlaceholderHiddenFromVoiceOver() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-tab", "home", "-demoSlow", "NMC:getWANStatus")
        app.launch()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 10))
        let address = app.element(containing: "Public IP address")
        XCTAssertFalse(address.waitForExistence(timeout: 4), "the placeholder's address reaches VoiceOver")
        XCTAssertTrue(address.waitForExistence(timeout: 15), "the router's address doesn't")
    }

    /// The schedule's week grid has an element for each hour (01 › Devices, *Schedule editor*), grouped by day, so
    /// VoiceOver's rotor goes a day at a time.
    @MainActor
    func testWeekGridByDay() {
        let app = XCUIApplication.netzli("-reset", "-demo", "-open", "device:02:00:00:00:00:0E")
        app.launch()
        let schedule = app.buttons["schedule"]
        app.scroll(to: schedule)
        schedule.tap()
        XCTAssertTrue(app.navigationBars["Schedule"].waitForExistence(timeout: 5))
        for day in ["Monday", "Sunday"] {
            let column = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", day)).firstMatch
            XCTAssertTrue(column.waitForExistence(timeout: 5), "no \(day)")
            let hours = column.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH %@", "\(day), "))
            XCTAssertEqual(hours.count, 24, day)
        }
    }

    // MARK: - Helpers

    private static func skipUnlessAsked() throws {
        guard ProcessInfo.processInfo.environment["NETZLI_ACCESSIBILITY"] == "1" else {
            throw XCTSkip("The accessibility audit runs with TEST_RUNNER_NETZLI_ACCESSIBILITY=1.")
        }
    }

    /// Launches the demo on the screen, with Advanced mode on, and waits for its title, or in another language, where
    /// the test doesn't know the title, for a title.
    @MainActor
    private func open(
        _ screen: AdvancedModeTests.Screen, arguments: [String] = [], language: String = "en"
    ) -> XCUIApplication {
        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced", language: language)
        app.launchArguments += arguments + screen.launch
        app.launch()
        let title = language == "en" ? app.navigationBars[screen.title] : app.navigationBars.firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "\(screen.title) didn't open")
        return app
    }

    /// Opens the sheet and waits for its title, or in another language until the sheet covers what opened it.
    @MainActor
    private func open(_ sheet: Sheet, arguments: [String] = [], language: String = "en") -> XCUIApplication {
        let app = XCUIApplication.netzli("-reset", "-demo", "-advanced", language: language)
        app.launchArguments += arguments + sheet.launch
        app.launch()
        let opener = app.descendants(matching: .any).matching(NSPredicate(format: sheet.opener)).firstMatch
        app.scroll(to: opener, swipes: 10)
        if opener.elementType == .switch {
            opener.flip()
        } else {
            opener.tap()
        }
        if sheet.asksPasscode {
            enterPasscodeIfAsked()
        }
        if language == "en" {
            XCTAssertTrue(app.navigationBars[sheet.title].waitForExistence(timeout: 10), "\(sheet.title) didn't open")
        } else {
            let covered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: opener)
            XCTAssertEqual(XCTWaiter().wait(for: [covered], timeout: 10), .completed, "\(sheet.title) didn't open")
        }
        return app
    }

    /// Audits the screen at its top and after each of a few swipes up, as lists make their rows as they show.
    @MainActor
    private func audit(_ app: XCUIApplication, name: String, screenshots: Bool = false) throws {
        // What the screen reads comes a moment later.
        sleep(1)
        let list = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.scrollViews.firstMatch
        for scroll in 0..<5 {
            if screenshots {
                screenshot("\(name) \(scroll)", of: app)
            }
            try app.performAccessibilityAudit(for: Self.checked) { issue in
                Self.isExpected(issue)
            }
            guard list.exists else { return }
            // It waits until the rows stop moving: the audit takes what's on screen.
            list.swipeUp()
        }
    }

    /// Findings that are right as they are.
    @MainActor
    static func isExpected(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        // An element can be gone by now, e.g. a row that updates.
        guard let element = issue.element, element.exists else { return false }
        switch issue.auditType {
        case .hitRegion:
            // Only what can be tapped needs 44 points. The device's type, under its name, opens the same sheet as its
            // icon next to it, which is large: the type is a small target only for a finger that misses the icon. The
            // week grid's hours are for VoiceOver, which acts on the one it's on wherever the finger is: a finger
            // drags over the grid.
            return !tappable.contains(element.elementType) || ["deviceType", "hour"].contains(element.identifier)
        case .sufficientElementDescription:
            // The demo's DynDNS name: read as it's spelled, as it's typed.
            return element.label == "muellers.example.net"
        case .trait:
            // A device type, named after what it is.
            return element.label == "Wi-Fi button"
        default:
            return false
        }
    }
}
