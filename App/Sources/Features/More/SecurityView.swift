import InternetBoxKit
import SwiftUI

/// (A) More › Security (01 › Security (A)): the firewall's mode, UPnP, port forwarding and the DMZ.
struct SecurityView: View {
    /// What the screen opens in a sheet.
    enum Sheet: Identifiable {
        case rule(PortForwardingEditor.Target)
        case dmz

        var id: String {
            switch self {
            case .rule(let target): "rule-\(target.id)"
            case .dmz: "dmz"
            }
        }
    }

    @Environment(MoreStore.self) private var more
    @State private var sheet: Sheet?

    var body: some View {
        List {
            FirewallModeSection()
            UPnPSection()
            PortForwardingSection { sheet = .rule($0) }
            DMZSection { sheet = .dmz }
        }
        .navigationTitle("Security")
        .refreshable { await more.loadSecurity() }
        .task { await more.loadSecurity() }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .rule(let target): PortForwardingEditor(target: target)
            case .dmz: DMZPicker()
            }
        }
    }
}

/// The firewall's mode: *Off*, *Standard* or *Strict*, as on the router's web page, which sets the IPv4 and the IPv6
/// level together (03). *Custom* shows, but isn't offered: custom rules are left out (05). Choosing a mode doesn't ask.
private struct FirewallModeSection: View {
    @Environment(MoreStore.self) private var more
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// The mode chosen, until the router's answer is read back.
    @State private var asked: FirewallMode?

    var body: some View {
        if !more.firewallLevels.isHidden {
            let levels = more.firewallLevels.value
            Section {
                LoadedRows(more.firewallLevels, retry: { await more.loadFirewallLevels() }) {
                    let phase = changes.phase(of: FirewallMode.changeKey)
                    let chosen = asked ?? levels?.mode
                    ForEach(FirewallMode.allCases, id: \.self) { mode in
                        Button {
                            choose(mode)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    ChangeLabel(verbatim: Words.firewallMode(mode), phase: asked == mode ? phase : nil)
                                    Text(Words.firewallModeNote(mode))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                CheckMark(isOn: chosen == mode)
                            }
                            .contentShape(.rect)
                        }
                        .foregroundStyle(.primary)
                        .disabled(phase != nil || isOffline || levels == nil)
                        .accessibilityAddTraits(chosen == mode ? .isSelected : [])
                        .accessibilityIdentifier("firewall-\(mode.rawValue)")
                    }
                    if levels != nil, levels?.mode == nil, asked == nil {
                        HStack {
                            Text("Custom (set on the router's web page)")
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            CheckMark(isOn: true)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isSelected)
                        .accessibilityIdentifier("firewall-custom")
                    }
                }
            } header: {
                Text("Firewall")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let levels, levels.mode == nil {
                        Text("Choosing a mode turns the custom rules off. The router keeps them.")
                    } else if let other = levels?.otherIPv4Mode {
                        Text(
                            "IPv4 is set to \(Words.firewallMode(other)). Choosing a mode sets IPv4 and IPv6 alike, as the router's web page does."
                        )
                    }
                    Text(
                        "Over IPv4, the internet reaches your devices only through port forwarding or the DMZ, whatever the mode."
                    )
                    LearnMoreButton(.firewall)
                }
            }
        }
    }

    private func choose(_ mode: FirewallMode) {
        guard let levels = more.firewallLevels.value, mode != levels.mode || levels.otherIPv4Mode != nil else { return }
        asked = mode
        Task {
            await mode.apply(changes: changes)
            asked = nil
        }
    }
}

extension FirewallMode {
    /// The firewall mode's control: both changes show their progress on it.
    static let changeKey = "firewallMode"

    /// Sets both levels, IPv4 first, as the router's web page does; IPv6 only once IPv4 worked.
    func apply(changes: ChangeCoordinator) async {
        guard await changes.perform(change(ipv6: false)).result != nil else { return }
        await changes.perform(change(ipv6: true))
    }

    /// `firewall.set_level`, or `firewall.set_ipv6_level`, to this mode's level.
    func change(ipv6: Bool) -> Change<RouterAnswer> {
        let level = ipv6Level
        guard ipv6 else {
            let level = self.level
            return Change("firewall.set_level", arguments: ["level": .string(level.rawValue)], key: Self.changeKey) {
                try await $0.firewall.setLevel(level)
            }
        }
        return Change("firewall.set_ipv6_level", arguments: ["level": .string(level.rawValue)], key: Self.changeKey) {
            try await $0.firewall.setIPv6Level(level)
        }
    }
}

/// UPnP on or off: devices such as game consoles open ports by themselves while it's on.
private struct UPnPSection: View {
    @Environment(MoreStore.self) private var more

    var body: some View {
        if !more.firewallStatus.isHidden {
            Section {
                LoadedRows(more.firewallStatus, retry: { await more.loadFirewallStatus() }) {
                    UPnPSwitch()
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Lets devices such as game consoles open ports by themselves.")
                    LearnMoreButton(.upnp)
                }
            }
        }
    }
}

struct UPnPSwitch: View {
    @Environment(MoreStore.self) private var more
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        let phase = changes.phase(of: "firewall.set_upnp_enabled")
        Toggle(
            isOn: Binding {
                asked ?? (more.firewallStatus.value?.isUPnPEnabled ?? false)
            } set: { on in
                asked = on
                Task {
                    await changes.perform(Self.change(on))
                    asked = nil
                }
            }
        ) {
            ChangeLabel("UPnP", phase: phase)
        }
        .disabled(phase != nil || isOffline || more.firewallStatus.value == nil)
        .accessibilityIdentifier("upnpSwitch")
    }

    /// `firewall.set_upnp_enabled`, without asking.
    static func change(_ on: Bool) -> Change<RouterAnswer> {
        Change("firewall.set_upnp_enabled", arguments: ["enable": .bool(on)]) {
            try await $0.firewall.setUPnPEnabled(on)
        }
    }
}

/// The port forwarding rules that the router's web page shows, and *Add a rule*.
private struct PortForwardingSection: View {
    var edit: (PortForwardingEditor.Target) -> Void
    @Environment(MoreStore.self) private var more
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        if !more.portForwarding.isHidden {
            let rules = more.shownRules
            Section {
                LoadedRows(more.portForwarding, retry: { await more.loadPortForwarding() }) {
                    if more.portForwarding.value == nil {
                        PortForwardingRow.placeholder
                    }
                    ForEach(rules) { rule in
                        PortForwardingRow(rule: rule, edit: edit)
                    }
                    if rules.isEmpty, more.portForwarding.value != nil {
                        Text("No port forwarding rules yet.")
                            .foregroundStyle(.secondary)
                    }
                }
                Button("Add a rule", systemImage: "plus") { edit(.new(mac: nil)) }
                    .disabled(isOffline || more.portForwarding.value == nil)
                    .accessibilityIdentifier("addRule")
            } header: {
                Text("Port forwarding")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if rules.contains(where: { $0.origin == .webUI && !$0.isEditable }) {
                        Text(
                            "Sends connections from the internet to a device at home, e.g. to a game server. Some rules can be changed only on the router's web page."
                        )
                    } else {
                        Text("Sends connections from the internet to a device at home, e.g. to a game server.")
                    }
                    LearnMoreButton(.portForwarding)
                }
            }
        }
    }
}

/// A port forwarding rule: its name, what it forwards to which device, and its switch. Tapping one that the app can
/// change opens the editor, as does *Rename* in its menu. One made on the router's web page or by an app is deleted with
/// a swipe or its menu; ports that devices opened themselves with UPnP have only the switch, as on the web page.
struct PortForwardingRow: View {
    var rule: PortForwardingRule
    /// Whether it names the device: not on the device's own screen.
    var showsDevice = true
    var edit: (PortForwardingEditor.Target) -> Void
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    /// Its shape while the rules load.
    static var placeholder: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "minecraft")
            Text(verbatim: "TCP 25565 → Raspberry Pi")
                .font(.subheadline)
        }
    }

    var body: some View {
        let device = rule.destinationIPAddress.flatMap(devices.device(at:))
        let name = device.map(DeviceRow.name) ?? rule.destinationIPAddress ?? "–"
        let phase = changes.phase(of: PortForwardingSwitch.key(rule.id))
        HStack(spacing: 12) {
            if rule.isEditable {
                Button {
                    edit(.rule(rule, mac: device?.mac))
                } label: {
                    label(device: showsDevice ? name : nil, phase: phase)
                }
                .buttonStyle(.plain)
                .disabled(phase != nil || isOffline)
                .accessibilityHint("Changes it")
                .accessibilityIdentifier("rule-\(rule.name)")
            } else {
                label(device: showsDevice ? name : nil, phase: phase)
                    .accessibilityElement(children: .combine)
            }
            PortForwardingSwitch(rule: rule)
        }
        .swipeActions {
            if rule.origin == .webUI {
                DeletePortForwardingButton(rule: rule, device: name, isSwipe: true)
            }
        }
        .contextMenu {
            if rule.isEditable {
                Button("Rename", systemImage: "pencil") {
                    edit(.rule(rule, mac: device?.mac, renaming: true))
                }
                .disabled(phase != nil || isOffline)
            }
            if rule.origin == .webUI {
                DeletePortForwardingButton(rule: rule, device: name)
            }
        }
    }

    private func label(device: String?, phase: ChangeCoordinator.Phase?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ChangeLabel(verbatim: rule.name, phase: phase)
            Group {
                Text(Words.forwarding(rule, to: device))
                if rule.origin == .upnp {
                    Text("Opened by the device itself (UPnP)")
                }
                if let prefix = rule.sourcePrefix {
                    Text("Only from \(prefix)")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

/// A rule's switch (`firewall.enable_port_forwarding`), which keeps the rest of the rule. Turning on one that would
/// take the VPN's port while the VPN is on asks to turn the VPN off first (01 › Security (A), 08 › H23).
struct PortForwardingSwitch: View {
    var rule: PortForwardingRule
    @Environment(MoreStore.self) private var more
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        Toggle(
            isOn: Binding {
                asked ?? rule.isEnabled
            } set: { on in
                asked = on
                Task {
                    await Self.turn(rule, on: on, more: more, changes: changes)
                    asked = nil
                }
            }
        ) {
            Text(verbatim: rule.name)
        }
        .labelsHidden()
        .disabled(changes.isBusy(Self.key(rule.id)) || isOffline)
        .accessibilityIdentifier("ruleSwitch-\(rule.name)")
    }

    /// A rule's control, by its ID: its switch, its row and the editor show the progress of its changes.
    nonisolated static func key(_ id: String) -> String { "portForwarding:\(id)" }

    /// Turns a rule on or off. On, when it would take the VPN's port while the VPN is on, it asks to turn the VPN off
    /// first, as the router can't have both.
    static func turn(_ rule: PortForwardingRule, on: Bool, more: MoreStore, changes: ChangeCoordinator) async {
        let change = change([rule], on: on)
        if on, let portProtocol = rule.portProtocol, more.takesVPNPort(rule.externalPorts, protocol: portProtocol) {
            let off = VPNServerSwitch.offForRule(port: more.vpnPort, saving: false, key: change.key)
            guard await changes.perform(off).result != nil else { return }
        }
        await changes.perform(change)
    }

    /// `firewall.enable_port_forwarding` for each rule, by its ID. One question for them all, if there's one.
    static func change(
        _ rules: [PortForwardingRule], on: Bool, key: String? = nil, question: String? = nil, confirm: String? = nil
    ) -> Change<Void> {
        let ids = rules.map(\.id)
        return Change(
            "firewall.enable_port_forwarding",
            arguments: [
                "name": ids.count == 1 ? .string(ids[0]) : .array(ids.map(JSONValue.string)), "enable": .bool(on),
            ],
            key: key ?? ids.first.map(Self.key), question: question, confirm: confirm
        ) { box in
            for id in ids {
                try await box.firewall.enablePortForwarding(name: id, enable: on)
            }
        }
    }
}

/// *Delete* for a rule made on the router's web page or by an app (`firewall.delete_port_forwarding`): it can't be
/// undone, so it asks first, naming the port and the device (01 › Safety).
struct DeletePortForwardingButton: View {
    var rule: PortForwardingRule
    /// The device's name, or the rule's address.
    var device: String
    var isSwipe = false
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        // Not `.destructive` in swipe actions: the list would remove the row at once, before the change is asked about or
        // made, and iOS 27's list crashes when the data then changes (08, 2026-12-03).
        Button(role: isSwipe ? nil : .destructive) {
            Task { await changes.perform(Self.change(rule, device: device)) }
        } label: {
            Label("Delete", systemImage: "trash")
        }
        .disabled(changes.isBusy(PortForwardingSwitch.key(rule.id)) || isOffline)
        .tint(isSwipe ? .red : nil)
    }

    /// By the rule's ID, which also deletes rules whose name isn't their ID (03).
    static func change(_ rule: PortForwardingRule, device: String) -> Change<RouterAnswer> {
        let ports = rule.externalPort ?? "–"
        let question =
            (rule.externalPorts?.count ?? 1) > 1
            ? String(localized: "Delete “\(rule.name)”? Ports \(ports) are then no longer forwarded to “\(device)”.")
            : String(localized: "Delete “\(rule.name)”? Port \(ports) is then no longer forwarded to “\(device)”.")
        return Change(
            "firewall.delete_port_forwarding", arguments: ["name": .string(rule.id)],
            key: PortForwardingSwitch.key(rule.id), question: question, confirm: String(localized: "Delete")
        ) { try await $0.firewall.deletePortForwarding(name: rule.id) }
    }
}

/// The DMZ: the device that gets every connection from the internet that no rule forwards, which the picker sets.
/// A note when it has no fixed IP address, as its connections may then go to another device.
private struct DMZSection: View {
    var choose: () -> Void
    @Environment(MoreStore.self) private var more
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        if !more.dmz.isHidden {
            let address = more.exposedHost?.destinationIPAddress
            let device = address.flatMap(devices.device(at:))
            let phase = changes.phase(of: DMZPicker.key)
            Section {
                LoadedRows(more.dmz, retry: { await more.loadDMZ() }) {
                    OpeningRow {
                        choose()
                    } label: {
                        LabeledContent {
                            Text(device.map(DeviceRow.name) ?? address ?? String(localized: "None"))
                        } label: {
                            ChangeLabel("Exposed device", phase: phase)
                        }
                    }
                    .disabled(phase != nil || isOffline || more.dmz.value == nil)
                    .accessibilityIdentifier("dmzDevice")
                    if let device, let mac = device.mac, devices.homeLeases.value != nil,
                        devices.fixedAddress(of: mac, in: .default) == nil
                    {
                        Label {
                            Text(
                                "“\(DeviceRow.name(device))” has no fixed IP address. If its address changes, another device may get its connections."
                            )
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                        .font(.subheadline)
                        .accessibilityIdentifier("dmzNoFixedIP")
                    }
                }
            } header: {
                Text("DMZ")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        "One device can get every connection from the internet that no rule forwards. Choose only a device that's safe to reach from anywhere."
                    )
                    LearnMoreButton(.dmz)
                }
            }
        }
    }
}

/// The DMZ's device: *None*, or a device from the list. Choosing a device asks first, as it's then exposed to the
/// internet; *None* doesn't.
struct DMZPicker: View {
    static let key = "dmz"

    @Environment(MoreStore.self) private var more
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let address = more.exposedHost?.destinationIPAddress
        let busy = changes.isBusy(Self.key)
        NavigationStack {
            ForwardingDevicePicker(
                chosen: address.flatMap(devices.device(at:))?.mac, none: more.exposedHost == nil
            ) { target in
                guard target?.address != address else {
                    dismiss()
                    return
                }
                Task {
                    if await changes.perform(Self.change(to: target)).result != nil { dismiss() }
                }
            }
            .disabled(busy)
            .navigationTitle("Exposed device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(busy)
                }
                if busy {
                    ToolbarItem(placement: .confirmationAction) {
                        ProgressView()
                    }
                }
            }
        }
        .changeHost()
        .interactiveDismissDisabled(busy)
    }

    /// `firewall.set_dmz` for a device, which asks first; `firewall.delete_dmz` for none, which doesn't.
    static func change(to target: ForwardingTarget?) -> Change<RouterAnswer> {
        guard let target else {
            return Change("firewall.delete_dmz", key: key) { try await $0.firewall.deleteDMZ() }
        }
        let address = target.address
        return Change(
            "firewall.set_dmz", arguments: ["destination_ip": .string(address)], key: key,
            question: String(
                localized:
                    "Expose “\(DeviceRow.name(target.device))” to the internet? It then gets every connection from the internet that no rule forwards."
            ),
            confirm: String(localized: "Expose")
        ) { try await $0.firewall.setDMZ(destinationIP: address) }
    }
}

#Preview {
    DemoPreview(advanced: true) {
        NavigationStack {
            SecurityView()
        }
    }
}

#Preview("Exposed device") {
    DemoPreview(advanced: true) {
        DMZPicker()
    }
}
