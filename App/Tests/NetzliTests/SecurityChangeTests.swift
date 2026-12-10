import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// Security's changes (07 › P4.2, 01 › Security (A)), with the demo's router: the firewall's mode, UPnP, port forwarding
/// and the DMZ, with Home's alerts; and the VPN's port, which the VPN and a rule don't share (01 › Remote access,
/// 08 › H23).
@MainActor
@Suite("Security's changes")
struct SecurityChangeTests {
    static let pi = "02:00:00:00:00:0E"
    static let nas = "02:00:00:00:00:14"

    @MainActor
    final class Finished {
        var value = false
    }

    /// Runs `flow`, answering each question it asks with `answers` in turn, and "no" once they're used up. Gives the
    /// questions.
    static func run(
        _ home: ChangeTests.Household, answering answers: [Bool], _ flow: @escaping @MainActor () async -> Void
    ) async -> [ChangeQuestion] {
        let changes = home.changes
        let finished = Finished()
        let task = Task { @MainActor in
            await flow()
            finished.value = true
        }
        var questions: [ChangeQuestion] = []
        var answers = answers
        while await ChangeTests.yield(until: { changes.question != nil || finished.value }),
            let question = changes.question
        {
            questions.append(question)
            changes.answer(answers.isEmpty ? false : answers.removeFirst())
        }
        await task.value
        return questions
    }

    static func rule(_ id: String, in more: MoreStore) -> PortForwardingRule? {
        more.portForwarding.value?.first { $0.id == id }
    }

    // MARK: - The firewall

    @Test("The firewall's mode: both levels, IPv4 first, without asking, and read back as one mode")
    func firewallMode() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadSecurity()
        #expect(more.firewallLevels.value?.mode == .strict)

        let before = await home.demo.requests.count
        let questions = await Self.run(home, answering: []) {
            await FirewallMode.standard.apply(changes: home.changes)
        }
        #expect(questions.isEmpty)
        let sets = await home.calls(since: before).filter { $0.contains(":set") }
        #expect(sets == ["Firewall:setFirewallLevel", "Firewall:setFirewallIPv6Level"])
        #expect(more.firewallLevels.value == FirewallLevels(level: "Medium", ipv6Level: "Medium"), "read back")
        #expect(more.firewallLevels.value?.mode == .standard)

        await FirewallMode.off.apply(changes: home.changes)
        #expect(more.firewallLevels.value == FirewallLevels(level: "Low", ipv6Level: "Off"))
        #expect(more.firewallLevels.value?.mode == .off && more.firewallLevels.value?.otherIPv4Mode == nil)
        #expect(home.changes.failure == nil)
    }

    @Test("UPnP off without asking; Home's alerts for UPnP and the DMZ only in Advanced mode")
    func upnp() async throws {
        let home = try await ChangeTests.Household()
        let router = home.router
        await router.more.loadHomeAlerts()
        #expect(router.alerts(advanced: true).contains { $0.kind == .upnp }, "the demo has UPnP on")
        #expect(!router.alerts(advanced: false).contains { $0.kind == .upnp || $0.kind == .dmz })
        #expect(!router.alerts(advanced: true).contains { $0.kind == .dmz }, "no DMZ")

        let (question, off) = await home.perform(UPnPSwitch.change(false))
        #expect(question == nil && off.result != nil)
        #expect(router.more.firewallStatus.value?.isUPnPEnabled == false, "read back")
        #expect(!router.alerts(advanced: true).contains { $0.kind == .upnp })
    }

    @Test("The DMZ: a device asks first, by its name, and Home warns of it; None doesn't ask")
    func dmz() async throws {
        let home = try await ChangeTests.Household()
        let router = home.router
        let more = router.more
        await more.loadSecurity()
        #expect(more.exposedHost == nil)
        let pi = try #require(router.devices.forwardingTargets.first { $0.device.mac == Self.pi })

        let (asked, cancelled) = await home.perform(DMZPicker.change(to: pi), confirm: false)
        #expect(
            asked?.text
                == "Expose “Raspberry Pi” to the internet? It then gets every connection from the internet that no rule forwards."
        )
        #expect(asked?.confirm == "Expose")
        guard case .cancelled = cancelled else {
            Issue.record("\(cancelled)")
            return
        }
        #expect(more.exposedHost == nil)

        let (_, set) = await home.perform(DMZPicker.change(to: pi))
        #expect(set.result != nil)
        #expect(more.exposedHost?.destinationIPAddress == "192.168.0.53", "read back")
        let alert = try #require(router.alerts(advanced: true).first { $0.kind == .dmz })
        #expect(alert.title == "“Raspberry Pi” is exposed to the internet" && alert.level == .attention)

        let (question, removed) = await home.perform(DMZPicker.change(to: nil))
        #expect(question == nil && removed.result != nil)
        #expect(more.exposedHost == nil)
        #expect(!router.alerts(advanced: true).contains { $0.kind == .dmz })
    }

    // MARK: - Port forwarding

    @Test("The devices for port forwarding and the DMZ: at home, with an IPv4 address, offline ones with a fixed IP")
    func forwardingTargets() async throws {
        let home = try await ChangeTests.Household()
        let devices = home.router.devices
        await devices.loadFixedAddresses()
        let targets = devices.forwardingTargets
        #expect(targets.count > 5)
        #expect(!targets.contains { $0.device.mac == "02:00:00:00:00:0F" }, "the visitor, on the guest Wi-Fi")
        #expect(targets.allSatisfy { IPv4Address($0.address) != nil })
        #expect(targets.allSatisfy { $0.device.isConnected || $0.isFixed })
        let connected = targets.prefix { $0.device.isConnected }
        #expect(targets.dropFirst(connected.count).allSatisfy { !$0.device.isConnected }, "connected ones first")
        let nas = try #require(targets.first { $0.device.mac == Self.nas })
        #expect(nas.address == "192.168.0.233" && nas.isFixed)
        #expect(devices.device(at: "192.168.0.233")?.mac == Self.nas)
        #expect(devices.device(at: "192.168.0.250") == nil)

        #expect(ForwardingDevicePicker.matching(targets, search: "raspberry").map(\.device.mac) == [Self.pi])
        #expect(ForwardingDevicePicker.matching(targets, search: "192.168.0.233").map(\.device.mac) == [Self.nas])
        #expect(ForwardingDevicePicker.matching(targets, search: "").count == targets.count)

        // Left out as on the router's web page: VPN devices and TV boxes.
        let vpn = DeviceSummary(
            json: ["Key": "76:70:6E:00:00:01", "Name": "wg", "IPAddress": "10.0.1.2", "Active": true])
        let tvBox = DeviceSummary(
            json: [
                "Key": "02:00:00:00:00:30", "Name": "TV", "DeviceType": "TV Box", "IPAddress": "192.168.0.40",
                "Active": true, "InterfaceName": "ETH2",
            ])
        #expect(!DevicesStore.takesForwarding(vpn) && !DevicesStore.takesForwarding(tvBox))
        #expect(DevicesStore.takesForwarding(nas.device))
    }

    @Test("A new rule's checks, as on the router's web page: its name, its ports, the router's own port, other rules")
    func ruleChecks() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadSecurity()
        let rules = try #require(more.portForwarding.value)
        var draft = PortForwardingDraft(mac: Self.pi)
        #expect(draft.nameProblem(among: rules, editing: nil) == nil, "no red while it's empty")
        #expect(draft.externalPorts(among: rules, except: nil) == nil)
        #expect(draft.values(among: rules, editing: nil, address: "192.168.0.53") == nil)
        draft.name = "ssh"
        #expect(draft.nameProblem(among: rules, editing: nil) == .taken)
        draft.name = "Grüezi"
        #expect(draft.nameProblem(among: rules, editing: nil) == .characters)
        draft.name = " minecraft "
        #expect(draft.nameProblem(among: rules, editing: nil) == nil)

        let problems: [(String, PortForwardingDraft.PortProblem)] = [
            ("abc", .notAPort), ("80-", .notAPort), ("0", .outOfRange), ("8010-8000", .backwards),
            ("7547", .reserved), ("7500-7600", .reserved),
        ]
        for (port, problem) in problems {
            draft.externalPort = port
            #expect(draft.externalPorts(among: rules, except: nil) == .failure(problem), "\(port)")
        }
        draft.externalPort = "443"
        #expect(draft.externalPorts(among: rules, except: nil) == .failure(.taken("swag https")), "TCP and UDP")
        draft.portProtocol = .udp
        #expect(draft.externalPorts(among: rules, except: nil) == .success(443...443), "swag https is TCP only")
        draft.externalPort = "21990-22010"
        #expect(draft.externalPorts(among: rules, except: nil) == .failure(.taken("syncthing")))
        draft.externalPort = "32400"
        draft.portProtocol = .tcp
        #expect(
            draft.externalPorts(among: rules, except: nil) == .failure(.taken("Plex Media Server")),
            "a port that a device opened itself")
        draft.externalPort = "29351"
        #expect(
            draft.externalPorts(among: rules, except: nil) == .failure(.taken("internal_toolkit")),
            "a rule of the router's own")
        let emby = try #require(Self.rule("webui_emby http", in: more))
        draft.externalPort = "54180"
        #expect(draft.externalPorts(among: rules, except: emby.id) == .success(54180...54180), "the rule changed")

        // The port on the device: the same, one port, or the same range.
        draft.externalPort = " 8000 - 8010 "
        draft.portProtocol = .both
        draft.internalPort = "8000-8005"
        #expect(draft.internalProblem(external: 8000...8010) == .range)
        #expect(draft.values(among: rules, editing: nil, address: "192.168.0.53") == nil)
        draft.internalPort = "8000-8010"
        let same = try #require(draft.values(among: rules, editing: nil, address: "192.168.0.53"))
        #expect(same.name == "minecraft" && same.externalPort == "8000-8010" && same.internalPort == nil)
        draft.internalPort = "9000"
        let one = try #require(draft.values(among: rules, editing: nil, address: "192.168.0.53"))
        #expect(one.internalPort == "9000", "a range to one port")
        #expect(draft.values(among: rules, editing: nil, address: nil) == nil, "no device")
    }

    @Test("Saving a rule: no question; changed in place by its name; its switch; Delete asks, naming port and device")
    func saveRule() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        let devices = home.router.devices
        await more.loadSecurity()
        var draft = PortForwardingDraft(mac: Self.pi)
        draft.name = "minecraft"
        draft.externalPort = "25565"
        draft.portProtocol = .tcp
        let address = try #require(devices.device(Self.pi).flatMap(devices.forwardingTarget)?.address)
        #expect(address == "192.168.0.53", "its fixed IP address")
        let values = try #require(draft.values(among: more.portForwarding.value ?? [], editing: nil, address: address))
        let before = await home.demo.requests.count
        let saving = await Self.run(home, answering: []) {
            #expect(await PortForwardingEditor.save(values, more: more, changes: home.changes))
        }
        #expect(saving.isEmpty)
        #expect(await home.calls(since: before).contains("Firewall:setPortForwarding"))
        let rule = try #require(Self.rule("webui_minecraft", in: more), "read back")
        #expect(rule.isEditable && rule.isEnabled && rule.portProtocol == .tcp && rule.externalPort == "25565")
        #expect(more.shownRules.contains(rule))
        #expect(Words.forwarding(rule, to: devices.deviceName(for: rule)) == "TCP 25565 → Raspberry Pi")

        var edit = PortForwardingDraft(rule, mac: Self.pi)
        let unchanged = try #require(
            edit.values(among: more.portForwarding.value ?? [], editing: rule, address: address))
        #expect(!unchanged.changes(rule), "nothing to save yet")
        edit.internalPort = "25566"
        let changed = try #require(edit.values(among: more.portForwarding.value ?? [], editing: rule, address: address))
        #expect(changed.changes(rule) && changed.name == "minecraft")
        _ = await Self.run(home, answering: []) {
            _ = await PortForwardingEditor.save(changed, more: more, changes: home.changes)
        }
        let after = try #require(Self.rule("webui_minecraft", in: more))
        #expect(after.internalPort == "25566")
        #expect(Words.forwarding(after, to: "Raspberry Pi") == "TCP 25565 → Raspberry Pi, port 25566")
        #expect(Words.forwarding(after, to: nil) == "TCP 25565 → port 25566")

        let switching = await Self.run(home, answering: []) {
            await PortForwardingSwitch.turn(after, on: false, more: more, changes: home.changes)
        }
        #expect(switching.isEmpty)
        #expect(Self.rule("webui_minecraft", in: more)?.isEnabled == false)

        let (question, deleted) = await home.perform(DeletePortForwardingButton.change(after, device: "Raspberry Pi"))
        #expect(question?.text == "Delete “minecraft”? Port 25565 is then no longer forwarded to “Raspberry Pi”.")
        #expect(question?.confirm == "Delete")
        #expect(deleted.result != nil)
        #expect(Self.rule("webui_minecraft", in: more) == nil)
        #expect(home.changes.failure == nil)
    }

    /// The changes the demo got since the `since`th, as (endpoint, the rule's `id`), without reads and commits.
    static func ruleChanges(_ home: ChangeTests.Household, since: Int) async -> [String] {
        await home.demo.requests.dropFirst(since).compactMap { request in
            guard case .call(let call) = request, !DemoRouter.isRead(call), call.endpoint != "Firewall:commit" else {
                return nil
            }
            return "\(call.endpoint) \(call.parameters["id"]?.stringValue ?? "")"
        }
    }

    @Test("A renamed rule is deleted, then made again with its new name and settings, as its name is in its ID")
    func renameRule() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadSecurity()
        let rules = try #require(more.portForwarding.value)
        let emby = try #require(Self.rule("webui_emby http", in: more))
        let address = try #require(emby.destinationIPAddress)
        var draft = PortForwardingDraft(emby, mac: Self.nas)
        #expect(draft.nameProblem(among: rules, editing: emby) == nil, "its own name")
        #expect(draft.values(among: rules, editing: emby, address: address).map { $0.changes(emby) } == false)
        draft.name = "ssh"
        #expect(draft.nameProblem(among: rules, editing: emby) == .taken)
        #expect(draft.values(among: rules, editing: emby, address: address) == nil)
        draft.name = " emby "
        #expect(draft.nameProblem(among: rules, editing: emby) == nil)
        let values = try #require(draft.values(among: rules, editing: emby, address: address))
        #expect(values.name == "emby" && values.renaming == emby && values.changes(emby))

        let before = await home.demo.requests.count
        let questions = await Self.run(home, answering: []) {
            #expect(await PortForwardingEditor.save(values, more: more, changes: home.changes))
        }
        #expect(questions.isEmpty)
        #expect(
            await Self.ruleChanges(home, since: before) == [
                "Firewall:deletePortForwarding webui_emby http", "Firewall:setPortForwarding emby",
            ])
        #expect(Self.rule("webui_emby http", in: more) == nil)
        let renamed = try #require(Self.rule("webui_emby", in: more), "read back")
        #expect(renamed.name == "emby" && renamed.isEditable)
        #expect(renamed.destinationIPAddress == emby.destinationIPAddress && renamed.externalPort == emby.externalPort)
        #expect(renamed.internalPort == emby.internalPort && renamed.portProtocol == emby.portProtocol)
        #expect(renamed.isEnabled == emby.isEnabled)
        #expect(home.changes.failure == nil)
    }

    @Test("A rule whose new name can't be saved is put back as it was")
    func renameRuleFails() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadSecurity()
        let rules = try #require(more.portForwarding.value)
        // Turned on, the rule would take the VPN's port while the VPN is on: setPortForwarding refuses it. (Save turns
        // the VPN off first.)
        let wireguard = try #require(Self.rule("webui_wireguard", in: more))
        #expect(more.vpnServer.value?.isEnabled == true && !wireguard.isEnabled)
        var draft = PortForwardingDraft(wireguard, mac: nil)
        draft.name = "vpn"
        draft.isEnabled = true
        let address = wireguard.destinationIPAddress
        let values = try #require(draft.values(among: rules, editing: wireguard, address: address))

        let before = await home.demo.requests.count
        let (question, outcome) = await home.perform(values.change)
        #expect(question == nil)
        guard case .failed(let failure) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(failure.message.contains("VPN"), "\(failure.message)")
        #expect(
            await Self.ruleChanges(home, since: before) == [
                "Firewall:deletePortForwarding webui_wireguard", "Firewall:setPortForwarding wireguard",
            ])
        await more.loadPortForwarding()
        #expect(Self.rule("webui_vpn", in: more) == nil)
        #expect(Self.rule("webui_wireguard", in: more) == wireguard, "as it was")
    }

    // MARK: - The VPN's port

    @Test("Turning on a rule for the VPN's port while the VPN is on asks to turn the VPN off first (08 › H23)")
    func ruleTakesVPNPort() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadSecurity()
        #expect(more.vpnServer.value?.isEnabled == true && more.vpnPort == 51820)
        let rule = try #require(Self.rule("webui_wireguard", in: more))
        #expect(!rule.isEnabled)
        #expect(more.takesVPNPort(rule.externalPorts, protocol: .udp))
        #expect(!more.takesVPNPort(rule.externalPorts, protocol: .tcp), "WireGuard uses UDP only")

        let no = await Self.run(home, answering: [false]) {
            await PortForwardingSwitch.turn(rule, on: true, more: more, changes: home.changes)
        }
        #expect(no.count == 1)
        #expect(more.vpnServer.value?.isEnabled == true && Self.rule(rule.id, in: more)?.isEnabled == false)

        let questions = await Self.run(home, answering: [true]) {
            await PortForwardingSwitch.turn(rule, on: true, more: more, changes: home.changes)
        }
        #expect(
            questions.map(\.text) == [
                "The router's VPN uses port 51820. Turn off the VPN and turn on this rule? VPN devices that are connected lose their connection."
            ])
        #expect(questions.first?.confirm == "Turn off VPN and turn on rule")
        #expect(questions.first?.warning == nil, "the demo's iPhone is on the home Wi-Fi")
        #expect(more.vpnServer.value?.isEnabled == false)
        #expect(Self.rule(rule.id, in: more)?.isEnabled == true)
        #expect(home.changes.failure == nil)
    }

    @Test("Saving a rule for the VPN's port while the VPN is on asks to turn the VPN off, warning a VPN user")
    func saveTakesVPNPort() async throws {
        let home = try await ChangeTests.Household(thisDevice: nil)
        let more = home.router.more
        await more.loadSecurity()
        let rule = try #require(Self.rule("webui_wireguard", in: more))
        var draft = PortForwardingDraft(rule, mac: Self.nas)
        draft.isEnabled = true
        let values = try #require(
            draft.values(among: more.portForwarding.value ?? [], editing: rule, address: "192.168.0.233"))
        let questions = await Self.run(home, answering: [true]) {
            #expect(await PortForwardingEditor.save(values, more: more, changes: home.changes))
        }
        #expect(
            questions.map(\.text) == [
                "The router's VPN uses port 51820. Turn off the VPN and save this rule? VPN devices that are connected lose their connection."
            ])
        #expect(questions.first?.confirm == "Turn off VPN and save")
        #expect(questions.first?.warning == ChangeCoordinator.thisIPhoneWarning, "it may be using the VPN")
        #expect(more.vpnServer.value?.isEnabled == false)
        #expect(Self.rule(rule.id, in: more)?.isEnabled == true)
    }

    @Test(
        "Turning the VPN on asks to turn off a rule for its port first; the rule is on again if the VPN doesn't come on"
    )
    func vpnTakesRulePort() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadSecurity()
        // As recorded: the VPN off, and the rule on.
        _ = await home.perform(VPNServerSwitch.change(false))
        let rule = try #require(Self.rule("webui_wireguard", in: more))
        _ = await home.changes.perform(PortForwardingSwitch.change([rule], on: true))
        #expect(more.vpnServer.value?.isEnabled == false)
        #expect(more.rulesTakingVPNPort.map(\.id) == [rule.id])
        let names = more.rulesTakingVPNPort.map(home.router.devices.deviceName(for:))
        #expect(names == ["NAS"])
        func turnOn() async {
            await VPNServerSwitch.turn(
                true, freeing: more.rulesTakingVPNPort, devices: names, port: more.vpnPort, changes: home.changes)
        }

        let no = await Self.run(home, answering: [false]) { await turnOn() }
        #expect(no.count == 1)
        #expect(more.vpnServer.value?.isEnabled == false && Self.rule(rule.id, in: more)?.isEnabled == true)

        // The VPN doesn't come on: the rule is turned on again.
        await home.connection.set(
            outage: .init(endpoint: "WireGuard/Server/default:_set", reachesRouter: false, answered: false, calls: 0))
        let failing = await Self.run(home, answering: [true]) { await turnOn() }
        #expect(failing.count == 1, "turning the rule on again doesn't ask")
        #expect(home.changes.failure != nil)
        #expect(more.vpnServer.value?.isEnabled == false)
        #expect(Self.rule(rule.id, in: more)?.isEnabled == true, "on again")
        await home.connection.set(outage: nil)
        home.changes.failure = nil

        let questions = await Self.run(home, answering: [true]) { await turnOn() }
        #expect(
            questions.map(\.text) == [
                "Port 51820 is forwarded to “NAS” (“wireguard”). Turn off this rule and turn on the VPN? Whatever uses the rule from outside, e.g. a VPN server of your own, stops working."
            ])
        #expect(questions.first?.confirm == "Turn off rule and turn on VPN")
        #expect(more.vpnServer.value?.isEnabled == true)
        #expect(Self.rule(rule.id, in: more)?.isEnabled == false)
        #expect(more.rulesTakingVPNPort.isEmpty)
        #expect(home.changes.failure == nil)

        // Without a rule in the way, it doesn't ask.
        _ = await home.perform(VPNServerSwitch.change(false))
        let free = await Self.run(home, answering: []) { await turnOn() }
        #expect(free.isEmpty && more.vpnServer.value?.isEnabled == true)
    }

    @Test("The questions for rules on the VPN's port: several rules, and a port that a device opened itself (08)")
    func vpnPortWords() {
        func rule(_ id: String, _ name: String, origin: String) -> PortForwardingRule {
            PortForwardingRule(
                id: id,
                json: [
                    "Description": .string(name), "Origin": .string(origin), "Enable": true, "Protocol": "17",
                    "ExternalPort": "51820", "InternalPort": "51820", "DestinationIPAddress": "192.168.0.22",
                ])
        }
        let web = rule("webui_wg", "wg", origin: "webui")
        let upnp = rule("upnp_51820", "Teredo", origin: "upnp")
        #expect(
            VPNPortClash.question([upnp], devices: ["Nintendo Switch"], port: 51820)
                == "Port 51820 is forwarded to “Nintendo Switch” (“Teredo”). Turn off this rule and turn on the VPN? Whatever uses the rule from outside, e.g. a VPN server of your own, stops working. The device opened the port itself (UPnP). While UPnP is on, it may open it again, and the VPN may then stop working."
        )
        #expect(
            VPNPortClash.question([web, upnp], devices: ["NAS", "Nintendo Switch"], port: 51820)
                == "Port 51820 is forwarded by 2 rules: “wg” to “NAS” and “Teredo” to “Nintendo Switch”. Turn off these rules and turn on the VPN? Whatever uses them from outside, e.g. a VPN server of your own, stops working. A device opened the port itself (UPnP). While UPnP is on, it may open it again, and the VPN may then stop working."
        )
        #expect(
            VPNPortClash.turnOffQuestion([web])
                == "Turn off “wg”? Whatever uses the rule from outside, e.g. a VPN server of your own, stops working.")
        #expect(
            VPNPortClash.turnOffQuestion([upnp])
                == "Turn off “Teredo”? Whatever uses the rule from outside, e.g. a VPN server of your own, stops working. The device opened the port itself (UPnP). While UPnP is on, it may open it again."
        )
        #expect(VPNServerSwitch.offForRule(port: 51820, saving: true, key: "k").cutsOff == .vpn)
        #expect(VPNServerSwitch.offForRule(port: 51820, saving: false, key: "k").key == "k")
    }
}
