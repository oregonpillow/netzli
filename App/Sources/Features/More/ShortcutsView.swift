import SwiftUI

/// More › Shortcuts (06 › *More › Shortcuts*): where the app's actions are, ideas for automations, the Action button
/// and Control Center, and *Open Shortcuts*. The same for every router, and in demo mode. An iPad, also as the app on a
/// Mac, has neither an Action button nor NFC: it leaves those out, and its *Wake the PC* is in Control Center.
struct ShortcutsView: View {
    private let isPhone = UIDevice.current.userInterfaceIdiom == .phone

    var body: some View {
        List {
            Section {
                Text(
                    "Netzli's actions are in the Shortcuts app: search for Netzli in its list of actions. They reach your router at home, or away from home with your VPN on."
                )
                Link("Open Shortcuts", destination: Self.shortcutsApp)
            }
            Section {
                if isPhone {
                    ShortcutIdea(
                        "Guest Wi-Fi by the door", systemImage: "wave.3.right",
                        detail: "When an NFC tag is held: *Turn on the guest Wi-Fi for 4 hours*, then *Share Wi-Fi*.")
                }
                ShortcutIdea(
                    "A dark bedroom", systemImage: "moon.zzz",
                    detail:
                        "At 22:00, or when the Sleep Focus starts: *Set router lights* to 0 percent. At 07:00, back to 100."
                )
                ShortcutIdea(
                    "Homework time", systemImage: "book",
                    detail:
                        "A button on the Home Screen: *Change schedule for now* to *Block until the schedule next allows*, for the children's tablets. A second button: *Follow the schedule*."
                )
                ShortcutIdea(
                    "Wake the PC", systemImage: "desktopcomputer",
                    detail: isPhone ? "The Action button: *Wake device*." : "In Control Center: *Wake device*.")
                ShortcutIdea(
                    "A restart at night", systemImage: "arrow.clockwise",
                    detail:
                        "Every day at 04:00: *Restart router*, with *Ask first* off, and the automation set to run without asking."
                )
            } header: {
                Text("Ideas")
            } footer: {
                Text(
                    "An automation at a set time runs wherever this iPhone is: away from home without the VPN, it fails, and Shortcuts says why. For the same thing every school night, a schedule in the app works better: your router keeps it, even when no iPhone is at home."
                )
            }
            Section {
                if isPhone {
                    ShortcutIdea(
                        "Action button", systemImage: "button.programmable",
                        detail:
                            "Make a shortcut with one of the actions, then choose it in Settings › Action Button › Shortcut."
                    )
                }
                ShortcutIdea(
                    isPhone ? "Control Center and the Lock Screen" : "Control Center", systemImage: "switch.2",
                    detail: "Add the Shortcuts control, then choose the shortcut.")
            } header: {
                if isPhone { Text("Action button and Control Center") }
            } footer: {
                Text(
                    "For example *Turn on the guest Wi-Fi for 4 hours*, or *Block internet* for one device. Actions that change something need an unlocked iPhone."
                )
            }
        }
        .navigationTitle("Shortcuts")
    }

    /// Opens the Shortcuts app.
    static let shortcutsApp = URL(string: "shortcuts://")!
}

/// An idea, or a place for a shortcut: its name, and how, with the actions' names in italics.
private struct ShortcutIdea: View {
    var title: LocalizedStringKey
    var systemImage: String
    var detail: LocalizedStringKey

    init(_ title: LocalizedStringKey, systemImage: String, detail: LocalizedStringKey) {
        self.title = title
        self.systemImage = systemImage
        self.detail = detail
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: systemImage)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            ShortcutsView()
                .withRoutes()
        }
    }
}
