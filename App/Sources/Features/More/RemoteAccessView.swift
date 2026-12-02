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
                    }
                } footer: {
                    Text("Use your home network from anywhere, and reach your devices at home.")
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
                                    DeleteVPNClientButton(name: client.alias)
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
                    description: Text("This router can't be reached from away from home."))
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
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        let phase = changes.phase(of: "wireguard.set_server_enabled")
        Toggle(
            isOn: Binding {
                asked ?? (more.vpnServer.value?.isEnabled ?? false)
            } set: { on in
                asked = on
                Task {
                    await changes.perform(Self.change(on))
                    asked = nil
                }
            }
        ) {
            ChangeLabel("VPN", phase: phase)
        }
        .disabled(phase != nil || isOffline || more.vpnServer.value == nil)
        .accessibilityIdentifier("vpnSwitch")
    }

    /// `wireguard.set_server_enabled`.
    static func change(_ on: Bool) -> Change<RouterAnswer> {
        Change("wireguard.set_server_enabled", arguments: ["enable": .bool(on)], cutsOff: on ? .nothing : .vpn) {
            try await $0.wireguard.setServerEnabled(on)
        }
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
    @Environment(MoreStore.self) private var more
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let phase = changes.phase(of: Self.change(name).key)
        let button = Button(role: .destructive) {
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
