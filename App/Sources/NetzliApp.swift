import SwiftUI

@main
struct NetzliApp: App {
    private let launch = LaunchOptions(arguments: ProcessInfo.processInfo.arguments)

    var body: some Scene {
        WindowGroup {
            PlaceholderView(isDemo: launch.isDemo)
        }
    }
}
