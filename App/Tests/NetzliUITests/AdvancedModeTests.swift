import XCTest

/// Advanced mode (07 › P4.5, 01 › *Advanced mode*): every screen, with Advanced mode off and on. Off, nothing Advanced
/// (05: tier Advanced) shows anywhere, from the top of each screen to its end. On, each screen shows its Advanced parts,
/// and the screens only they lead to open. Remote access's warning about a rule on the VPN's port isn't counted: it
/// shows in Everyday mode too (01 › *Remote access*).
final class AdvancedModeTests: XCTestCase {
    struct Screen {
        /// `-tab` or `-open`, and its value.
        var launch: [String]
        var title: String
        /// What's Advanced on it, which shows with Advanced mode on: predicates' formats.
        var advanced: [String] = []
    }

    static let upnpAlert = "label BEGINSWITH 'UPnP is on'"
    static let liveRadios = "label == 'Wi-Fi radios'"
    static let radios = "identifier BEGINSWITH 'radio-'"
    static let neighbours = "identifier == 'neighbours'"
    static let portForwarding = "label == 'Port forwarding'"
    static let addRule = "identifier == 'addRule'"
    static let security = "label == 'Security'"
    static let dns = "identifier BEGINSWITH 'dns-'"
    static let backups = "identifier IN {'saveBackup', 'restoreBackup'}"
    static let exposed = "label CONTAINS 'is exposed to the internet'"

    /// Everything Advanced that a screen of Everyday mode could show.
    static var anythingAdvanced: NSPredicate {
        NSPredicate(
            format: [
                upnpAlert, liveRadios, radios, neighbours, portForwarding, addRule, security, dns, backups, exposed,
            ]
            .map { "(\($0))" }.joined(separator: " OR "))
    }

    /// Every screen of Everyday mode, by tab: what's Advanced on each.
    static let screens: [Screen] = [
        Screen(launch: ["-tab", "home"], title: "Home", advanced: [upnpAlert]),
        Screen(launch: ["-tab", "live"], title: "Live", advanced: [liveRadios]),
        Screen(launch: ["-open", "band:5GHz"], title: "Wi-Fi 5 GHz"),
        Screen(launch: ["-open", "ports"], title: "Ports"),
        Screen(launch: ["-open", "port:ETH4"], title: "ETH4"),
        Screen(launch: ["-open", "routerHealth"], title: "Router health"),
        Screen(launch: ["-tab", "devices"], title: "Devices"),
        Screen(
            launch: ["-open", "device:02:00:00:00:00:0E"], title: "Raspberry Pi", advanced: [portForwarding, addRule]),
        Screen(launch: ["-tab", "wifi"], title: "Wi-Fi", advanced: [radios, neighbours]),
        Screen(launch: ["-tab", "more"], title: "More", advanced: [security]),
        Screen(launch: ["-open", "internet"], title: "Internet"),
        Screen(launch: ["-open", "speedTest"], title: "Speed test"),
        Screen(launch: ["-open", "blocking"], title: "Internet blocking"),
        Screen(launch: ["-open", "remoteAccess"], title: "Remote access"),
        Screen(launch: ["-open", "vpnClient:Anna-iPhone"], title: "Anna-iPhone"),
        Screen(launch: ["-open", "network"], title: "Network", advanced: [dns]),
        Screen(launch: ["-open", "router"], title: "Router", advanced: [backups]),
        Screen(launch: ["-open", "shortcuts"], title: "Shortcuts"),
        Screen(launch: ["-open", "settings"], title: "Settings"),
        Screen(launch: ["-open", "alerts"], title: "Alerts"),
        Screen(launch: ["-open", "routers"], title: "Routers"),
        Screen(launch: ["-open", "about"], title: "About"),
        Screen(launch: ["-open", "report"], title: "Report a problem"),
    ]

    /// The screens that only Advanced parts lead to.
    static let advancedScreens: [Screen] = [
        Screen(launch: ["-open", "security"], title: "Security"),
        Screen(launch: ["-open", "radio:5GHz"], title: "Wi-Fi 5 GHz"),
        Screen(launch: ["-open", "neighbours:5GHz"], title: "Nearby networks"),
    ]

    @MainActor
    func testNothingAdvancedWhileOff() {
        for screen in Self.screens {
            let app = open(screen, advanced: false)
            var found: [String] = []
            forEachScroll(of: app) {
                found += app.descendants(matching: .any).matching(Self.anythingAdvanced).allElementsBoundByIndex
                    .map { [$0.identifier, $0.label].filter { !$0.isEmpty }.joined(separator: ": ") }
            }
            XCTAssertEqual(Set(found), [], "\(screen.title) shows what's Advanced")
        }
    }

    @MainActor
    func testAdvancedPartsWhileOn() {
        for screen in Self.screens where !screen.advanced.isEmpty {
            let app = open(screen, advanced: true)
            for part in screen.advanced {
                let element = app.descendants(matching: .any).matching(NSPredicate(format: part)).firstMatch
                var shown = element.waitForExistence(timeout: 5)
                forEachScroll(of: app) { shown = shown || element.exists }
                XCTAssertTrue(shown, "\(screen.title) doesn't show \(part)")
            }
        }
        for screen in Self.advancedScreens {
            _ = open(screen, advanced: true)
        }
    }

    /// Launches the demo on the screen, and waits for its title.
    @MainActor
    private func open(_ screen: Screen, advanced: Bool) -> XCUIApplication {
        let app = XCUIApplication.netzli("-reset", "-demo")
        app.launchArguments += (advanced ? ["-advanced"] : []) + screen.launch
        app.launch()
        XCTAssertTrue(
            app.navigationBars[screen.title].waitForExistence(timeout: 10), "\(screen.title) didn't open")
        // What the screen reads, e.g. Home's alerts, comes a moment later.
        _ = app.descendants(matching: .any).matching(Self.anythingAdvanced).firstMatch.waitForExistence(timeout: 2)
        return app
    }

    /// Runs `body` at the top of the screen and after each of a few swipes up: lists make their rows as they show.
    @MainActor
    private func forEachScroll(of app: XCUIApplication, swipes: Int = 4, _ body: () -> Void) {
        body()
        let list = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.scrollViews.firstMatch
        guard list.exists else { return }
        for _ in 0..<swipes {
            list.swipeUp()
            body()
        }
    }
}
