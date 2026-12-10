import InternetBoxKit
import SwiftUI

/// More › Network (01): the router's address and the addresses it gives out, on the home and the guest network, and
/// the fixed IP addresses, which can be deleted here; in Advanced mode, the DNS servers for devices. Changing the rest is
/// left out on purpose.
struct NetworkView: View {
    @Environment(DevicesStore.self) private var devices
    @Environment(WiFiStore.self) private var wifi
    @Environment(MoreStore.self) private var more
    @Environment(\.advancedMode) private var advancedMode
    @State private var dnsEditor: DNSServersEditor.Target?

    var body: some View {
        List {
            Section {
                LoadedRows(more.lan, retry: { await more.loadNetwork() }) {
                    AddressRows(
                        address: more.lan.value?.address, network: more.lan.value?.network,
                        first: more.lan.value?.dhcpMinAddress, last: more.lan.value?.dhcpMaxAddress,
                        placeholder: more.lan.value == nil)
                }
            } header: {
                Text("Home network")
            }
            if let guest = wifi.guest.value {
                Section("Guest network") {
                    AddressRows(
                        address: guest.address, network: guest.network, first: guest.dhcpMinAddress,
                        last: guest.dhcpMaxAddress, placeholder: false)
                }
                .loadState(wifi.guest)
            }
            DeviceDNSSection { dnsEditor = $0 }
                .advanced()
            LeasesSection(title: "Fixed IP addresses", leases: devices.homeLeases, pool: .default)
            if !(devices.guestLeases.value ?? []).isEmpty {
                LeasesSection(
                    title: "Fixed IP addresses on the guest network", leases: devices.guestLeases, pool: .guest)
            }
        }
        .navigationTitle("Network")
        .refreshable {
            await more.loadNetwork()
            if advancedMode { await more.loadDeviceDNS() }
        }
        .task { await more.loadNetwork() }
        .task(id: advancedMode) {
            if advancedMode { await more.loadDeviceDNS() }
        }
        .sheet(item: $dnsEditor) { DNSServersEditor(target: $0) }
    }
}

/// (A) The DNS servers the router gives devices, for IPv4 and IPv6: *The router*, or their addresses, which the menu
/// copies. A row opens the editor.
private struct DeviceDNSSection: View {
    var edit: (DNSServersEditor.Target) -> Void
    @Environment(MoreStore.self) private var more
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        if !more.deviceDNS.isHidden || !more.deviceDNSIPv6.isHidden {
            Section {
                ForEach(InternetBox.DNS.Version.allCases, id: \.self) { version in
                    let loaded = more.deviceDNS(version)
                    LoadedRows(loaded, retry: { await more.loadDeviceDNS() }) {
                        let servers = loaded.value ?? []
                        let phase = changes.phase(of: DNSServersEditor.key(version))
                        OpeningRow {
                            edit(DNSServersEditor.Target(version: version, servers: servers))
                        } label: {
                            LabeledContent {
                                Group {
                                    if servers.isEmpty {
                                        Text("The router")
                                    } else {
                                        Text(verbatim: servers.joined(separator: "\n"))
                                    }
                                }
                                .multilineTextAlignment(.trailing)
                            } label: {
                                ChangeLabel(verbatim: version == .ipv4 ? "IPv4" : "IPv6", phase: phase)
                            }
                        }
                        .disabled(phase != nil || isOffline || loaded.value == nil)
                        .contextMenu {
                            if !servers.isEmpty {
                                Button("Copy IP addresses", systemImage: "doc.on.doc") {
                                    Pasteboard.copy(servers.joined(separator: "\n"))
                                }
                            }
                        }
                        .accessibilityIdentifier("dns-ipv\(version.rawValue)")
                    }
                }
            } header: {
                Text("DNS servers for devices")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        "If these servers don't answer, devices can't open websites. Devices use the new servers when they next reconnect."
                    )
                    LearnMoreButton(.dnsServers)
                }
            }
        }
    }
}

private struct AddressRows: View {
    var address: String?
    var network: LocalNetwork?
    var first: String?
    var last: String?
    var placeholder: Bool

    var body: some View {
        if let address {
            CopyableRow(title: "Router's address", value: address)
        } else if placeholder {
            LabeledContent("Router's address", value: "192.168.1.1")
        }
        if let network {
            CopyableRow(title: "Network", value: "\(network.networkAddress)/\(network.prefixLength)")
        }
        if let first, let last, !first.isEmpty, !last.isEmpty {
            CopyableRow(title: "Addresses for devices", value: "\(first) – \(last)")
        } else if placeholder {
            LabeledContent("Addresses for devices", value: "192.168.1.10 – 192.168.1.200")
        }
    }
}

/// The fixed IP addresses of a network, by device. A swipe or the menu deletes one, without asking, like the device's
/// switch (`FixedAddressRows`).
private struct LeasesSection: View {
    var title: LocalizedStringKey
    var leases: Loaded<[StaticLease]>
    var pool: InternetBox.DHCP.Pool
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        if !leases.isHidden {
            Section {
                LoadedRows(leases, retry: { await devices.loadFixedAddresses() }) {
                    if let list = leases.value {
                        ForEach(list, id: \.mac) { lease in
                            let phase = changes.phase(of: FixedAddressRows.delete(mac: lease.mac, pool: pool).key)
                            NavigationLink(value: Route.device(lease.mac)) {
                                LabeledContent {
                                    Text(verbatim: lease.ipAddress)
                                } label: {
                                    ChangeLabel(
                                        verbatim: devices.device(lease.mac).map(DeviceRow.name) ?? lease.mac,
                                        phase: phase)
                                }
                            }
                            .swipeActions {
                                if phase == nil, !isOffline {
                                    // Not `.destructive` in swipe actions: the list would remove the row at once, before the change is asked about or
                                    // made, and iOS 27's list crashes when the data then changes (08, 2026-12-03).
                                    Button("Delete") { delete(lease) }
                                        .tint(.red)
                                }
                            }
                            .contextMenu {
                                Button("Copy IP address", systemImage: "doc.on.doc") {
                                    Pasteboard.copy(lease.ipAddress)
                                }
                                Button("Delete", systemImage: "trash", role: .destructive) { delete(lease) }
                                    .disabled(phase != nil || isOffline)
                            }
                        }
                        if list.isEmpty {
                            Text("No device has a fixed IP address.")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        LabeledContent {
                            Text(verbatim: "192.168.1.20")
                        } label: {
                            Text(verbatim: "Device name")
                        }
                    }
                }
            } header: {
                Text(title)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("A device with a fixed IP address always gets the same one.")
                    LearnMoreButton(.fixedIPAddress)
                }
            }
        }
    }

    private func delete(_ lease: StaticLease) {
        Task { await changes.perform(FixedAddressRows.delete(mac: lease.mac, pool: pool)) }
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            NetworkView()
                .withRoutes()
        }
    }
}

#Preview("Advanced") {
    DemoPreview(advanced: true) {
        NavigationStack {
            NetworkView()
                .withRoutes()
        }
    }
}
