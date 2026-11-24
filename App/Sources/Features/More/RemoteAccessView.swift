import InternetBoxKit
import SwiftUI

/// More › Remote access (01): the VPN server, its devices and their connections, and the DynDNS names. Adding and
/// changing them come with P3.
struct RemoteAccessView: View {
    @Environment(MoreStore.self) private var more

    var body: some View {
        List {
            if !more.vpnServer.isHidden {
                Section {
                    LoadedRows(more.vpnServer, retry: { await more.loadRemoteAccess() }) {
                        LabeledContent("VPN", value: Words.onOff(more.vpnServer.value?.isEnabled ?? false))
                            .accessibilityIdentifier("vpnState")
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
                                VPNClientRow(client: client, status: more.vpnStatus[client.alias])
                            }
                            if clients.isEmpty {
                                Text("No VPN devices yet.")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            VPNClientRow(client: nil, status: nil)
                        }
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
    }
}

/// A VPN device: its name, whether it's connected, and its data.
private struct VPNClientRow: View {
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
                    Text(state(now: context.date))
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

    private func state(now: Date) -> String {
        guard let status else { return client == nil ? "Connected for 3 hours" : String(localized: "Not connected") }
        if status.isConnected {
            guard let duration = status.connectionDuration else { return String(localized: "Connected") }
            return String(localized: "Connected for \(Words.duration(TimeInterval(duration)))")
        }
        guard let last = status.lastConnected else { return String(localized: "Never connected") }
        return String(localized: "Last connected \(Words.ago(last, now: now))")
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            RemoteAccessView()
        }
    }
}
