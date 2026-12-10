import InternetBoxKit
import SwiftUI

/// (A) A port forwarding rule, new or changed (01 › Security (A)): its name; its device, picked from the device list,
/// with the offer of a fixed IP address when it has none; its ports and protocol; and whether it's on.
/// The checks are the router's web page's (03). Saving a rule that's on and takes the VPN's port while the VPN is on asks
/// to turn the VPN off first (01 › Remote access).
struct PortForwardingEditor: View {
    /// What the editor opens with.
    enum Target: Hashable, Identifiable {
        /// A new rule, for a device when it's opened from the device's screen.
        case new(mac: String?)
        /// A rule the app can change (`PortForwardingRule.isEditable`), with its device when it's known. With
        /// `renaming`, the name field has the focus: the rule's *Rename*.
        case rule(PortForwardingRule, mac: String?, renaming: Bool = false)

        var id: String {
            switch self {
            case .new(let mac): "new:\(mac ?? "")"
            case .rule(let rule, _, _): rule.id
            }
        }

        var rule: PortForwardingRule? {
            if case .rule(let rule, _, _) = self { rule } else { nil }
        }
    }

    var target: Target
    @Environment(MoreStore.self) private var more
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PortForwardingDraft
    @State private var saving = false
    @FocusState private var nameFocused: Bool
    /// The fixed IP address's sheet, for the device chosen.
    @State private var fixesAddress = false

    init(target: Target) {
        self.target = target
        switch target {
        case .new(let mac): _draft = State(initialValue: PortForwardingDraft(mac: mac))
        case .rule(let rule, let mac, _): _draft = State(initialValue: PortForwardingDraft(rule, mac: mac))
        }
    }

    /// Every rule, the router's own too: the web page checks a new rule's name and ports against them all (03).
    private var rules: [PortForwardingRule] { more.portForwarding.value ?? [] }

    /// The device chosen, if it's in the device list.
    private var device: DeviceSummary? { draft.mac.flatMap { devices.device($0) } }

    /// Where connections go: the chosen device's fixed IP address or its address now, or else the rule's.
    private var address: String? {
        device.flatMap(devices.forwardingTarget)?.address ?? draft.address
    }

    /// What Save sends; nil while something's missing or wrong, or nothing changed.
    private var values: PortForwardingDraft.Values? {
        guard let values = draft.values(among: rules, editing: target.rule, address: address) else { return nil }
        if let rule = target.rule, !values.changes(rule) { return nil }
        return values
    }

    var body: some View {
        NavigationStack {
            form
                .sheetTitle(target.rule.map { Text(verbatim: $0.name) } ?? Text("Add a rule"))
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
                                guard let values else { return }
                                saving = true
                                Task {
                                    let saved = await Self.save(values, more: more, changes: changes)
                                    saving = false
                                    if saved { dismiss() }
                                }
                            }
                            .disabled(values == nil)
                            .accessibilityIdentifier("saveRule")
                        }
                    }
                }
        }
        .changeHost()
        .interactiveDismissDisabled(saving)
        .onAppear {
            if case .rule(_, _, renaming: true) = target { nameFocused = true }
        }
        .sheet(isPresented: $fixesAddress) {
            if let device {
                FixedAddressSheet(device: device, pool: .default)
            }
        }
    }

    private var form: some View {
        let rules = rules
        let nameProblem = draft.nameProblem(among: rules, editing: target.rule)
        let external = draft.externalPorts(among: rules, except: target.rule?.id)
        let portProblem: PortForwardingDraft.PortProblem? =
            switch external {
            case .failure(let problem)?: problem
            case .success(let ports)?: draft.internalProblem(external: ports)
            case nil: draft.internalProblem(external: nil)
            }
        return Form {
            Section {
                TextField("Name", text: $draft.name, prompt: Text(verbatim: "minecraft"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .focused($nameFocused)
                    .accessibilityIdentifier("ruleName")
                if let nameProblem {
                    Text(Words.portForwardingNameProblem(nameProblem, name: draft.trimmedName))
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("ruleProblem")
                }
            } header: {
                Text("Name")
            }
            deviceSection
            Section {
                LabeledContent("Port") {
                    TextField("Port", text: $draft.externalPort, prompt: Text(verbatim: "25565"))
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numbersAndPunctuation)
                        .monospacedDigit()
                        .accessibilityIdentifier("rulePort")
                }
                LabeledContent("Port on the device") {
                    TextField("Port on the device", text: $draft.internalPort, prompt: Text("Same"))
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numbersAndPunctuation)
                        .monospacedDigit()
                        .accessibilityIdentifier("ruleDevicePort")
                }
                if let portProblem {
                    Text(Words.portProblem(portProblem))
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("ruleProblem")
                }
            } header: {
                Text("Ports")
            } footer: {
                Text(
                    "A port such as 25565, or a range such as 8000-8010. Connections to it from the internet go to the same port on the device, unless you enter another."
                )
            }
            Section {
                Picker("Protocol", selection: $draft.portProtocol) {
                    Text(verbatim: "TCP").tag(InternetBox.Firewall.PortProtocol.tcp)
                    Text(verbatim: "UDP").tag(InternetBox.Firewall.PortProtocol.udp)
                    Text("Both").tag(InternetBox.Firewall.PortProtocol.both)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("ruleProtocol")
            } header: {
                Text("Protocol")
            } footer: {
                Text("If you're not sure, choose Both.")
            }
            Section {
                Toggle("On", isOn: $draft.isEnabled)
                    .accessibilityIdentifier("ruleOn")
            }
        }
        .disabled(saving)
    }

    /// The device, pushed in the sheet. When it has no fixed IP address, *Always use the same IP address* gives it one
    /// first, as the rule stops working when its address changes (01 › Security (A)).
    private var deviceSection: some View {
        let target = device.flatMap(devices.forwardingTarget)
        return Section {
            NavigationLink {
                DeviceChoice(draft: $draft)
            } label: {
                LabeledContent("Device") {
                    Text(device.map(DeviceRow.name) ?? draft.address ?? String(localized: "Choose"))
                }
            }
            .accessibilityIdentifier("ruleDevice")
            if let target, !target.isFixed {
                Button("Always use the same IP address") { fixesAddress = true }
                    .accessibilityIdentifier("ruleFixedIP")
            }
        } header: {
            Text("Device")
        } footer: {
            if let target {
                if target.isFixed {
                    Text("Connections go to its fixed IP address, \(target.address).")
                } else {
                    Text(
                        "Connections go to \(target.address), its IP address now. It has no fixed IP address, so the rule stops working when that changes."
                    )
                }
            } else if let address = draft.address {
                Text("Connections go to \(address).")
            }
        }
    }

    /// Saves a rule, after turning the VPN off when the rule would take its port (`VPNServerSwitch.offForRule`). False
    /// if it wasn't saved.
    static func save(_ values: PortForwardingDraft.Values, more: MoreStore, changes: ChangeCoordinator) async -> Bool {
        let change = values.change
        if values.isEnabled, more.takesVPNPort(values.externalPorts, protocol: values.portProtocol) {
            let off = VPNServerSwitch.offForRule(port: more.vpnPort, saving: true, key: change.key)
            guard await changes.perform(off).result != nil else { return false }
        }
        let outcome = await changes.perform(change)
        if values.renaming != nil, case .failed = outcome {
            // A failed change isn't read back: the rules as the router has them now, the old one put back, or gone if
            // that failed too.
            await more.loadPortForwarding()
        }
        return outcome.result != nil
    }
}

/// The editor's device picker, pushed: it goes back once a device is chosen.
private struct DeviceChoice: View {
    @Binding var draft: PortForwardingDraft
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ForwardingDevicePicker(chosen: draft.mac) { target in
            guard let target else { return }
            draft.mac = target.device.mac
            draft.address = target.address
            dismiss()
        }
        .navigationTitle("Device")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A port forwarding rule as it's typed (01 › Security (A)), with the router's web page's checks (03).
struct PortForwardingDraft: Hashable {
    /// Why a port can't be saved.
    enum PortProblem: Error, Hashable {
        /// Not a port such as 443, or a range such as 8000-8010.
        case notAPort
        /// Outside 1 to 65535.
        case outOfRange
        /// A range that doesn't go from a lower to a higher port.
        case backwards
        /// The router's own port (`PortForwardingRule.reservedPort`).
        case reserved
        /// Another rule, on or off, forwards one of the ports with one of the protocols: its name.
        case taken(String)
        /// A range on the device that isn't the public one: a range goes to one port, or to the same range.
        case range

        init(_ problem: InternetBox.Firewall.PortProblem) {
            switch problem {
            case .notAPort: self = .notAPort
            case .outOfRange: self = .outOfRange
            case .backwards: self = .backwards
            }
        }
    }

    /// What Save sends, once everything's there and right.
    struct Values: Hashable {
        var name: String
        /// The rule that gets this name instead of its own, if it's renamed.
        var renaming: PortForwardingRule?
        var address: String
        /// As the router writes it, e.g. "8000-8010".
        var externalPort: String
        /// nil for the same as `externalPort`.
        var internalPort: String?
        var portProtocol: InternetBox.Firewall.PortProtocol
        var isEnabled: Bool
        var externalPorts: ClosedRange<Int>

        /// Whether saving changes `rule`.
        func changes(_ rule: PortForwardingRule) -> Bool {
            name != rule.name || address != rule.destinationIPAddress || externalPort != rule.externalPort
                || (internalPort ?? externalPort) != (rule.internalPort ?? rule.externalPort)
                || portProtocol != rule.portProtocol || isEnabled != rule.isEnabled
        }

        /// `firewall.set_port_forwarding`, by the rule's control (`PortForwardingSwitch.key`), as the router gives the
        /// rule the ID "webui_" and its name (03).
        ///
        /// A rule's name is in its ID, so a renamed rule is made anew: `firewall.delete_port_forwarding` first, as the
        /// router may not take two rules for the same port, then the rule with its new name. If that fails, the rule
        /// is put back as it was.
        var change: Change<RouterAnswer> {
            var arguments: [String: JSONValue] = [
                "name": .string(name), "destination_ip": .string(address), "external_port": .string(externalPort),
                "protocol": .string(portProtocol.rawValue), "enabled": .bool(isEnabled),
            ]
            if let internalPort { arguments["internal_port"] = .string(internalPort) }
            let values = self
            return Change(
                "firewall.set_port_forwarding", arguments: arguments,
                key: PortForwardingSwitch.key(renaming?.id ?? "webui_\(name)")
            ) { box in
                guard let old = values.renaming else { return try await values.set(on: box) }
                try await box.firewall.deletePortForwarding(name: old.id)
                do {
                    return try await values.set(on: box)
                } catch {
                    if let address = old.destinationIPAddress, let externalPort = old.externalPort {
                        _ = try? await box.firewall.setPortForwarding(
                            name: old.name, destinationIP: address, externalPort: externalPort,
                            internalPort: old.internalPort, protocol: old.portProtocol ?? .both, enabled: old.isEnabled)
                    }
                    throw error
                }
            }
        }

        private func set(on box: InternetBox) async throws -> RouterAnswer {
            try await box.firewall.setPortForwarding(
                name: name, destinationIP: address, externalPort: externalPort, internalPort: internalPort,
                protocol: portProtocol, enabled: isEnabled)
        }
    }

    var name = ""
    /// The device's MAC address, when it's known.
    var mac: String?
    /// Where the rule sends connections when its device isn't known: the rule's address, or the chosen device's.
    var address: String?
    var externalPort = ""
    /// Empty for the same as `externalPort`.
    var internalPort = ""
    var portProtocol = InternetBox.Firewall.PortProtocol.both
    var isEnabled = true

    /// A new rule's, for a device if there's one.
    init(mac: String? = nil) {
        self.mac = mac
    }

    /// A rule's, to change it.
    init(_ rule: PortForwardingRule, mac: String?) {
        name = rule.name
        self.mac = mac
        address = rule.destinationIPAddress
        externalPort = rule.externalPort ?? ""
        internalPort = rule.internalPort.flatMap { $0 == rule.externalPort ? nil : $0 } ?? ""
        portProtocol = rule.portProtocol ?? .both
        isEnabled = rule.isEnabled
    }

    /// The name, without spaces at its ends.
    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    /// Whether `rule`, which is being changed, gets another name.
    func renames(_ rule: PortForwardingRule?) -> Bool {
        rule.map { trimmedName != $0.name } ?? false
    }

    /// Why the name can't be a new rule's, or `rule`'s new name; nil while it's empty, which only keeps Save off, and
    /// while it's `rule`'s own.
    func nameProblem(
        among rules: [PortForwardingRule], editing rule: PortForwardingRule?
    ) -> PortForwardingNameProblem? {
        guard !trimmedName.isEmpty, rule == nil || renames(rule) else { return nil }
        return PortForwardingNameProblem.check(name, among: rules.filter { $0.id != rule?.id })
    }

    /// The public ports, or why they can't be saved: not a port or a range, the router's own port, or one that another
    /// rule forwards with one of the protocols (03). nil while the field is empty. `id` is the changed rule's.
    func externalPorts(
        among rules: [PortForwardingRule], except id: String?
    ) -> Result<ClosedRange<Int>, PortProblem>? {
        guard !externalPort.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        switch InternetBox.Firewall.ports(in: externalPort) {
        case .failure(let problem):
            return .failure(PortProblem(problem))
        case .success(let ports):
            if ports.contains(PortForwardingRule.reservedPort) { return .failure(.reserved) }
            if let other = PortForwardingRule.sharing(ports, protocol: portProtocol, in: rules, except: id) {
                return .failure(.taken(other.name))
            }
            return .success(ports)
        }
    }

    /// The ports on the device: nil for the same as the public ones, which an empty field means.
    func internalPorts(external: ClosedRange<Int>?) -> Result<ClosedRange<Int>, PortProblem>? {
        guard !internalPort.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        switch InternetBox.Firewall.ports(in: internalPort) {
        case .failure(let problem):
            return .failure(PortProblem(problem))
        case .success(let ports):
            // A range goes to one port, or to the same range, as `setPortForwarding` checks.
            if ports.count > 1, let external, ports != external { return .failure(.range) }
            return .success(ports)
        }
    }

    /// Why the ports on the device can't be saved.
    func internalProblem(external: ClosedRange<Int>?) -> PortProblem? {
        if case .failure(let problem)? = internalPorts(external: external) { problem } else { nil }
    }

    /// What Save sends, for a new rule or for `rule`; nil while something's missing or wrong.
    func values(among rules: [PortForwardingRule], editing rule: PortForwardingRule?, address: String?) -> Values? {
        guard let address, !trimmedName.isEmpty, nameProblem(among: rules, editing: rule) == nil,
            case .success(let external)? = externalPorts(among: rules, except: rule?.id)
        else { return nil }
        var internalText: String?
        switch internalPorts(external: external) {
        case .failure?: return nil
        case .success(let ports)?: internalText = ports == external ? nil : Self.text(ports)
        case nil: break
        }
        return Values(
            name: trimmedName, renaming: renames(rule) ? rule : nil, address: address,
            externalPort: Self.text(external), internalPort: internalText, portProtocol: portProtocol,
            isEnabled: isEnabled, externalPorts: external)
    }

    /// Ports as the router writes them: "25565", or "8000-8010".
    static func text(_ ports: ClosedRange<Int>) -> String {
        ports.count == 1 ? String(ports.lowerBound) : "\(ports.lowerBound)-\(ports.upperBound)"
    }
}

/// A device that port forwarding or the DMZ can send connections to (`DevicesStore.forwardingTargets`).
struct ForwardingTarget: Hashable, Identifiable {
    var device: DeviceSummary
    /// Where its connections go: its fixed IP address on the home network, or else its IPv4 address now.
    var address: String
    /// Whether `address` is its fixed IP address. Without one, its address can change.
    var isFixed: Bool

    var id: String { device.mac ?? address }
}

/// The devices that port forwarding and the DMZ can send connections to, as on the router's web page (01 › Security
/// (A)): connected ones, then offline ones with a fixed IP address, each with its address. *None* first for the DMZ.
struct ForwardingDevicePicker: View {
    /// The MAC address of the device chosen now.
    var chosen: String?
    /// *None*, for the DMZ, with whether it's chosen now; nil without it.
    var none: Bool?
    /// The device chosen, or nil for *None*.
    var pick: (ForwardingTarget?) -> Void
    @Environment(DevicesStore.self) private var devices
    @State private var search = ""

    init(chosen: String?, none: Bool? = nil, pick: @escaping (ForwardingTarget?) -> Void) {
        self.chosen = chosen
        self.none = none
        self.pick = pick
    }

    var body: some View {
        let targets = devices.forwardingTargets
        let shown = Self.matching(targets, search: search)
        let connected = shown.filter(\.device.isConnected)
        let offline = shown.filter { !$0.device.isConnected }
        List {
            if let none, search.isEmpty {
                Section {
                    Button {
                        pick(nil)
                    } label: {
                        HStack {
                            Text("None")
                            Spacer(minLength: 8)
                            CheckMark(isOn: none)
                        }
                        .contentShape(.rect)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(none ? .isSelected : [])
                    .accessibilityIdentifier("noDevice")
                }
            }
            if devices.list.isPlaceholder {
                Section {
                    ForEach(0..<6, id: \.self) { _ in
                        DeviceRow(device: nil, badges: [])
                    }
                }
                .placeholder()
            }
            if !connected.isEmpty {
                Section("Connected") {
                    ForEach(connected) { row($0) }
                }
            }
            if !offline.isEmpty {
                Section("Offline") {
                    ForEach(offline) { row($0) }
                }
            }
            if devices.list.value != nil, search.isEmpty {
                Section {
                } footer: {
                    Text(
                        "Devices on the guest Wi-Fi, VPN devices and TV boxes can't be chosen. An offline device can, if it has a fixed IP address."
                    )
                }
            }
            CouldntUpdate(loaded: devices.list) { await devices.refresh() }
        }
        .overlay {
            if shown.isEmpty, devices.list.value != nil, !search.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .searchable(
            text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name, IP or MAC address")
    }

    /// The targets whose device matches the search, as in the device list.
    static func matching(_ targets: [ForwardingTarget], search: String) -> [ForwardingTarget] {
        guard !search.trimmingCharacters(in: .whitespaces).isEmpty else { return targets }
        let found = DeviceList.filtered(targets.map(\.device), filter: .all, search: search, blocked: [])
        return targets.filter { target in
            found.contains { $0.mac == target.device.mac } || target.address.contains(search)
        }
    }

    private func row(_ target: ForwardingTarget) -> some View {
        let isChosen = target.device.mac != nil && target.device.mac?.uppercased() == chosen?.uppercased()
        return Button {
            pick(target)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: DeviceIcons.symbol(for: target.device.type))
                    .font(.title2)
                    .foregroundStyle(target.device.isConnected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(DeviceRow.name(target.device))
                            .lineLimit(1)
                        if target.device.mac == devices.thisDevice {
                            Badge("This iPhone")
                        }
                    }
                    Text(
                        target.isFixed
                            ? String(localized: "\(target.address), fixed IP address") : target.address
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                CheckMark(isOn: isChosen)
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("target-\(DeviceRow.name(target.device))")
    }
}

/// The checkmark of a choice in a list, which keeps its room when it's not chosen.
struct CheckMark: View {
    var isOn: Bool

    var body: some View {
        Image(systemName: "checkmark")
            .foregroundStyle(.tint)
            .opacity(isOn ? 1 : 0)
            .accessibilityHidden(true)
    }
}

#Preview("New") {
    DemoPreview(advanced: true) {
        PortForwardingEditor(target: .new(mac: nil))
    }
}

#Preview("For a device") {
    DemoPreview(advanced: true) {
        PortForwardingEditor(target: .new(mac: "02:00:00:00:00:07"))
    }
}

#Preview("Device picker") {
    DemoPreview(advanced: true) {
        NavigationStack {
            ForwardingDevicePicker(chosen: "02:00:00:00:00:0E", none: false) { _ in }
                .navigationTitle("Exposed device")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
