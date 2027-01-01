import BackgroundTasks
import Foundation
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
    private static let logger = Logger(subsystem: "netzli", category: "alerts")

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
