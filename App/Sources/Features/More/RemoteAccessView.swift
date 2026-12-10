import InternetBoxKit
import SwiftUI

/// More › Remote access (01): the VPN server's switch, its devices and their connections, *Add a VPN device*, and the
/// DynDNS names.
struct RemoteAccessView: View {
    @Environment(MoreStore.self) private var more
    @Environment(\.isOffline) private var isOffline
    @State private var adds = false

    var body: some View {
        List {
            if !more.vpnServer.isHidden {
                Section {
                    LoadedRows(more.vpnServer, retry: { await more.loadRemoteAccess() }) {
                        VPNServerSwitch()
                        VPNPortClash()
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Use your home network from anywhere, and reach your devices at home.")
                        LearnMoreButton(.vpn)
                    }
                }
            }
            if !more.vpnClients.isHidden {
                Section("VPN devices") {
                    LoadedRows(more.vpnClients, retry: { await more.loadRemoteAccess() }) {
                        if let clients = more.vpnClients.value {
                            ForEach(clients) { client in
                                NavigationLink(value: Route.vpnClient(client.alias)) {
                                    VPNClientRow(client: client, status: more.vpnStatus[client.alias])
                                }
                                .swipeActions {
                                    DeleteVPNClientButton(name: client.alias, isSwipe: true)
                                }
                                .contextMenu {
                                    DeleteVPNClientButton(name: client.alias)
                                }
                            }
                            if clients.isEmpty {
                                Text("No VPN devices yet.")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            VPNClientRow(client: nil, status: nil)
                        }
                    }
                    if more.vpnClients.value != nil {
                        Button("Add a VPN device", systemImage: "plus") { adds = true }
                            .disabled(isOffline)
                            .accessibilityIdentifier("addVPNDevice")
                    }
                }
            }
            if let hosts = more.dynDNS.value, !hosts.isEmpty {
                Section {
                    ForEach(hosts, id: \.hostname) { host in
                        LabeledContent(host.hostname, value: host.isEnabled ? (host.service ?? "") : Words.onOff(false))
                    }
                    .loadState(more.dynDNS)
                } header: {
                    Text("Host names")
                } footer: {
                    Text("VPN devices find your router by this name, even when its public IP address changes.")
                }
            }
        }
        .overlay {
            if more.vpnServer.isHidden, more.vpnClients.isHidden {
                ContentUnavailableView(
                    "No VPN on this router", systemImage: "lock.shield",
                    description: Text("This router can't be reached when you're away from home."))
            }
        }
        .navigationTitle("Remote access")
        .refreshable { await more.loadRemoteAccess() }
        .task { await more.loadRemoteAccess() }
        .sheet(isPresented: $adds) {
            AddVPNDeviceSheet()
        }
    }
}

/// The VPN server's switch. Turning it off asks first, as the VPN devices lose their connection, with the *This
/// iPhone* warning when this iPhone isn't on the home network itself: it may be one of them (`CutOff.vpn`).
struct VPNServerSwitch: View {
    @Environment(MoreStore.self) private var more
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        let phase = changes.phase(of: Self.key)
        Toggle(
            isOn: Binding {
                asked ?? (more.vpnServer.value?.isEnabled ?? false)
            } set: { on in
                asked = on
                let rules = on ? more.rulesTakingVPNPort : []
                let port = more.vpnPort
                let names = rules.map(devices.deviceName(for:))
                Task {
                    await Self.turn(on, freeing: rules, devices: names, port: port, changes: changes)
                    asked = nil
                }
            }
        ) {
            ChangeLabel("VPN", phase: phase)
        }
        .disabled(phase != nil || isOffline || more.vpnServer.value == nil)
        .accessibilityIdentifier("vpnSwitch")
    }

    /// The switch's control, which shows the progress of the changes that turn the VPN on or off.
    static let key = "wireguard.set_server_enabled"

    /// Turns the VPN on or off. On, while port forwarding rules that are on forward its port, it asks to turn them off
    /// first, and turns them on again if the VPN doesn't come on (01 › Remote access, 08 › H23). `devices` has the
    /// name of each rule's device.
    static func turn(
        _ on: Bool, freeing rules: [PortForwardingRule], devices: [String], port: Int, changes: ChangeCoordinator
    ) async {
        guard on, !rules.isEmpty else {
            await changes.perform(change(on))
            return
        }
        let off = PortForwardingSwitch.change(
            rules, on: false, key: key, question: VPNPortClash.question(rules, devices: devices, port: port),
            confirm: rules.count == 1
                ? String(localized: "Turn off rule and turn on VPN")
                : String(localized: "Turn off rules and turn on VPN"))
        guard await changes.perform(off).result != nil else { return }
        guard await changes.perform(change(true)).result == nil else { return }
        await changes.perform(PortForwardingSwitch.change(rules, on: true, key: key))
    }

    /// `wireguard.set_server_enabled`.
    static func change(_ on: Bool) -> Change<RouterAnswer> {
        Change("wireguard.set_server_enabled", arguments: ["enable": .bool(on)], cutsOff: on ? .nothing : .vpn) {
            try await $0.wireguard.setServerEnabled(on)
        }
    }

    /// `wireguard.set_server_enabled` off, before a port forwarding rule that takes the VPN's port is saved or turned
    /// on, by the rule's control (01 › Security (A)): the router can't have both (08 › H23).
    static func offForRule(port: Int, saving: Bool, key: String) -> Change<RouterAnswer> {
        var change = change(false)
        change.key = key
        change.question =
            saving
            ? String(
                localized:
                    "The router's VPN uses port \(String(port)). Turn off the VPN and save this rule? VPN devices that are connected lose their connection."
            )
            : String(
                localized:
                    "The router's VPN uses port \(String(port)). Turn off the VPN and turn on this rule? VPN devices that are connected lose their connection."
            )
        change.confirm =
            saving ? String(localized: "Turn off VPN and save") : String(localized: "Turn off VPN and turn on rule")
        return change
    }
}

/// Port forwarding rules that forward the VPN's port while the VPN is on, e.g. from the router's web page: the VPN or
/// the rule may then stop working without a word (08 › H23). *Turn off rule* asks first (01 › Remote access).
struct VPNPortClash: View {
    @Environment(MoreStore.self) private var more
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    static let key = "vpnPortClash"

    var body: some View {
        let rules = more.vpnServer.value?.isEnabled == true ? more.rulesTakingVPNPort : []
        if !rules.isEmpty {
            let names = rules.map(devices.deviceName(for:))
            let port = String(more.vpnPort)
            Label {
                if rules.count == 1 {
                    Text(
                        "Port forwarding sends the VPN's port, \(port), to “\(names[0])” too (“\(rules[0].name)”). The VPN or the rule may stop working."
                    )
                } else {
                    Text(
                        "Port forwarding sends the VPN's port, \(port), to other devices too: \(Self.list(rules, devices: names)). The VPN or the rules may stop working."
                    )
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .accessibilityIdentifier("vpnPortClash")
            Button(rules.count == 1 ? "Turn off rule" : "Turn off rules") {
                Task {
                    await changes.perform(
                        PortForwardingSwitch.change(
                            rules, on: false, key: Self.key, question: Self.turnOffQuestion(rules),
                            confirm: String(localized: "Turn off")))
                }
            }
            .disabled(changes.isBusy(Self.key) || isOffline)
            .accessibilityIdentifier("turnOffClashingRules")
        }
    }

    /// "“WireGuard” to “Raspberry Pi” and “wg” to “NAS”".
    static func list(_ rules: [PortForwardingRule], devices: [String]) -> String {
        zip(rules, devices).map { String(localized: "“\($0.name)” to “\($1)”") }.formatted(.list(type: .and))
    }

    /// The question before the VPN is turned on, when rules have to be turned off first.
    static func question(_ rules: [PortForwardingRule], devices: [String], port: Int) -> String {
        let question =
            rules.count == 1
            ? String(
                localized:
                    "Port \(String(port)) is forwarded to “\(devices[0])” (“\(rules[0].name)”). Turn off this rule and turn on the VPN? Whatever uses the rule from outside, e.g. a VPN server of your own, stops working."
            )
            : String(
                localized:
                    "Port \(String(port)) is forwarded by \(rules.count) rules: \(list(rules, devices: devices)). Turn off these rules and turn on the VPN? Whatever uses them from outside, e.g. a VPN server of your own, stops working."
            )
        return [question, upnpNote(rules, vpnTurnsOn: true)].compactMap(\.self).joined(separator: " ")
    }

    /// The question before rules that take the VPN's port are turned off, while the VPN is on.
    static func turnOffQuestion(_ rules: [PortForwardingRule]) -> String {
        let names = rules.map { "“\($0.name)”" }.formatted(.list(type: .and))
        let question =
            rules.count == 1
            ? String(
                localized:
                    "Turn off \(names)? Whatever uses the rule from outside, e.g. a VPN server of your own, stops working."
            )
            : String(
                localized:
                    "Turn off \(names)? Whatever uses the rules from outside, e.g. a VPN server of your own, stops working."
            )
        return [question, upnpNote(rules, vpnTurnsOn: false)].compactMap(\.self).joined(separator: " ")
    }

    /// For a port that a device opened itself: it may open it again while UPnP is on (08).
    static func upnpNote(_ rules: [PortForwardingRule], vpnTurnsOn: Bool) -> String? {
        guard rules.contains(where: { $0.origin == .upnp }) else { return nil }
        if rules.count == 1 {
            return vpnTurnsOn
                ? String(
                    localized:
                        "The device opened the port itself (UPnP). While UPnP is on, it may open it again, and the VPN may then stop working."
                )
                : String(localized: "The device opened the port itself (UPnP). While UPnP is on, it may open it again.")
        }
        return vpnTurnsOn
            ? String(
                localized:
                    "A device opened the port itself (UPnP). While UPnP is on, it may open it again, and the VPN may then stop working."
            )
            : String(localized: "A device opened the port itself (UPnP). While UPnP is on, it may open it again.")
    }
}

/// A VPN device: its name, whether it's connected, and its data.
struct VPNClientRow: View {
    var client: WireGuardClient?
    var status: WireGuardClientStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(client?.alias ?? "Anna-iPhone")
                Spacer()
                if let client, !client.isEnabled {
                    Badge("Off", tint: .secondary)
                } else if status?.isConnected == true {
                    Badge("Connected", tint: .green)
                }
            }
            Group {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(Self.state(of: client, status: status, now: context.date))
                }
                if let status, let sent = status.sentBytes, let received = status.receivedBytes, sent + received > 0 {
                    // WireGuard counts as the router sees it: what it sent, the device downloaded.
                    Text("↓ \(Words.bytes(sent)) · ↑ \(Words.bytes(received))")
                        .accessibilityLabel("Downloaded \(Words.bytes(sent)), uploaded \(Words.bytes(received))")
                }
                if let client {
                    client.intranetAccess ? Text("Internet and devices at home") : Text("Internet only")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Connected for 3 hours", "Last connected 2 days ago" or "Never connected".
    static func state(of client: WireGuardClient?, status: WireGuardClientStatus?, now: Date) -> String {
        guard let status else { return client == nil ? "Connected for 3 hours" : String(localized: "Not connected") }
        if status.isConnected {
            guard let duration = status.connectionDuration else { return String(localized: "Connected") }
            return String(localized: "Connected for \(Words.duration(TimeInterval(duration)))")
        }
        guard let last = status.lastConnected else { return String(localized: "Never connected") }
        return String(localized: "Last connected \(Words.ago(last, now: now))")
    }
}

/// A VPN device's screen (01 › More, *Remote access*): its connection, whether it can connect and reach the devices at
/// home, *Show configuration* when this iPhone added it, and *Delete*.
struct VPNClientView: View {
    var name: String
    @Environment(MoreStore.self) private var more

    var body: some View {
        let client = more.vpnClients.value?.first { $0.alias == name }
        let status = more.vpnStatus[name]
        List {
            // Its shape while the list loads, or why it isn't there (01 › *When something's missing*).
            if client != nil || more.vpnClients.value == nil {
                Section {
                    LoadedRows(more.vpnClients, retry: { await more.loadRemoteAccess() }) {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            LabeledContent(
                                "Connection", value: VPNClientRow.state(of: client, status: status, now: context.date))
                        }
                        if let status, let sent = status.sentBytes, let received = status.receivedBytes,
                            sent + received > 0
                        {
                            LabeledContent("Downloaded", value: Words.bytes(sent))
                            LabeledContent("Uploaded", value: Words.bytes(received))
                        }
                    }
                }
            }
            if let client {
                Section {
                    VPNClientSwitch(client: client, setting: .canConnect)
                    VPNClientSwitch(client: client, setting: .reachesHome)
                } footer: {
                    Text("Without the devices at home, it uses only the internet, through your home.")
                }
                if more.vpnConfigurations.has(name) {
                    Section {
                        ShowVPNConfigurationButton(name: name)
                    } footer: {
                        Text("This iPhone kept it when it added the VPN device.")
                    }
                }
                Section {
                    DeleteVPNClientButton(name: name, isScreen: true)
                } footer: {
                    Text("Its configuration stops working.")
                }
            }
        }
        .overlay {
            if client == nil, more.vpnClients.value != nil {
                ContentUnavailableView(
                    "No VPN device named “\(name)”", systemImage: "lock.shield",
                    description: Text("It may have been deleted."))
            }
        }
        .navigationTitle(name)
        .refreshable { await more.loadRemoteAccess() }
        .task {
            if more.vpnClients.value == nil { await more.loadRemoteAccess() }
        }
    }
}

/// A VPN device's switch: whether it can connect, or whether it may reach the devices at home (`wireguard.set_client`).
struct VPNClientSwitch: View {
    enum Setting {
        case canConnect
        case reachesHome
    }

    var client: WireGuardClient
    var setting: Setting
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        let phase = changes.phase(of: Self.key(client.alias, setting))
        Toggle(
            isOn: Binding {
                asked ?? (setting == .canConnect ? client.isEnabled : client.intranetAccess)
            } set: { on in
                asked = on
                Task {
                    await changes.perform(Self.change(client.alias, setting, on))
                    asked = nil
                }
            }
        ) {
            switch setting {
            case .canConnect: ChangeLabel("Can connect", phase: phase)
            case .reachesHome: ChangeLabel("Can reach devices at home", phase: phase)
            }
        }
        .disabled(phase != nil || isOffline)
        .accessibilityIdentifier(setting == .canConnect ? "vpnClientOn" : "vpnClientReachesHome")
    }

    static func key(_ name: String, _ setting: Setting) -> String {
        "vpnClient:\(name):\(setting == .canConnect ? "on" : "home")"
    }

    /// `wireguard.set_client`, with only the setting that changes.
    static func change(_ name: String, _ setting: Setting, _ on: Bool) -> Change<RouterAnswer> {
        switch setting {
        case .canConnect:
            Change(
                "wireguard.set_client", arguments: ["name": .string(name), "enabled": .bool(on)],
                key: key(name, setting)
            ) { try await $0.wireguard.setClient(name: name, enabled: on) }
        case .reachesHome:
            Change(
                "wireguard.set_client", arguments: ["name": .string(name), "intranet_access": .bool(on)],
                key: key(name, setting)
            ) { try await $0.wireguard.setClient(name: name, intranetAccess: on) }
        }
    }
}

/// *Show configuration* on a VPN device's screen, when this iPhone kept it (07 › P3.8): after Face ID or the passcode,
/// as a sheet that closes in the background, like other secret screens.
struct ShowVPNConfigurationButton: View {
    var name: String
    @Environment(AppModel.self) private var app
    @Environment(MoreStore.self) private var more
    @State private var shown: VPNConfiguration?

    var body: some View {
        Button("Show configuration", systemImage: "qrcode") {
            Task {
                guard await app.secrets.unlock(reason: String(localized: "Show the VPN device's configuration")) else {
                    return
                }
                guard let text = more.vpnConfigurations.configuration(of: name) else {
                    // It's gone, so the button goes too.
                    more.vpnConfigurations.reload()
                    return
                }
                shown = VPNConfiguration(name: name, text: text)
            }
        }
        .accessibilityIdentifier("showVPNConfiguration")
        .sheet(item: $shown) { configuration in
            KeptVPNConfigurationSheet(configuration: configuration)
        }
    }
}

/// The configuration this iPhone kept, shown again.
private struct KeptVPNConfigurationSheet: View {
    var configuration: VPNConfiguration
    @Environment(MoreStore.self) private var more
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            VPNConfigurationView(
                configuration: configuration, note: .shownAgain, serverIsOff: more.vpnServer.value?.isEnabled == false
            ) { dismiss() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { dismiss() }
        }
    }
}

/// *Delete* for a VPN device, which asks first (01 › Safety): in its row's swipe actions and menu, and on its screen,
/// which then closes. The configuration this iPhone kept for it goes too.
struct DeleteVPNClientButton: View {
    var name: String
    var isScreen = false
    var isSwipe = false
    @Environment(MoreStore.self) private var more
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let phase = changes.phase(of: Self.change(name).key)
        // Not `.destructive` in swipe actions: the list would remove the row at once, before the change is asked about or
        // made, and iOS 27's list crashes when the data then changes (08, 2026-12-03).
        let button = Button(role: isSwipe ? nil : .destructive) {
            Task {
                guard await changes.perform(Self.change(name)).result != nil else { return }
                more.vpnConfigurations.delete(name)
                if isScreen { dismiss() }
            }
        } label: {
            if isScreen {
                ChangeLabel("Delete VPN device", phase: phase)
            } else {
                Label("Delete", systemImage: "trash")
            }
        }
        .disabled(phase != nil || isOffline)
        .tint(isSwipe ? .red : nil)
        if isScreen {
            button.accessibilityIdentifier("deleteVPNDevice")
        } else {
            button
        }
    }

    /// `wireguard.delete_client`.
    static func change(_ name: String) -> Change<RouterAnswer> {
        Change(
            "wireguard.delete_client", arguments: ["name": .string(name)], key: "deleteVPNClient:\(name)",
            question: String(localized: "Delete “\(name)”? Its configuration stops working."),
            confirm: String(localized: "Delete")
        ) { try await $0.wireguard.deleteClient(name: name) }
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            RemoteAccessView()
        }
    }
}

#Preview("VPN device") {
    DemoPreview {
        NavigationStack {
            VPNClientView(name: "Anna-iPhone")
        }
    }
}

#Preview("VPN device added on this iPhone") {
    DemoPreview {
        NavigationStack {
            VPNClientView(name: "Thomas-Laptop")
        }
    }
}
