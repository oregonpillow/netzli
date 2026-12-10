import InternetBoxKit
import SwiftUI

/// The guest Wi-Fi's switch, on the Wi-Fi tab and on Home (01 › Wi-Fi, Home). Turning it on asks how long it stays on:
/// *1 hour*, *4 hours*, *1 day* or *Until I turn it off*. Turning it off asks first, as the devices on it lose their
/// connection. While Wi-Fi is off, so is the guest Wi-Fi, and it can't come on: Wi-Fi has to come on first (08).
struct GuestSwitch: View {
    @Environment(WiFiStore.self) private var wifi
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?
    /// Whether it asks how long it stays on: meanwhile, it shows on.
    @State private var choosesHours = false

    var body: some View {
        let phase = changes.phase(of: "wifi.set_guest_enabled")
        Toggle(
            isOn: Binding {
                asked ?? (choosesHours || wifi.isGuestOn == true)
            } set: { on in
                if on {
                    choosesHours = true
                } else {
                    turn(false)
                }
            }
        ) {
            ChangeLabel("Guest Wi-Fi", phase: phase)
            if wifi.isOn == false {
                Text("Turn on Wi-Fi first.")
            }
        }
        .disabled(phase != nil || isOffline || wifi.isOn == false || wifi.guest.value == nil)
        .accessibilityIdentifier("guestSwitch")
        .confirmationDialog(
            "How long should the guest Wi-Fi stay on?", isPresented: $choosesHours, titleVisibility: .visible
        ) {
            Button("1 hour") { turn(true, hours: 1) }
            Button("4 hours") { turn(true, hours: 4) }
            Button("1 day") { turn(true, hours: 24) }
            Button("Until I turn it off") { turn(true, hours: 0) }
        }
    }

    private func turn(_ on: Bool, hours: Int = 0) {
        asked = on
        Task {
            await changes.perform(Self.change(on, hours: hours))
            asked = nil
        }
    }

    /// `wifi.set_guest_enabled`: on for `hours`, 0 until it's turned off. An Internet Box 5 Pro turns the guest Wi-Fi
    /// on a moment after it answers: the switch waits for it, as turning it off meanwhile can leave it on.
    static func change(_ on: Bool, hours: Int = 0) -> Change<RouterAnswer> {
        var change = Change(
            "wifi.set_guest_enabled", arguments: ["enable": .bool(on), "hours": JSONValue(hours)],
            cutsOff: on ? .nothing : .guestWiFi
        ) { try await $0.wifi.setGuestEnabled(on, hours: hours) }
        change.shows = { $0.wifi.isGuestOn == on && ($0.wifi.isUp(guest: true) ?? on) == on }
        return change
    }
}

#Preview {
    DemoPreview {
        List {
            GuestSwitch()
        }
    }
}
