import AppIntents
import SwiftUI

@main
struct NetzliApp: App {
    @State private var app: AppModel?
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let launch = LaunchOptions(arguments: ProcessInfo.processInfo.arguments)
        // Unit tests run inside the app: they make their own models, and the app shows nothing.
        let app = launch.isUnitTesting ? nil : AppModel(launch: launch)
        if let app {
            // For the actions in Shortcuts and their pickers (06), also when iOS starts the app just for one.
            AppDependencyManager.shared.add(dependency: app)
            // For a tap on an alert, also when it starts the app (06 › Alerts).
            app.notifications.start(app: app)
        }
        _app = State(initialValue: app)
    }

    var body: some Scene {
        let app = app
        WindowGroup {
            if let app {
                RootView()
                    .environment(app)
                    .onChange(of: scenePhase) { _, phase in app.scenePhaseChanged(to: phase) }
            }
        }
        .commands { AppCommands() }
        // For the alerts (06 › Alerts), also when iOS starts the app just for it.
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await app?.refreshInBackground()
        }
    }
}
