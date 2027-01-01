import InternetBoxKit
import SwiftUI

/// What the app shows: onboarding, or the active router's tabs, with App lock and the privacy cover on top.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var coverWindow = CoverWindow()

    var body: some View {
        @Bindable var app = app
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
        .sheet(item: $app.addingRouter) { adding in
            OnboardingView(start: adding.found.map(OnboardingModel.Start.password) ?? .find, isAdding: true)
                .environment(\.advancedMode, app.advancedMode)
        }
        .overlay {
            // Until the cover's window is up: nothing shows before App lock.
            if app.isLocked {
                Color(.systemBackground)
                    .ignoresSafeArea()
            }
        }
        .onChange(of: cover, initial: true) { _, cover in
            switch cover {
            case .lock: coverWindow.show(LockView().environment(app))
            case .privacy: coverWindow.show(PrivacyCover())
            case nil: coverWindow.hide()
            }
        }
    }

    private var cover: Cover? {
        if app.isLocked { return .lock }
        if app.scenePhase != .active, app.secrets.mayShowSecrets { return .privacy }
        return nil
    }

    enum Cover {
        case lock, privacy
    }
}

/// The five tabs (01 › *Navigation*), with the connection banner at the top of every screen, and "Restarting…" over
/// them while the router restarts.
struct MainView: View {
    @Environment(AppModel.self) private var app
    let router: RouterStore
    /// *Hide* on "Restarting…": the tabs show, with the banner, until the restart is over.
    @State private var hidesRestarting = false

    var body: some View {
        @Bindable var navigator = app.navigator
        TabView(selection: $navigator.tab) {
            Tab("Home", systemImage: "house", value: Navigator.Tab.home) {
                NavigationStack(path: $navigator.homePath) {
                    HomeView()
                        .withRoutes()
                }
            }
            Tab("Live", systemImage: "waveform.path.ecg", value: Navigator.Tab.live) {
                NavigationStack(path: $navigator.livePath) {
                    LiveView()
                        .withRoutes()
                }
            }
            Tab("Devices", systemImage: "laptopcomputer.and.iphone", value: Navigator.Tab.devices) {
                NavigationStack(path: $navigator.devicesPath) {
                    DevicesView()
                        .withRoutes()
                }
            }
            Tab("Wi-Fi", systemImage: "wifi", value: Navigator.Tab.wifi) {
                NavigationStack(path: $navigator.wifiPath) {
                    WiFiView()
                        .withRoutes()
                }
            }
            Tab("More", systemImage: "ellipsis.circle", value: Navigator.Tab.more) {
                NavigationStack(path: $navigator.morePath) {
                    MoreView()
                        .withRoutes()
                }
            }
        }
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
    /// The screens a tab can push (`Route`). They and the tab's own screen have the connection banner.
    func withRoutes() -> some View {
        withBanner()
            .navigationDestination(for: Route.self) { route in
                Group {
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
                .withBanner()
            }
    }

    /// The connection banner (01 › *Connection states*) at the top of a screen, under its navigation bar. Above the
    /// tabs or a navigation stack, it covers the navigation bar's buttons; as a `safeAreaBar` (iOS 26), it blurs the
    /// large title. From iOS 26, connecting shows under the screen's title instead (`ConnectionStatus`).
    func withBanner() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            ConnectionBanner()
        }
        .modifier(ConnectionStatus())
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

/// A window above the app's, for App lock and the privacy cover: it covers sheets too, which an overlay doesn't.
@MainActor
final class CoverWindow {
    private var window: UIWindow?

    func show(_ content: some View) {
        guard
            let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState != .unattached })
        else { return }
        let window = window ?? UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: AnyView(content))
        window.isHidden = false
        self.window = window
    }

    func hide() {
        window?.isHidden = true
        window = nil
    }
}

#Preview("Restarting") {
    RestartingView {}
}
