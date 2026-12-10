import InternetBoxKit
import SwiftUI

/// The Wi-Fi tab (01 › Wi-Fi): Wi-Fi on or off, the home and guest networks with *Share* and *Edit*, the guest Wi-Fi's
/// switch, and the Wi-Fi schedule; in Advanced mode also the radios, nearby networks and band steering.
struct WiFiView: View {
    /// What the tab edits in a sheet. It's shown from here, so that it stays while the networks' cards change, e.g.
    /// when two bands get the same name and password, and become one card.
    enum Editor: Identifiable {
        case network(NetworkTarget)
        /// The Wi-Fi schedule, as it was when the editor opened: nil for a new one.
        case schedule(Schedule?)

        var id: String {
            switch self {
            case .network(let target): "network-\(target.id)"
            case .schedule: "schedule"
            }
        }
    }

    @Environment(RouterStore.self) private var router
    @Environment(WiFiStore.self) private var wifi
    @Environment(\.advancedMode) private var advancedMode
    @State private var editor: Editor?

    var body: some View {
        List {
            Section {
                LoadedRows(wifi.summary, retry: { await wifi.refresh() }) {
                    WiFiSwitch()
                    // A TimelineView is a row even when it shows nothing.
                    if wifi.offBySchedule().off {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            let off = wifi.offBySchedule(now: context.date)
                            Label(
                                off.until.map {
                                    String(
                                        localized:
                                            "Off until \(Words.dayAndTime($0, now: context.date)), by its schedule")
                                } ?? String(localized: "Off by its schedule"),
                                systemImage: "moon.fill")
                        }
                    }
                }
            }
            ForEach(Array(wifi.homeCards.enumerated()), id: \.offset) { _, card in
                NetworkSection(card: card, isGuest: false, edit: edit)
            }
            if wifi.summary.isPlaceholder {
                NetworkSection(card: [], isGuest: false, edit: edit)
            }
            GuestSection(edit: edit)
            WiFiScheduleSection { editor = .schedule($0) }
            RadioSections()
                .advanced()
        }
        .navigationTitle("Wi-Fi")
        .refreshable {
            await router.refresh()
            if advancedMode { await wifi.loadAdvanced() }
        }
        // Again once the router's radios are known, e.g. on the first start.
        .task(id: advancedMode ? wifi.radioNames : nil) {
            if advancedMode { await wifi.loadAdvanced() }
        }
        .sheet(item: $editor) { editor in
            switch editor {
            case .network(let target): NetworkEditor(target: target)
            case .schedule(let schedule): WiFiScheduleEditor(schedule: schedule)
            }
        }
    }

    private func edit(_ target: NetworkTarget) {
        editor = .network(target)
    }
}

/// Wi-Fi on or off, for every network (01 › Wi-Fi). Turning it off asks first, and warns when this iPhone is on Wi-Fi.
private struct WiFiSwitch: View {
    @Environment(WiFiStore.self) private var wifi
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        let phase = changes.phase(of: "wifi.set_enabled")
        Toggle(
            isOn: Binding {
                asked ?? wifi.isOn ?? true
            } set: { on in
                asked = on
                Task {
                    await turn(on)
                    asked = nil
                }
            }
        ) {
            ChangeLabel("Wi-Fi", phase: phase)
        }
        .disabled(phase != nil || isOffline)
        .accessibilityIdentifier("wifiSwitch")
    }

    private func turn(_ on: Bool) async {
        await changes.perform(WiFiView.turn(on))
    }
}

extension WiFiView {
    /// `wifi.set_enabled`. An Internet Box 5 Pro switches a few seconds after it answers: the switch waits for it.
    static func turn(_ on: Bool) -> Change<RouterAnswer> {
        var change = Change("wifi.set_enabled", arguments: ["enable": .bool(on)], cutsOff: on ? .nothing : .wifi) {
            try await $0.wifi.setEnabled(on)
        }
        change.shows = { $0.wifi.isOn == on && ($0.wifi.isUp(guest: false) ?? on) == on }
        return change
    }
}

/// A home or guest network's card: name, password, bands and devices, *Share* and *Edit*.
private struct NetworkSection: View {
    var card: [WiFiNetwork]
    var isGuest: Bool
    var edit: (NetworkTarget) -> Void
    @Environment(WiFiStore.self) private var wifi

    var body: some View {
        Section {
            NetworkRows(card: card, edit: edit)
                .loadState(wifi.summary)
        } header: {
            Text(title)
        }
    }

    private var title: String {
        let name = isGuest ? String(localized: "Guest network") : String(localized: "Home network")
        // Bands with settings of their own each get a card (01 › Wi-Fi).
        guard card.count == 1, let band = card.first?.band, !isGuest else { return name }
        return "\(name) · \(Words.band(band))"
    }
}

/// The rows of a network's card. *Edit* is there for cards that `wifi.set_network` can change alone (`NetworkTarget`).
private struct NetworkRows: View {
    var card: [WiFiNetwork]
    var edit: (NetworkTarget) -> Void
    @Environment(WiFiStore.self) private var wifi
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        let first = card.first
        LabeledContent("Name", value: first?.ssid ?? String(localized: "Wi-Fi network"))
        if card.contains(where: { $0.isVisible == false }) {
            LabeledContent("Hidden network", value: String(localized: "Yes"))
        }
        PasswordRow(
            password: first?.password, isOpen: first.map { SharedNetwork(card: [$0])?.isOpen ?? false } ?? false)
        if !card.isEmpty {
            LabeledContent("Bands") {
                Text(bands)
                    .multilineTextAlignment(.trailing)
            }
            let devices = card.compactMap(\.connectedDevices).reduce(0, +)
            LabeledContent("Devices", value: String(localized: "\(devices) devices connected"))
        }
        ShareWiFiButton(card: card, title: "Share")
        if let target = NetworkTarget(card: card, in: wifi.summary.value) {
            let phase = changes.phase(of: target.function)
            Button {
                edit(target)
            } label: {
                Label {
                    VStack(alignment: .leading) {
                        ChangeLabel("Edit", phase: phase)
                    }
                } icon: {
                    Image(systemName: "pencil")
                }
            }
            .disabled(phase != nil || isOffline || !target.knowsPassword)
            .accessibilityIdentifier(target.isGuest ? "editGuestNetwork" : "editNetwork")
        }
    }

    private var bands: String {
        card.map { network in
            let band = network.band.map(Words.band) ?? String(localized: "Wi-Fi")
            guard let channel = network.channel, channel > 0 else { return band }
            return String(localized: "\(band), channel \(channel)")
        }.joined(separator: "\n")
    }
}

/// A Wi-Fi password: hidden until Face ID or the passcode shows it, for a minute (01 › *Secrets*).
struct PasswordRow: View {
    var password: String?
    var isOpen = false
    @Environment(AppModel.self) private var app
    @State private var isShown = false
    @State private var copied = false

    var body: some View {
        LabeledContent("Password") {
            if isOpen {
                Text("None")
            } else if let password {
                HStack(spacing: 4) {
                    Text(isShown && app.secrets.isUnlocked ? password : "••••••••")
                        .monospaced()
                        .textSelection(.enabled)
                        .accessibilityIdentifier("password")
                        .padding(.trailing, 8)
                    Button {
                        Task { await toggle() }
                    } label: {
                        Label(
                            isShown && app.secrets.isUnlocked ? "Hide password" : "Show password",
                            systemImage: isShown && app.secrets.isUnlocked ? "eye.slash" : "eye"
                        )
                        .largeTarget()
                    }
                    Button {
                        Task { await copy(password) }
                    } label: {
                        Label(copied ? "Copied" : "Copy password", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .largeTarget()
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                // The buttons' targets reach into the row's margins: the row keeps the height of the others.
                .padding(.vertical, -8)
            } else {
                Text("Shown when connected")
            }
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }

    private func toggle() async {
        if isShown && app.secrets.isUnlocked {
            isShown = false
        } else if await app.secrets.unlock(reason: String(localized: "Show the Wi-Fi password")) {
            isShown = true
        }
    }

    private func copy(_ password: String) async {
        guard await app.secrets.unlock(reason: String(localized: "Copy the Wi-Fi password")) else { return }
        Pasteboard.copySecret(password)
        copied = true
    }
}

/// The guest network: its switch, how long it stays on, and its card.
private struct GuestSection: View {
    var edit: (NetworkTarget) -> Void
    @Environment(WiFiStore.self) private var wifi

    var body: some View {
        if !wifi.guest.isHidden {
            Section {
                LoadedRows(wifi.guest, retry: { await wifi.refresh() }) {
                    GuestSwitch()
                    if wifi.isGuestOn == true {
                        if let seconds = wifi.guestTimer.value {
                            LabeledContent("Turns off", value: Words.guestTimer(seconds: seconds))
                        }
                        ForEach(Array(wifi.guestCards.enumerated()), id: \.offset) { _, card in
                            NetworkRows(card: card, edit: edit)
                        }
                    }
                }
            } header: {
                Text("Guest network")
            } footer: {
                Text("For visitors: they get the internet, but not your devices at home.")
            }
        }
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            WiFiView()
        }
    }
}

#Preview("Advanced") {
    DemoPreview(advanced: true) {
        NavigationStack {
            WiFiView()
                .withRoutes()
        }
    }
}
