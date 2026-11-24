import InternetBoxKit
import SwiftUI

/// The Wi-Fi tab (01 › Wi-Fi), reading: Wi-Fi on or off, the home and guest networks, and the Wi-Fi schedule. The
/// switches and *Edit* come with P3.
struct WiFiView: View {
    @Environment(RouterStore.self) private var router
    @Environment(WiFiStore.self) private var wifi

    var body: some View {
        List {
            Section {
                LoadedRows(wifi.summary, retry: { await wifi.refresh() }) {
                    LabeledContent("Wi-Fi", value: wifi.isOn.map(Words.onOff) ?? Words.onOff(true))
                        .accessibilityIdentifier("wifiState")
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
                NetworkSection(card: card, isGuest: false)
            }
            if wifi.summary.isPlaceholder {
                NetworkSection(card: [], isGuest: false)
            }
            GuestSection()
            ScheduleSection()
        }
        .navigationTitle("Wi-Fi")
        .refreshable { await router.refresh() }
    }
}

/// A home or guest network's card: name, password, bands and devices, and *Share*.
private struct NetworkSection: View {
    var card: [WiFiNetwork]
    var isGuest: Bool
    @Environment(WiFiStore.self) private var wifi

    var body: some View {
        Section {
            NetworkRows(card: card)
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

/// The rows of a network's card.
private struct NetworkRows: View {
    var card: [WiFiNetwork]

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
            LabeledContent("Devices", value: Words.inflected("^[\(devices) device](inflect: true) connected"))
        }
        ShareWiFiButton(card: card, title: "Share")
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
                HStack(spacing: 12) {
                    Text(isShown && app.secrets.isUnlocked ? password : "••••••••")
                        .monospaced()
                        .textSelection(.enabled)
                        .accessibilityIdentifier("password")
                    Button(
                        isShown && app.secrets.isUnlocked ? "Hide password" : "Show password",
                        systemImage: isShown && app.secrets.isUnlocked ? "eye.slash" : "eye"
                    ) {
                        Task { await toggle() }
                    }
                    Button(copied ? "Copied" : "Copy password", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        Task { await copy(password) }
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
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

/// The guest network: on or off, how long it stays on, and its card.
private struct GuestSection: View {
    @Environment(WiFiStore.self) private var wifi

    var body: some View {
        if !wifi.guest.isHidden {
            Section {
                LoadedRows(wifi.guest, retry: { await wifi.refresh() }) {
                    LabeledContent("Guest Wi-Fi", value: Words.onOff(wifi.isGuestOn ?? false))
                        .accessibilityIdentifier("guestState")
                    if wifi.isGuestOn == true {
                        // The router gives the timer's length, not the time left (03 › Quirks to keep).
                        let hours = wifi.guestTimer.value ?? wifi.guest.value?.activationTimeoutHours ?? 0
                        LabeledContent(
                            "Turns off",
                            value: hours > 0
                                ? Words.inflected("^[After \(hours) hour](inflect: true)")
                                : String(localized: "Stays on"))
                        ForEach(Array(wifi.guestCards.enumerated()), id: \.offset) { _, card in
                            NetworkRows(card: card)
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

/// The Wi-Fi schedule: when Wi-Fi is off, e.g. at night.
private struct ScheduleSection: View {
    @Environment(WiFiStore.self) private var wifi

    var body: some View {
        if !wifi.schedule.isHidden {
            Section {
                LoadedRows(wifi.schedule, retry: { await wifi.refresh() }) {
                    if let schedule = wifi.schedule.value ?? nil {
                        LabeledContent {
                            Text(Words.onOff(schedule.isEnabled))
                        } label: {
                            Text("Wi-Fi schedule")
                            Text("Off \(Words.schedule(schedule.summary))")
                        }
                    } else {
                        LabeledContent("Wi-Fi schedule", value: String(localized: "None"))
                    }
                }
            } header: {
                Text("Schedule")
            } footer: {
                Text("A schedule turns Wi-Fi off at set times, e.g. at night.")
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
