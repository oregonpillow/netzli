import InternetBoxKit
import SwiftUI

/// A device's fixed IP address (01 › Devices, *Network*): *Always use the same IP address*, on the network the device
/// is on, or last was, home or guest. On: the sheet for the address (`dhcp.add_static_lease`); off: deletes it
/// (`dhcp.delete_static_lease`). One on the other network shows too.
///
/// pyinternetbox doesn't say whether the router replaces a device's fixed IP address with a new one, so another address
/// means turning it off and on again (08).
struct FixedAddressRows: View {
    var device: DeviceSummary
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the address is chosen or the router's answer is read back.
    @State private var asked: Bool?
    @State private var choosing = false

    var body: some View {
        if let mac = device.mac?.uppercased() {
            let pool = DevicesStore.pool(of: device)
            let leases = devices.leases(in: pool)
            if !leases.isHidden, leases.value != nil || leases.isPlaceholder {
                let lease = devices.fixedAddress(of: mac, in: pool)
                let phase = changes.phase(of: "fixedIP:\(mac)")
                Group {
                    Toggle(
                        isOn: Binding {
                            asked ?? (lease != nil)
                        } set: { on in
                            asked = on
                            if on {
                                choosing = true
                            } else {
                                Task {
                                    await changes.perform(Self.delete(mac: mac, pool: pool))
                                    asked = nil
                                }
                            }
                        }
                    ) {
                        ChangeLabel("Always use the same IP address", phase: phase)
                    }
                    .disabled(phase != nil || isOffline || leases.value == nil)
                    .accessibilityIdentifier("fixedIP")
                    .sheet(isPresented: $choosing, onDismiss: { asked = nil }) {
                        FixedAddressSheet(device: device, pool: pool)
                    }
                    if let lease {
                        CopyableRow(title: "Fixed IP address", value: lease.ipAddress)
                    }
                }
                .loadState(leases)
            }
            if let other = devices.fixedAddress(of: mac, in: pool == .guest ? .default : .guest) {
                CopyableRow(
                    title: pool == .guest ? "Fixed IP on the home network" : "Fixed IP on the guest network",
                    value: other.ipAddress)
            }
        }
    }

    /// `dhcp.delete_static_lease`, without asking: here, and in More › Network.
    static func delete(mac: String, pool: InternetBox.DHCP.Pool) -> Change<RouterAnswer> {
        Change(
            "dhcp.delete_static_lease", arguments: ["mac": .string(mac), "pool": .string(pool.rawValue)],
            key: "fixedIP:\(mac)"
        ) { try await $0.dhcp.deleteStaticLease(mac: mac, pool: pool) }
    }
}

/// The address for *Always use the same IP address* (01 › Devices): the device's current one to start with, or its
/// last one when it's offline. It's checked before it's sent: in the network's range, the home network's from
/// `nmc.lan_ip` or the guest network's, and not the router's or another device's (`FixedAddressProblem`).
struct FixedAddressSheet: View {
    var device: DeviceSummary
    var pool: InternetBox.DHCP.Pool
    @Environment(DevicesStore.self) private var devices
    @Environment(MoreStore.self) private var more
    @Environment(WiFiStore.self) private var wifi
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false

    init(device: DeviceSummary, pool: InternetBox.DHCP.Pool) {
        self.device = device
        self.pool = pool
        _text = State(initialValue: device.ip ?? "")
    }

    /// The network the address must be in; nil until the home network's is read.
    private var network: LocalNetwork? {
        pool == .guest ? (wifi.guest.value ?? GuestNetwork(json: [:])).network : more.lan.value?.network
    }

    private var problem: FixedAddressProblem? {
        guard let network else { return nil }
        return FixedAddressProblem.check(
            text, mac: device.mac ?? "", network: network, leases: devices.leases(in: pool).value ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("IP address", text: $text)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .monospacedDigit()
                        .accessibilityIdentifier("fixedAddress")
                } header: {
                    Text(DeviceRow.name(device))
                } footer: {
                    footer
                }
            }
            .navigationTitle("Fixed IP address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            saving = true
                            Task {
                                let saved = await save()
                                saving = false
                                if saved { dismiss() }
                            }
                        }
                        .disabled(network == nil || problem != nil)
                    }
                }
            }
        }
        .changeHost()
        .interactiveDismissDisabled(saving)
        .task {
            if pool == .default, more.lan.value == nil { await more.loadLAN() }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let network {
            switch problem {
            case nil:
                Text(
                    pool == .guest
                        ? "On the guest network, \(Words.network(network)). The device gets this address when it next connects."
                        : "On the home network, \(Words.network(network)). The device gets this address when it next connects."
                )
            case .notAnAddress?:
                Text(Words.fixedAddressProblem(.notAnAddress, network: network, isGuest: pool == .guest, name: name))
            case let problem?:
                Text(Words.fixedAddressProblem(problem, network: network, isGuest: pool == .guest, name: name))
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("fixedAddressProblem")
            }
        } else if more.lan.didFail || more.lan.isHidden {
            Text("Netzli can't check the address: it couldn't read the home network's range.")
        } else {
            ProgressView()
        }
    }

    private func name(of mac: String) -> String? {
        devices.device(mac).map(DeviceRow.name)
    }

    private func save() async -> Bool {
        guard let mac = device.mac?.uppercased(),
            let address = IPv4Address(text.trimmingCharacters(in: .whitespaces))
        else { return false }
        let ip = address.description
        let pool = pool
        let change = Change(
            "dhcp.add_static_lease",
            arguments: ["mac": .string(mac), "ip": .string(ip), "pool": .string(pool.rawValue)],
            key: "fixedIP:\(mac)"
        ) { try await $0.dhcp.addStaticLease(mac: mac, ip: ip, pool: pool) }
        return await changes.perform(change).result != nil
    }
}

#Preview {
    DemoPreview {
        FixedAddressSheet(
            device: DeviceSummary(
                json: ["Key": "02:00:00:00:00:0E", "Name": "Raspberry Pi", "IPAddress": "192.168.0.23", "Active": true]
            ),
            pool: .default)
    }
}
