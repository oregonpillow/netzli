import SwiftUI

@main
struct NetzliApp: App {
    @State private var app: AppModel?
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let launch = LaunchOptions(arguments: ProcessInfo.processInfo.arguments)
        // Unit tests run inside the app: they make their own models, and the app shows nothing.
        _app = State(initialValue: launch.isUnitTesting ? nil : AppModel(launch: launch))
    }

    var body: some Scene {
        WindowGroup {
            if let app {
                RootView()
                    .environment(app)
                    .onChange(of: scenePhase) { _, phase in app.scenePhaseChanged(to: phase) }
            }
        }
    }
}
