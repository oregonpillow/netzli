import InternetBoxKit
import SwiftUI

/// More › Network (01): the router's address and the addresses it gives out, on the home and the guest network, and
/// the fixed IP addresses. Changing them is left out on purpose; deleting fixed addresses comes with P3.
struct NetworkView: View {
    @Environment(DevicesStore.self) private var devices
    @Environment(WiFiStore.self) private var wifi
    @Environment(MoreStore.self) private var more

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
            LeasesSection(title: "Fixed IP addresses", leases: devices.homeLeases)
            if !(devices.guestLeases.value ?? []).isEmpty {
                LeasesSection(title: "Fixed IP addresses on the guest network", leases: devices.guestLeases)
            }
        }
        .navigationTitle("Network")
        .refreshable { await more.loadNetwork() }
        .task { await more.loadNetwork() }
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

/// The fixed IP addresses of a network, by device.
private struct LeasesSection: View {
    var title: LocalizedStringKey
    var leases: Loaded<[StaticLease]>
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        if !leases.isHidden {
            Section {
                LoadedRows(leases, retry: { await devices.loadFixedAddresses() }) {
                    if let list = leases.value {
                        ForEach(list, id: \.mac) { lease in
                            NavigationLink(value: Route.device(lease.mac)) {
                                LabeledContent(
                                    devices.device(lease.mac).map(DeviceRow.name) ?? lease.mac, value: lease.ipAddress)
                            }
                            .contextMenu {
                                Button("Copy IP address", systemImage: "doc.on.doc") {
                                    Pasteboard.copy(lease.ipAddress)
                                }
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
                Text("A device with a fixed IP address always gets the same one.")
            }
        }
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
