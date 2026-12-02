import DemoRouter
import Foundation
import InternetBoxKit
import Testing
import UniformTypeIdentifiers

@testable import Netzli

/// More's changes (07 › P3.4, 01 › More), with the demo's router: what each sends, and what the screens show once it's
/// read back.
@MainActor
@Suite("More's changes")
struct MoreChangeTests {
    // MARK: - Router

    @Test("The lights: a brightness from 0 (off) to 100, without asking, read back")
    func lights() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadLights()
        #expect(more.statusLight.value?.brightness == 100 && more.wifiLight.value?.brightness == 100)

        let (question, off) = await home.perform(LightRow.change(.status, brightness: 0))
        #expect(question == nil)
        #expect(off.result != nil)
        #expect(more.statusLight.value?.brightness == 0, "read back")
        #expect(more.wifiLight.value?.brightness == 100)

        let dimmed = await home.changes.perform(LightRow.change(.wireless, brightness: 30))
        #expect(dimmed.result != nil)
        #expect(more.wifiLight.value?.brightness == 30)
        #expect(LightRow.key(.status) != LightRow.key(.wireless), "each light's slider waits for its own change")
    }

    @Test("A light's brightness in words: below 30 %, it's off (08 › H24)")
    func lightWords() {
        #expect(LightRow.words(0) == "Off")
        #expect(LightRow.words(20) == "Off")
        #expect(LightRow.words(30) == Words.percent(0.3))
        #expect(LightRow.words(70) == Words.percent(0.7))
        #expect(LightRow.words(100) == Words.percent(1))
    }

    @Test("A light's slider: off, then 30 to 100 %; the router's brightness below 30 shows as off (08 › H24)")
    func lightSlider() {
        #expect(LightRow.offPosition == 20)
        #expect(LightRow.brightness(at: 20) == 0, "off")
        #expect(LightRow.brightness(at: 24.9) == 0)
        #expect(LightRow.brightness(at: 30) == 30)
        #expect(LightRow.brightness(at: 60.2) == 60)
        #expect(LightRow.brightness(at: 100) == 100)
        #expect(LightRow.position(0) == 20)
        #expect(LightRow.position(10) == 20)
        #expect(LightRow.position(29) == 20)
        #expect(LightRow.position(30) == 30)
        #expect(LightRow.position(100) == 100)
    }

    // MARK: - Internet blocking

    @Test(
        "Add a device: the devices that aren't listed; saving all week as it starts blocks it always, then it's in On")
    func addBlockedDevice() async throws {
        let home = try await ChangeTests.Household()
        let devices = home.router.devices
        await devices.loadAllTimeLimits()
        func listed() -> [DeviceBlocking] {
            DeviceBlocking.list(
                devices: devices.all, schedules: devices.schedules.value ?? [],
                limits: devices.allTimeLimits.value ?? [:])
        }
        let before = Set(listed().map(\.mac))
        let candidates = AddBlockedDeviceSheet.candidates(devices.all, listed: before, search: "")
        #expect(!before.isEmpty && !candidates.isEmpty)
        #expect(candidates.allSatisfy { !before.contains($0.mac ?? "") })
        #expect(candidates.first?.isConnected == true && candidates.last?.isConnected == false, "connected first")
        let pi = "02:00:00:00:00:0E"
        #expect(AddBlockedDeviceSheet.candidates(devices.all, listed: before, search: "raspberry").map(\.mac) == [pi])

        let (question, outcome) = await home.perform(DeviceScheduleEditor.change(mac: pi, grid: WeekGrid(.allWeek)))
        #expect(question == nil)
        #expect(outcome.result != nil)
        let added = try #require(listed().first { $0.mac == pi })
        #expect(added.isOn && added.isBlockedNow)
        #expect(added.lines == [Words.blockedTimes(.allWeek)])
        #expect(devices.blocked.contains(pi))
        #expect(
            !AddBlockedDeviceSheet.candidates(devices.all, listed: Set(listed().map(\.mac)), search: "").contains {
                $0.mac == pi
            })
    }

    // MARK: - Remote access

    @Test("The VPN server: off asks first, with the warning when this iPhone may be using the VPN; on doesn't ask")
    func vpnServer() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadRemoteAccess()
        #expect(more.vpnServer.value?.isEnabled == true)

        let (offQuestion, off) = await home.perform(VPNServerSwitch.change(false))
        #expect(offQuestion?.text == FunctionCatalog.function(named: "wireguard.set_server_enabled")?.question)
        #expect(offQuestion?.confirm == "Turn off")
        #expect(offQuestion != nil && offQuestion?.warning == nil, "the demo's iPhone is on the home Wi-Fi")
        #expect(off.result != nil && more.vpnServer.value?.isEnabled == false, "read back")
        #expect(home.waits.states.isEmpty, "nothing to wait for")

        let (onQuestion, on) = await home.perform(VPNServerSwitch.change(true))
        #expect(onQuestion == nil)
        #expect(on.result != nil && more.vpnServer.value?.isEnabled == true)

        // This iPhone isn't on the home network: it may be away, using the VPN.
        let away = try await ChangeTests.Household(thisDevice: nil)
        #expect(away.router.devices.thisDeviceConnection == nil)
        let (awayQuestion, awayOff) = await away.perform(VPNServerSwitch.change(false))
        #expect(awayQuestion?.warning == ChangeCoordinator.thisIPhoneWarning)
        #expect(awayOff.result != nil)
        #expect(away.waits.states.first == .reconnecting, "it waited for the router to answer again")
        #expect(away.router.state == .demo && away.changes.failure == nil)
    }

    @Test("A VPN device: it can connect, and reach the devices at home, each sent alone and read back")
    func vpnClientSwitches() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadRemoteAccess()
        let anna = { more.vpnClients.value?.first { $0.alias == "Anna-iPhone" } }
        #expect(anna()?.isEnabled == true && anna()?.intranetAccess == true)

        let off = VPNClientSwitch.change("Anna-iPhone", .canConnect, false)
        #expect(off.arguments == ["name": "Anna-iPhone", "enabled": false])
        let (question, outcome) = await home.perform(off)
        #expect(question == nil)
        #expect(outcome.result != nil)
        #expect(anna()?.isEnabled == false && anna()?.intranetAccess == true, "read back")

        let internetOnly = VPNClientSwitch.change("Anna-iPhone", .reachesHome, false)
        #expect(internetOnly.arguments == ["name": "Anna-iPhone", "intranet_access": false])
        #expect(internetOnly.key != off.key, "each switch shows its own progress")
        #expect(await home.changes.perform(internetOnly).result != nil)
        #expect(anna()?.isEnabled == false && anna()?.intranetAccess == false)
    }

    @Test("Deleting a VPN device asks first, and it's gone from the list")
    func deleteVPNClient() async throws {
        let home = try await ChangeTests.Household()
        await home.router.more.loadRemoteAccess()
        let (question, outcome) = await home.perform(DeleteVPNClientButton.change("Thomas-Laptop"))
        #expect(question?.text == "Delete “Thomas-Laptop”? Its configuration stops working.")
        #expect(question?.confirm == "Delete")
        #expect(question != nil && question?.warning == nil)
        #expect(outcome.result != nil)
        #expect(home.router.more.vpnClients.value?.map(\.alias) == ["Anna-iPhone"], "read back")
    }

    @Test("Adding a VPN device gives its configuration, with where it finds the router; it's on, and in the list")
    func addVPNDevice() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadRemoteAccess()
        let host = try #require(more.dynDNS.value?.first?.hostname)
        _ = await home.perform(VPNServerSwitch.change(false))

        let change = AddVPNDeviceSheet.change(name: "Lena-iPad", endpoint: host, reachesHome: false)
        #expect(change.arguments == ["name": "Lena-iPad", "endpoint": .string(host), "intranet_access": false])
        let (question, outcome) = await home.perform(change)
        #expect(question == nil)
        let configuration = try #require(outcome.result?.status?.stringValue)
        #expect(configuration.hasPrefix("[Interface]"))
        #expect(configuration.contains("PrivateKey = "))
        #expect(configuration.contains("Endpoint = \(host):51820"))
        let lena = more.vpnClients.value?.first { $0.alias == "Lena-iPad" }
        #expect(lena?.isEnabled == true && lena?.intranetAccess == false, "read back")
        #expect(more.vpnServer.value?.isEnabled == false, "adding doesn't turn the VPN on")

        // Without a host name: the public IP address, as the router reads it then.
        let ip = await home.changes.perform(AddVPNDeviceSheet.change(name: "Noah", endpoint: nil, reachesHome: true))
        #expect(ip.result?.status?.stringValue?.contains("Endpoint = 203.0.113.1:51820") == true)
    }

    @Test("A new VPN device's name: the rule, without red while it's still short; a name that's taken")
    func vpnNames() {
        let taken = ["Anna-iPhone", "Thomas-Laptop"]
        for name in ["", "L", "Le", "L_"] {
            #expect(VPNNameProblem.check(name, taken: taken) == .tooShort, "“\(name)”")
        }
        for name in ["Lena", "Lena-iPad_2", "abc", "A23456789012345x"] {
            #expect(VPNNameProblem.check(name, taken: taken) == nil, "“\(name)”")
        }
        for name in ["1abc", "-a", "Lena iPad", "Lenä", "A234567890123456x"] {
            #expect(VPNNameProblem.check(name, taken: taken) == .notAllowed, "“\(name)”")
        }
        #expect(VPNNameProblem.check("Anna-iPhone", taken: taken) == .taken)
    }

    @Test("Send to WireGuard: the configuration as a .conf file the WireGuard app opens, from memory")
    func wireGuardFile() async throws {
        let type = UTType.wireGuardConfiguration
        #expect(type.identifier == "com.wireguard.config.quick")
        #expect(type.conforms(to: .text))
        #expect(type.preferredFilenameExtension == "conf", "Netzli's Info.plist imports it")
        if #available(iOS 18.2, *) {
            let configuration = VPNConfiguration(name: "Lena-iPad", text: "[Interface]\nPrivateKey = x\n")
            #expect(try await configuration.exported(as: type) == Data("[Interface]\nPrivateKey = x\n".utf8))
        }
    }
}
