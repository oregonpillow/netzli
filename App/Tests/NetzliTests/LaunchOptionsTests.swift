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

    @Test("-reset, -advanced, -screenshots, and the demo's faults and delay")
    func flags() {
        let launch = LaunchOptions(arguments: [
            "Netzli", "-reset", "-advanced", "-demoFail", "Devices:get", "-demoFail", "NMC:getWANStatus",
            "-demoMissing", "LED", "-demoEmpty", "ToD:listMST",
        ])
        #expect(launch.reset && launch.advanced && !launch.isDemo)
        #expect(
            launch.faults
                == DemoFaults(failing: ["Devices:get", "NMC:getWANStatus"], missing: ["LED"], empty: ["ToD:listMST"]))
        #expect(LaunchOptions(arguments: ["Netzli", "-demoFail"]).faults.isEmpty, "a flag without its value")
        let slow = LaunchOptions(arguments: ["Netzli", "-demoDelay", "2"]).faults
        #expect(slow == DemoFaults(changeDelay: 2) && !slow.isEmpty)
        #expect(LaunchOptions(arguments: ["Netzli", "-demoDelay", "soon"]).faults.isEmpty)
        #expect(LaunchOptions(arguments: ["Netzli", "-demo", "-screenshots"]).hidesDemoBanner)
        #expect(!LaunchOptions(arguments: ["Netzli", "-demo"]).hidesDemoBanner)
    }

    @Test("Unit tests run inside the app, UI tests don't")
    func unitTesting() {
        let environment = ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]
        #expect(LaunchOptions(arguments: ["Netzli"], environment: environment).isUnitTesting)
        #expect(!LaunchOptions(arguments: ["Netzli", "-uiTesting"], environment: environment).isUnitTesting)
        #expect(!LaunchOptions(arguments: ["Netzli"], environment: [:]).isUnitTesting)
    }

    @MainActor
    @Test("-tab and -open open a tab, a screen of More, Live or Wi-Fi, or a device")
    func navigation() {
        let navigator = Navigator()
        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-tab", "wifi"]))
        #expect(navigator.tab == .wifi)

        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "remoteAccess"]))
        #expect(navigator.tab == .more && navigator.morePath == [.remoteAccess])
        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "speedTest"]))
        #expect(navigator.tab == .more && navigator.morePath == [.speedTest])
        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "vpnClient:Anna-iPhone"]))
        #expect(navigator.tab == .more && navigator.morePath == [.remoteAccess, .vpnClient("Anna-iPhone")])
        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "security"]))
        #expect(navigator.tab == .more && navigator.morePath == [.security])

        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "device:02:00:00:00:00:06"]))
        #expect(navigator.tab == .devices && navigator.devicesPath == [.device("02:00:00:00:00:06")])

        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "routerHealth"]))
        #expect(navigator.tab == .live && navigator.livePath == [.routerHealth])
        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "port:ETH4"]))
        #expect(navigator.tab == .live && navigator.livePath == [.port("ETH4")])

        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "band:5GHz"]))
        #expect(navigator.tab == .live && navigator.livePath == [.band(.fiveGHz)])
        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "radio:2.4GHz"]))
        #expect(navigator.tab == .wifi && navigator.wifiPath == [.radio(.twoPointFourGHz)])
        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "neighbours:6GHz"]))
        #expect(navigator.tab == .wifi && navigator.wifiPath == [.neighbours(.sixGHz)])
        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "radio:7GHz"]))
        #expect(navigator.wifiPath == [.neighbours(.sixGHz)], "an unknown band opens nothing")

        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-tab", "nonsense"]))
        #expect(navigator.tab == .home)
        navigator.open(launch: LaunchOptions(arguments: ["Netzli", "-open", "nonsense"]))
        #expect(navigator.tab == .home, "an unknown screen opens nothing")
    }
}

@MainActor
@Suite("Navigator")
struct NavigatorTests {
    @Test("Home's alerts open the device list filtered or searched; reset goes back to Home")
    func showDevices() {
        let navigator = Navigator()
        navigator.open(.device("02:00:00:00:00:06"))
        navigator.showDevices(filter: .blocked)
        #expect(navigator.tab == .devices && navigator.devicesPath.isEmpty && navigator.devicesFilter == .blocked)
        navigator.showDevices(search: "192.168.0.20")
        #expect(navigator.devicesFilter == .all && navigator.devicesSearch == "192.168.0.20")

        navigator.open(.router)
        navigator.reset()
        #expect(navigator.tab == .home && navigator.morePath.isEmpty && navigator.devicesSearch.isEmpty)
    }
}
