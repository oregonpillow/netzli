import Testing

@testable import Netzli

@Suite("Launch options")
struct LaunchOptionsTests {
    @Test("-demo starts the demo")
    func demo() {
        #expect(LaunchOptions(arguments: ["Netzli", "-demo"]).isDemo)
        #expect(!LaunchOptions(arguments: ["Netzli"]).isDemo)
        #expect(!LaunchOptions(arguments: ["-demo"]).isDemo, "the first argument is the app itself")
    }
}
