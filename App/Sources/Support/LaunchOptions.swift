/// How the app was started. UI tests and screenshots start it in demo mode, with `-demo` (02 › Demo).
struct LaunchOptions: Equatable, Sendable {
    var isDemo: Bool

    init(arguments: [String]) {
        isDemo = arguments.dropFirst().contains("-demo")
    }
}
