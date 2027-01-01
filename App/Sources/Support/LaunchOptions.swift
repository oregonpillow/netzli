import Foundation
import InternetBoxKit

/// How the app was started. UI tests and screenshots start it in demo mode, with `-demo` (02 › Demo).
///
/// - `-demo`: the demo, whatever was saved.
/// - `-reset`: start afresh, without saved routers, passwords or settings.
/// - `-advanced`: Advanced mode on.
/// - `-tab <home|live|devices|wifi|more>`, `-open <screen>`: a tab, or a screen of More (`Route`'s names, e.g.
///   `internet`, `speedTest`, `blocking`, `remoteAccess`, `vpnClient:<name>`, `security`, `network`, `router`,
///   `shortcuts`, `settings`, `alerts`), of Live (`routerHealth`, `ports`, `port:<name>`,
///   `band:<2.4GHz|5GHz|6GHz>`), of Wi-Fi (`radio:<band>`, `neighbours:<band>`), or a device (`device:<MAC>`).
/// - `-demoFail <call>`, `-demoMissing <call>`, `-demoEmpty <call>`: the demo's calls whose path contains `<call>`
///   fail, are missing (404), or answer an empty list, for the states of 01 › *When something's missing*.
/// - `-demoDelay <seconds>`: each of the demo's changes takes this long, as on a real router.
/// - `-demoSlow <call>`: the demo's reads whose path contains `<call>` take 10 s, e.g. to see a section's placeholder.
/// - `-demoAlert <newDevice|restarted|ipConflict|publicAddress>`: in debug builds, the demo sends that alert as a
///   notification, for UI tests (`AlertNotifications.sendDemo`).
/// - `-screenshots`: the App Store's screenshots, in debug builds: the demo without its banner (02 › Release).
/// - `-uiTesting`: started by a UI test. In debug builds, onboarding then fills in the router's password from the
///   named pipe at the environment's `NETZLI_TEST_PASSWORD_PIPE`, for the UI test with a real router
///   (`tools/router-ui-test.sh`). A typed password could lose a character, and the router counts every wrong one
///   (08 › H2). Xcode keeps the environment in the test results and the simulator's log: only the pipe's path goes
///   there.
struct LaunchOptions: Equatable, Sendable {
    var isDemo: Bool
    var reset: Bool
    var advanced: Bool
    var tab: String?
    var screen: String?
    var faults: DemoFaults
    /// Unit tests run inside the app, which then starts nothing of its own.
    var isUnitTesting: Bool
    var testPasswordPipe: String?
    var hidesDemoBanner = false
    var demoAlert: String?

    init(arguments: [String], environment: [String: String] = ProcessInfo.processInfo.environment) {
        let arguments = Array(arguments.dropFirst())
        isDemo = arguments.contains("-demo")
        reset = arguments.contains("-reset")
        advanced = arguments.contains("-advanced")
        func values(_ flag: String) -> [String] {
            arguments.indices.filter { arguments[$0] == flag && $0 + 1 < arguments.count }.map { arguments[$0 + 1] }
        }
        tab = values("-tab").last
        screen = values("-open").last
        faults = DemoFaults(
            failing: values("-demoFail"), missing: values("-demoMissing"), empty: values("-demoEmpty"),
            slow: values("-demoSlow"),
            changeDelay: values("-demoDelay").last.flatMap(Double.init))
        isUnitTesting = environment["XCTestConfigurationFilePath"] != nil && !arguments.contains("-uiTesting")
        #if DEBUG
            if arguments.contains("-uiTesting") { testPasswordPipe = environment["NETZLI_TEST_PASSWORD_PIPE"] }
            hidesDemoBanner = arguments.contains("-screenshots")
            demoAlert = values("-demoAlert").last
        #endif
    }
}

extension Navigator {
    /// Opens what the launch options ask for, e.g. `-tab devices` or `-open device:02:00:00:00:00:06`.
    func open(launch: LaunchOptions) {
        if let tab = launch.tab {
            switch tab {
            case "live": self.tab = .live
            case "devices": self.tab = .devices
            case "wifi": self.tab = .wifi
            case "more": self.tab = .more
            default: self.tab = .home
            }
        }
        guard let screen = launch.screen else { return }
        let route: Route? =
            switch screen {
            case "internet": .internet
            case "speedTest": .speedTest
            case "blocking": .blocking
            case "remoteAccess": .remoteAccess
            case "security": .security
            case "network": .network
            case "router": .router
            case "shortcuts": .shortcuts
            case "settings": .settings
            case "alerts": .alerts
            case "routers": .routers
            case "about": .about
            case "report": .report
            case "routerHealth": .routerHealth
            case "ports": .ports
            default:
                if screen.hasPrefix("device:") {
                    .device(String(screen.dropFirst("device:".count)))
                } else if screen.hasPrefix("port:") {
                    .port(String(screen.dropFirst("port:".count)))
                } else if screen.hasPrefix("vpnClient:") {
                    .vpnClient(String(screen.dropFirst("vpnClient:".count)))
                } else if screen.hasPrefix("band:") {
                    WiFiBand(rawValue: String(screen.dropFirst("band:".count))).map(Route.band)
                } else if screen.hasPrefix("radio:") {
                    WiFiBand(rawValue: String(screen.dropFirst("radio:".count))).map(Route.radio)
                } else if screen.hasPrefix("neighbours:") {
                    WiFiBand(rawValue: String(screen.dropFirst("neighbours:".count))).map(Route.neighbours)
                } else {
                    nil
                }
            }
        if let route { open(route) }
    }
}
