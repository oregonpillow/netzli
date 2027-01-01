import SwiftUI

/// The keyboard's shortcuts, e.g. on the iPad (07 › P8.1): ⌘R refreshes the screen in front, ⌘1 to ⌘5 show the tabs.
/// iPadOS lists them when ⌘ is held down, and in its menu bar.
struct AppCommands: Commands {
    @FocusedValue(\.screenRefresh) private var refresh
    @FocusedValue(\.navigator) private var navigator

    var body: some Commands {
        CommandGroup(before: .sidebar) {
            Button("Refresh") {
                guard let refresh else { return }
                Task { await refresh.action() }
            }
            .keyboardShortcut("r")
            .disabled(refresh == nil)
            Divider()
            tab("Home", .home, key: "1")
            tab("Live", .live, key: "2")
            tab("Devices", .devices, key: "3")
            tab("Wi-Fi", .wifi, key: "4")
            tab("More", .more, key: "5")
            Divider()
        }
    }

    private func tab(_ title: LocalizedStringKey, _ tab: Navigator.Tab, key: KeyEquivalent) -> some View {
        Button(title) { navigator?.tab = tab }
            .keyboardShortcut(key)
            .disabled(navigator == nil)
    }
}

/// What pulling down does on the screen in front, for ⌘R.
struct ScreenRefresh: Equatable {
    /// The screen's: a value that changed each time the screen updates would update it again, without end, when two
    /// screens show, e.g. on the iPad the device list and a device.
    let id: UUID
    let action: @MainActor @Sendable () async -> Void

    static func == (one: ScreenRefresh, other: ScreenRefresh) -> Bool {
        one.id == other.id
    }
}

extension FocusedValues {
    @Entry var screenRefresh: ScreenRefresh?
    /// The tabs and screens of the window in front.
    @Entry var navigator: Navigator?
}

extension View {
    /// Pull to refresh, and ⌘R while the screen shows.
    func refreshing(_ action: @escaping @MainActor @Sendable () async -> Void) -> some View {
        modifier(Refreshing(action: action))
    }
}

private struct Refreshing: ViewModifier {
    let action: @MainActor @Sendable () async -> Void
    /// Only a screen that shows: not one in a tab that isn't chosen, or with another pushed over it.
    @State private var isShown = false
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .refreshable { await action() }
            .onAppear { isShown = true }
            .onDisappear { isShown = false }
            .focusedSceneValue(\.screenRefresh, isShown ? ScreenRefresh(id: id, action: action) : nil)
    }
}
