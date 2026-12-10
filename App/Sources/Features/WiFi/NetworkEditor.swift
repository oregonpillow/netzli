import InternetBoxKit
import SwiftUI

/// What a network card's *Edit* changes (01 › Wi-Fi, *Edit network*): the home network on every band, or on one band
/// when the bands have settings of their own, or the guest network. Its settings are kept as they were when the editor
/// opened.
struct NetworkTarget: Identifiable, Hashable {
    var isGuest: Bool
    /// The band it changes alone, e.g. 2.4 GHz; nil: every band.
    var band: WiFiBand?
    /// Whether new 5 GHz settings also go to 6 GHz: on a router without 6 GHz Wi-Fi of its own, e.g. an Internet Box 4,
    /// for WLAN-Boxes (`wifi.set_network`).
    var copiesTo6GHz = true
    var name: String
    var isHidden: Bool
    /// e.g. "WPA2-WPA3-Personal", or "None".
    var encryption: String?
    /// The current password, once it's been read: a secret, kept in memory only.
    var password: String?

    var id: String {
        if isGuest { return "guest" }
        return band.map { "home-\($0.rawValue)" } ?? "home"
    }

    /// "wifi.set_network" or "wifi.set_guest_network".
    var function: String { isGuest ? "wifi.set_guest_network" : "wifi.set_network" }

    /// A network without encryption, which has no password.
    var isOpen: Bool { encryption?.caseInsensitiveCompare("None") == .orderedSame }

    /// Whether its settings come from the router, not only from the snapshot, which leaves the password out: *Edit*
    /// waits until then, as *Share* does.
    var knowsPassword: Bool { password != nil || isOpen }

    /// The guest Wi-Fi, or the home Wi-Fi on its bands.
    var cutOff: CutOff { isGuest ? .guestWiFi : .homeWiFi(band: band, copiesTo6GHz: copiesTo6GHz) }

    /// "Home network", "Home network · 2.4 GHz" or "Guest network".
    var title: String {
        if isGuest { return String(localized: "Guest network") }
        let name = String(localized: "Home network")
        return band.map { "\(name) · \(Words.band($0))" } ?? name
    }
}

extension NetworkTarget {
    /// What a card's *Edit* changes. Nil for a card `wifi.set_network` can't change alone: one band of several that
    /// share their settings, or some bands of several (02 › Capabilities). A 6 GHz card is the router's own 6 GHz Wi-Fi,
    /// e.g. an Internet Box 5 Pro's: it has its own settings.
    init?(card: [WiFiNetwork], in summary: WiFiSummary?) {
        guard let first = card.first, let name = first.ssid else { return nil }
        var band: WiFiBand?
        let home = (summary?.networks ?? []).filter { !$0.isGuest }
        if !first.isGuest, card.count < home.count {
            guard summary?.bandsShareSettings == false, card.count == 1, let own = first.band else { return nil }
            band = own
        }
        self.init(
            isGuest: first.isGuest, band: band, copiesTo6GHz: !home.contains { $0.band == .sixGHz }, name: name,
            isHidden: card.contains { $0.isVisible == false }, encryption: first.encryption,
            password: first.password.flatMap { $0.isEmpty ? nil : $0 })
    }
}

/// A network's new settings in the editor, checked as the web UI checks them, so that the router takes them (wifi.py:
/// _check_changes). Only what changed is sent: an empty password, or the current one, keeps the current one, and a
/// value isn't checked unless it changes.
struct NetworkEdit: Hashable {
    /// What's wrong with the new name, or with the name and password together.
    enum NameProblem: Hashable {
        case rule(WiFiNameProblem)
        /// The other network, home or guest, has this name.
        case otherNetwork
        /// Another band of the home network has this name with another password: devices take bands with the same name
        /// for one network, so they need the same password.
        case otherBand(WiFiBand?)
    }

    enum PasswordProblem: Hashable {
        /// A rule of the checklist isn't met.
        case rules
        /// The other network, home or guest, has this password.
        case otherNetwork
    }

    let target: NetworkTarget
    var name: String
    var password = ""
    var isHidden: Bool

    init(_ target: NetworkTarget) {
        self.target = target
        name = target.name
        isHidden = target.isHidden
    }

    var newName: String? { name == target.name ? nil : name }
    var newPassword: String? { target.isOpen || password.isEmpty || password == target.password ? nil : password }
    /// Whether the name shows, for the home network: the guest network can't be hidden.
    var newVisibility: Bool? { target.isGuest || isHidden == target.isHidden ? nil : !isHidden }
    var hasChanges: Bool { newName != nil || newPassword != nil || newVisibility != nil }
    /// Whether devices must join again, with the new name or password: *Share new Wi-Fi* helps them.
    var changesHowToJoin: Bool { newName != nil || newPassword != nil }
    /// The current password typed again, which isn't sent.
    var isCurrentPassword: Bool { !password.isEmpty && password == target.password }

    /// - Parameter networks: every network, home and guest, as the router has them now.
    func nameProblem(among networks: [WiFiNetwork]) -> NameProblem? {
        if let newName {
            if let problem = WiFiNameProblem.check(newName) { return .rule(problem) }
            if others(in: networks).contains(where: { $0.ssid == newName }) { return .otherNetwork }
        }
        // `wifi.set_network` refuses bands with the same name and different passwords.
        guard let band = target.band, changesHowToJoin, let password = newPassword ?? target.password else {
            return nil
        }
        let name = newName ?? target.name
        let clash = networks.first { other in
            !other.isGuest && other.band != band && other.ssid == name && other.password.map { $0 != password } == true
        }
        return clash.map { .otherBand($0.band) }
    }

    func passwordProblem(among networks: [WiFiNetwork]) -> PasswordProblem? {
        guard let newPassword else { return nil }
        guard WiFiPasswordRule.allMet(by: newPassword) else { return .rules }
        return others(in: networks).contains(where: { $0.password == newPassword }) ? .otherNetwork : nil
    }

    func canSave(among networks: [WiFiNetwork]) -> Bool {
        hasChanges && nameProblem(among: networks) == nil && passwordProblem(among: networks) == nil
    }

    /// Whether the router's networks have the new name and password, once they're read back.
    func isApplied(in networks: [WiFiNetwork]) -> Bool {
        let changed = networks.filter { $0.isGuest == target.isGuest && (target.band == nil || $0.band == target.band) }
        return !changed.isEmpty
            && changed.allSatisfy { network in
                newName.map { network.ssid == $0 } ?? true && newPassword.map { network.password == $0 } ?? true
            }
    }

    /// The other network's bands: the guest network's for the home network, and the other way round.
    private func others(in networks: [WiFiNetwork]) -> [WiFiNetwork] {
        networks.filter { $0.isGuest != target.isGuest }
    }

    /// The change that sends it, with what changes under the question, the password masked (01 › Safety). The password
    /// isn't one of its arguments: they only need what decides the question.
    var change: Change<RouterAnswer> {
        let (ssid, password, visible, band) = (newName, newPassword, newVisibility, target.band)
        var details: [ChangeDetail] = []
        var arguments: [String: JSONValue] = [:]
        if let band {
            details.append(ChangeDetail(label: String(localized: "Band"), value: Words.band(band)))
            arguments["band"] = .string(band.rawValue)
        }
        if let ssid {
            details.append(ChangeDetail(label: String(localized: "Name"), value: ssid))
            arguments["ssid"] = .string(ssid)
        }
        if password != nil {
            details.append(.secret(String(localized: "Password")))
        }
        if let visible {
            details.append(
                ChangeDetail(
                    label: String(localized: "Hidden network"),
                    value: visible ? String(localized: "No") : String(localized: "Yes")))
            arguments["visible"] = .bool(visible)
        }
        if target.isGuest {
            return Change(target.function, arguments: arguments, details: details, cutsOff: target.cutOff) {
                try await $0.wifi.setGuestNetwork(ssid: ssid, password: password)
            }
        }
        return Change(target.function, arguments: arguments, details: details, cutsOff: target.cutOff) {
            try await $0.wifi.setNetwork(ssid: ssid, password: password, visible: visible, band: band)
        }
    }

    /// The network as it is with the new settings, for *Share new Wi-Fi*.
    var shared: SharedNetwork {
        SharedNetwork(
            ssid: newName ?? target.name, password: newPassword ?? target.password, encryption: target.encryption,
            isHidden: newVisibility.map { !$0 } ?? target.isHidden, isGuest: target.isGuest)
    }
}

/// *Edit network* (01 › Wi-Fi): the name, a new password with the web UI's rules as a live checklist, and for the home
/// network *Hidden network*. The current password doesn't show: an empty field keeps it. Saving asks first. After a new
/// name or password, a page says how devices join again, and offers *Share new Wi-Fi*.
struct NetworkEditor: View {
    /// What was saved, for the page after a new name or password.
    struct Saved: Hashable {
        enum Outcome: Hashable {
            case done
            /// This iPhone lost its connection on the way, as expected: it was sent, but whether the router has it
            /// shows once it's read back.
            case unconfirmed
        }

        var edit: NetworkEdit
        var cutsOffThisIPhone: Bool
        /// nil while this iPhone reconnects.
        var outcome: Outcome?
    }

    let target: NetworkTarget
    @Environment(AppModel.self) private var app
    @Environment(RouterStore.self) private var router
    @Environment(WiFiStore.self) private var wifi
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    @Environment(\.dismiss) private var dismiss
    @State private var edit: NetworkEdit
    /// The settings being saved.
    @State private var saving: NetworkEdit?
    @State private var saved: Saved?

    init(target: NetworkTarget) {
        self.target = target
        _edit = State(initialValue: NetworkEdit(target))
    }

    var body: some View {
        NavigationStack {
            Group {
                if let saved {
                    NetworkSavedPage(saved: saved)
                } else {
                    form
                }
            }
            .sheetTitle(Text(verbatim: target.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .changeHost()
        .interactiveDismissDisabled(saving != nil && saved == nil)
        // The new password shows as it's typed: the app switcher mustn't show it.
        .onAppear { app.secrets.screenOpened() }
        .onDisappear { app.secrets.screenClosed() }
        .onChange(of: changes.phase(of: target.function)) { _, phase in
            // This iPhone lost its connection, as expected: the change was sent.
            if phase == .reconnecting, let saving, saving.changesHowToJoin, saved == nil {
                saved = Saved(edit: saving, cutsOffThisIPhone: true)
            }
        }
    }

    private var form: some View {
        let networks = wifi.summary.value?.networks ?? []
        let nameProblem = edit.nameProblem(among: networks)
        return Form {
            Section {
                TextField("Name", text: $edit.name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .accessibilityIdentifier("networkName")
                if let nameProblem {
                    Text(Words.networkNameProblem(nameProblem, isGuest: target.isGuest))
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("networkProblem")
                }
            } header: {
                Text("Name")
            }
            if target.isOpen {
                Section("Password") {
                    Text(
                        "This network has no password: anyone nearby can join it. To give it one, choose an encryption on the router's web page."
                    )
                    .foregroundStyle(.secondary)
                }
            } else {
                passwordSection(networks: networks)
            }
            if !target.isGuest {
                Section {
                    Toggle("Hidden network", isOn: $edit.isHidden)
                        .accessibilityIdentifier("hiddenNetwork")
                } footer: {
                    Text("Its name doesn't show: devices have to enter it to join.")
                }
            }
        }
        .disabled(saving != nil)
    }

    private func passwordSection(networks: [WiFiNetwork]) -> some View {
        Section {
            TextField("New password", text: $edit.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .monospaced()
                .accessibilityIdentifier("newPassword")
            PasswordChecklist(password: edit.password)
            if edit.passwordProblem(among: networks) == .otherNetwork {
                Text(Words.networkPasswordTaken(isGuest: target.isGuest))
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("networkProblem")
            } else if edit.isCurrentPassword {
                Text("That's the current password.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Password")
        } footer: {
            Text("Leave it empty to keep the current password.")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if saved != nil {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        } else {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .disabled(saving != nil)
            }
            ToolbarItem(placement: .confirmationAction) {
                if saving != nil {
                    ProgressView()
                } else {
                    Button("Save") { save() }
                        .disabled(isOffline || !edit.canSave(among: wifi.summary.value?.networks ?? []))
                }
            }
        }
    }

    private func save() {
        let edit = edit
        let cutsOffThisIPhone = target.cutOff.cutsOff(router.devices.thisDeviceConnection)
        saving = edit
        Task {
            let outcome = await changes.perform(edit.change)
            saving = nil
            let ended: Saved.Outcome
            switch outcome {
            case .done: ended = .done
            case .unconfirmed: ended = .unconfirmed
            case .cancelled, .failed:
                saved = nil
                return
            }
            // A network hidden or shown is joined as before.
            guard edit.changesHowToJoin else {
                dismiss()
                return
            }
            saved = Saved(edit: edit, cutsOffThisIPhone: cutsOffThisIPhone, outcome: ended)
        }
    }
}

/// The web UI's rules for a new Wi-Fi password, each checked once the password meets it (01 › Wi-Fi, *Edit network*).
struct PasswordChecklist: View {
    var password: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(WiFiPasswordRule.allCases, id: \.self) { rule in
                let isMet = !password.isEmpty && rule.isMet(by: password)
                Label {
                    Text(Words.passwordRule(rule))
                } icon: {
                    Image(systemName: isMet ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isMet ? Color.green : Color.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Words.passwordRule(rule))
                .accessibilityValue(isMet ? String(localized: "Met") : String(localized: "Not met"))
                .accessibilityIdentifier("passwordRule")
            }
        }
        .font(.subheadline)
        .padding(.vertical, 2)
    }
}

/// After a new name or password (01 › Wi-Fi): whether the router has it, how devices join again, and *Share new
/// Wi-Fi*. "Reconnecting…" while this iPhone reconnects.
private struct NetworkSavedPage: View {
    var saved: NetworkEditor.Saved
    @Environment(AppModel.self) private var app
    @Environment(WiFiStore.self) private var wifi
    @State private var sharing: SharedNetwork?

    var body: some View {
        let network = saved.edit.shared
        Form {
            Section {
                status
                Text(Self.howToJoin(saved.edit))
                if saved.cutsOffThisIPhone {
                    Text("This iPhone too: open Settings › Wi-Fi and choose “\(network.ssid)”.")
                }
            }
            Section {
                Button("Share new Wi-Fi", systemImage: "qrcode") {
                    Task {
                        guard await app.secrets.unlock(reason: String(localized: "Show the Wi-Fi password")) else {
                            return
                        }
                        sharing = network
                    }
                }
                .disabled(!network.canShare)
                .accessibilityIdentifier("shareNewWiFi")
            } footer: {
                Text("A QR code, so that other devices can join quickly.")
            }
        }
        .fullScreenCover(item: $sharing) { network in
            ShareWiFiView(networks: [network], selection: network.id)
        }
    }

    @ViewBuilder
    private var status: some View {
        let applied = saved.edit.isApplied(in: wifi.summary.value?.networks ?? [])
        switch saved.outcome {
        case nil:
            HStack(spacing: 8) {
                ProgressView()
                Text("Reconnecting…")
            }
            .accessibilityElement(children: .combine)
        case .unconfirmed? where !applied:
            Label("Sent to the router", systemImage: "paperplane")
                .font(.headline)
            Text("Netzli checks it once this iPhone is back on your home network.")
                .foregroundStyle(.secondary)
        case .done?, .unconfirmed?:
            Label {
                Text("Saved")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            .font(.headline)
            .accessibilityIdentifier("networkSaved")
        }
    }

    /// "Devices must now join “Müller” with the new password.", or after only one of them changed, what stays.
    static func howToJoin(_ edit: NetworkEdit) -> String {
        let ssid = edit.newName ?? edit.target.name
        switch (edit.newName != nil, edit.newPassword != nil) {
        case (true, true): return String(localized: "Devices must now join “\(ssid)” with the new password.")
        case (true, false): return String(localized: "Devices must now join “\(ssid)”, with the same password.")
        default: return String(localized: "Devices must join “\(ssid)” again, with the new password.")
        }
    }
}

#Preview("Home network") {
    DemoPreview {
        NetworkEditor(
            target: NetworkTarget(
                isGuest: false, name: "Müller", isHidden: false, encryption: "WPA2-WPA3-Personal",
                password: "Sonnenblume-42"))
    }
}

#Preview("Home network, 2.4 GHz alone") {
    DemoPreview {
        NetworkEditor(
            target: NetworkTarget(
                isGuest: false, band: .twoPointFourGHz, name: "Müller", isHidden: false,
                encryption: "WPA2-WPA3-Personal", password: "Sonnenblume-42"))
    }
}

#Preview("Guest network") {
    DemoPreview {
        NetworkEditor(
            target: NetworkTarget(
                isGuest: true, name: "Müller Gäste", isHidden: false, encryption: "WPA2-Personal",
                password: "Willkommen bei Müllers"))
    }
}

#Preview("Saved") {
    DemoPreview {
        NavigationStack {
            NetworkSavedPage(
                saved: NetworkEditor.Saved(
                    edit: {
                        var edit = NetworkEdit(
                            NetworkTarget(
                                isGuest: false, name: "Müller", isHidden: false, encryption: "WPA2-WPA3-Personal",
                                password: "Sonnenblume-42"))
                        edit.password = "Gartenhaus-17"
                        return edit
                    }(), cutsOffThisIPhone: true, outcome: nil)
            )
        }
    }
}
