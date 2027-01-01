import InternetBoxKit
import SwiftUI

/// What a window shows (07 › P8.1: the iPad can show Netzli in several): onboarding, or the active router's tabs,
/// with App lock and the privacy cover on top.
struct RootView: View {
    @Environment(AppModel.self) private var app
    /// Made when the window first shows, so the first one takes what was opened before, e.g. by a notification.
    @State private var window: AppWindow?

    var body: some View {
        if let window {
            WindowView(window: window)
        } else {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()
                .onAppear { window = AppWindow(navigator: app.navigatorForNewWindow()) }
        }
    }
}

private struct WindowView: View {
    @Environment(AppModel.self) private var app
    let window: AppWindow

    var body: some View {
        @Bindable var navigator = window.navigator
        Group {
            switch app.mode {
            case .launching:
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()
            case .onboarding:
                OnboardingView(start: .welcome)
            case .router(let router):
                MainView(router: router)
                    .id(ObjectIdentifier(router))
            }
        }
        .environment(\.advancedMode, app.advancedMode)
        .sheet(item: $navigator.addingRouter) { adding in
            OnboardingView(start: adding.found.map(OnboardingModel.Start.password) ?? .find, isAdding: true)
                .environment(\.advancedMode, app.advancedMode)
        }
        .environment(navigator)
        .focusedSceneValue(\.navigator, navigator)
        .overlay {
            // Until the cover's window is up: nothing shows before App lock.
            if app.isLocked {
                Color(.systemBackground)
                    .ignoresSafeArea()
            }
        }
        .background {
            WindowReader { found in
                window.window = found
                showCover(cover)
                if found.isKeyWindow { app.windowCameToFront(navigator) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)) { note in
            if let key = note.object as? UIWindow, key === window.window { app.windowCameToFront(navigator) }
        }
        .onChange(of: cover, initial: true) { _, cover in showCover(cover) }
    }

    private var cover: Cover? {
        if app.isLocked { return .lock }
        if app.scenePhase != .active, app.secrets.mayShowSecrets { return .privacy }
        return nil
    }

    private func showCover(_ cover: Cover?) {
        switch cover {
        case .lock: window.showCover(LockView().environment(app))
        case .privacy: window.showCover(PrivacyCover())
        case nil: window.hideCover()
        }
    }

    enum Cover {
        case lock, privacy
    }
}

/// The five tabs (01 › *Navigation*), with the connection banner at the top of every screen, and "Restarting…" over
/// them while the router restarts.
struct MainView: View {
    @Environment(Navigator.self) private var navigator
    let router: RouterStore
    /// *Hide* on "Restarting…": the tabs show, with the banner, until the restart is over.
    @State private var hidesRestarting = false

    var body: some View {
        @Bindable var navigator = navigator
        TabView(selection: $navigator.tab) {
            Tab("Home", systemImage: "house", value: Navigator.Tab.home) {
                TabStack(path: $navigator.homePath) {
                    HomeView()
                }
            }
            Tab("Live", systemImage: "waveform.path.ecg", value: Navigator.Tab.live) {
                TabStack(path: $navigator.livePath) {
                    LiveView()
                } whenNothingChosen: {
                    ContentUnavailableView("Choose a row", systemImage: "waveform.path.ecg")
                }
            }
            Tab("Devices", systemImage: "laptopcomputer.and.iphone", value: Navigator.Tab.devices) {
                TabStack(path: $navigator.devicesPath) {
                    DevicesView()
                } whenNothingChosen: {
                    ContentUnavailableView("Choose a device", systemImage: "laptopcomputer.and.iphone")
                }
            }
            Tab("Wi-Fi", systemImage: "wifi", value: Navigator.Tab.wifi) {
                TabStack(path: $navigator.wifiPath) {
                    WiFiView()
                }
            }
            Tab("More", systemImage: "ellipsis.circle", value: Navigator.Tab.more) {
                TabStack(path: $navigator.morePath) {
                    MoreView()
                } whenNothingChosen: {
                    ContentUnavailableView("Choose a row", systemImage: "ellipsis.circle")
                }
            }
        }
        // Tabs on the iPhone; on the iPad, tabs at the top that can become a sidebar (07 › P8.1).
        .tabViewStyle(.sidebarAdaptable)
        .overlay {
            if router.state == .restarting, !hidesRestarting {
                RestartingView { hidesRestarting = true }
            }
        }
        .onChange(of: router.state == .restarting) { _, restarting in
            if !restarting { hidesRestarting = false }
        }
        .changeHost()
        .environment(router)
        .environment(router.devices)
        .environment(router.wifi)
        .environment(router.more)
        .environment(router.speedTest)
        .environment(router.live)
        .environment(router.changes)
        .environment(\.isOffline, router.state.isOffline)
        .task { await router.refresh() }
    }
}

/// "Restarting…" (01 › More, *Router*): over the tabs while the router restarts, until it answers again, as after a
/// restore (P4).
struct RestartingView: View {
    var hide: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
            Text("Restarting…")
                .font(.title2.weight(.semibold))
            Text("Your router is restarting. Internet and Wi-Fi are back in about 3 minutes.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Hide", action: hide)
                .buttonStyle(.bordered)
                .padding(.top, 8)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("restarting")
    }
}

extension View {
    /// The screens a tab can push (`Route`). They and the tab's own screen have the connection banner, unless it shows
    /// alongside already, e.g. over the device list next to a device on the iPad (`TabStack`).
    func withRoutes(banner: Bool = true) -> some View {
        withBanner(banner)
            .navigationDestination(for: Route.self) { route in
                RouteView(route: route)
                    .withBanner(banner)
            }
    }

    /// The connection banner (01 › *Connection states*) at the top of a screen, under its navigation bar. Above the
    /// tabs or a navigation stack, it covers the navigation bar's buttons; as a `safeAreaBar` (iOS 26), it blurs the
    /// large title. From iOS 26, connecting shows under the screen's title instead (`ConnectionStatus`).
    @ViewBuilder
    func withBanner(_ shows: Bool = true) -> some View {
        if shows {
            safeAreaInset(edge: .top, spacing: 0) {
                ConnectionBanner()
            }
            .modifier(ConnectionStatus())
        } else {
            self
        }
    }
}

/// App lock (01 › Settings): Face ID or the passcode before anything shows.
struct LockView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ContentUnavailableView {
            Label("Netzli is locked", systemImage: "lock.fill")
        } description: {
            Text("Unlock with Face ID or your passcode.")
        } actions: {
            Button("Unlock") { Task { await app.unlock() } }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .task { await app.unlock() }
    }
}

/// Hides secrets in the app switcher (01 › *Secrets*).
struct PrivacyCover: View {
    var body: some View {
        Rectangle()
            .fill(.background)
            .ignoresSafeArea()
            .overlay {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Netzli")
            }
    }
}

/// A route's screen.
struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .device(let mac): DeviceView(mac: mac)
        case .band(let band): BandView(band: band)
        case .ports: PortsView()
        case .port(let name): PortView(name: name)
        case .routerHealth: RouterHealthView()
        case .radio(let band): RadioView(band: band)
        case .neighbours(let band): NeighboursView(band: band)
        case .internet: InternetView()
        case .speedTest: SpeedTestView()
        case .blocking: BlockingView()
        case .remoteAccess: RemoteAccessView()
        case .vpnClient(let name): VPNClientView(name: name)
        case .security: SecurityView()
        case .network: NetworkView()
        case .router: RouterView()
        case .shortcuts: ShortcutsView()
        case .settings: SettingsView()
        case .alerts: AlertsView()
        case .routers: RoutersView()
        case .about: AboutView()
        case .report: ReportProblemView()
        }
    }
}

#Preview("Restarting") {
    RestartingView {}
}
