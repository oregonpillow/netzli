import BackgroundTasks
import Foundation
import UIKit
import os

/// Background refresh for the alerts (06 › Alerts, *How it works*): a `BGAppRefreshTask`, asked for whenever the app
/// goes to the background while an alert is on. iOS chooses when it runs, at the earliest 30 minutes later; the app
/// asks for the next one each time it runs.
enum BackgroundRefresh {
    /// Also in Info.plist's `BGTaskSchedulerPermittedIdentifiers`.
    static let identifier = "io.github.oregonpillow.netzli.refresh"
    static let interval: TimeInterval = 30 * 60
    /// How long the check may take: iOS gives a refresh about 30 seconds.
    static let limit: Duration = .seconds(20)
    /// The checks kept, for Settings › Alerts and the problem report: those of the last 7 days.
    static let checksKept: TimeInterval = 7 * 24 * 3600
    private static let logger = Logger(subsystem: "netzli", category: "alerts")

    /// Whether iOS lets the app refresh in the background: Background App Refresh in the Settings app, which Low Power
    /// Mode turns off for every app.
    enum Status: String, Sendable {
        case on
        case off
        /// Not allowed on this iPhone, e.g. by a configuration profile.
        case restricted
        case lowPowerMode = "off in Low Power Mode"

        @MainActor static var current: Status {
            if ProcessInfo.processInfo.isLowPowerModeEnabled { return .lowPowerMode }
            switch UIApplication.shared.backgroundRefreshStatus {
            case .available: return .on
            case .restricted: return .restricted
            default: return .off
            }
        }
    }

    /// A time background refresh ran.
    struct Check: Codable, Equatable, Sendable {
        var date: Date
        /// It read the router: this iPhone was at home or on the VPN, and the router answered.
        var reached: Bool
    }

    /// `checks` with `check` added, and without those older than `checksKept`.
    static func noting(_ check: Check, in checks: [Check]) -> [Check] {
        (checks + [check]).filter { check.date.timeIntervalSince($0.date) < checksKept }
    }

    /// Asks iOS for the next refresh, or cancels the one asked for when none is wanted, e.g. with every alert off.
    static func schedule(_ wanted: Bool, now: Date = .now) {
        guard wanted else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = now.addingTimeInterval(interval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // The simulator has no background refresh, nor does an iPhone with Background App Refresh off for Netzli.
            logger.notice("Background refresh wasn't scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }
}
