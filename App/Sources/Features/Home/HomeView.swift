import InternetBoxKit
import LiveMetrics
import SwiftUI

/// Home (01 › Home): is everything OK? The status line, alerts, the devices, Wi-Fi and router at a glance, and quick
/// actions.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(RouterStore.self) private var router
    @Environment(\.advancedMode) private var advancedMode

    var body: some View {
        List {
            if app.showsVPNTip {
                VPNTip()
            }
            StatusSection()
            AlertsSection()
            InternetNow()
            DevicesSummary()
            WiFiSummary()
            RouterSummary()
            QuickActions()
        }
        .listSectionSpacing(.compact)
        .navigationTitle(router.name)
        .refreshing {
            await router.refresh()
            if advancedMode { await router.more.loadHomeAlerts() }
        }
        // (A) The DMZ and UPnP, for the alerts.
        .task(id: advancedMode) {
            if advancedMode { await router.more.loadHomeAlerts() }
        }
        .watchLive([.internetHistory, .health])
    }
}

/// "Internet is working", the connection type, the public IP address and the uptime.
private struct StatusSection: View {
    @Environment(RouterStore.self) private var router

    var body: some View {
        Section {
            let status = Status(router)
            if status.isUnreachable {
                StatusLabel(status: status)
            } else {
                StatusLabel(status: status)
                    .loadState(router.wan)
            }
            LoadedRows(router.wan, retry: { await router.refresh() }) {
                if let wan = router.wan.value {
                    if let line = Words.line(wan, capabilities: router.capabilities) {
                        LabeledContent("Connection", value: line)
                    }
                    if let address = wan.ipAddress, !address.isEmpty, address != "0.0.0.0" {
                        CopyableRow(title: "Public IP address", value: address)
                    }
                } else {
                    LabeledContent("Connection", value: "Fibre")
                    LabeledContent("Public IP address", value: "203.0.113.1")
                }
            }
            // A TimelineView is a row even when it shows nothing.
            if router.uptime() != nil {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    LabeledContent(
                        "Router",
                        value: String(localized: "Running for \(Words.duration(router.uptime(at: context.date) ?? 0))"))
                }
                .loadState(router.info)
            }
        } footer: {
            UpdatedLabel(date: router.wan.updated)
        }
    }

    /// The status line (01 › Home).
    struct Status {
        var title: LocalizedStringKey
        var symbol: String
        var level: StatusLevel
        /// The router can't be reached now: this isn't what it last said.
        var isUnreachable = false

        @MainActor
        init(_ router: RouterStore) {
            switch router.state {
            case .notAtHome, .busy, .reconnecting, .restarting:
                self.init(title: "Can't reach your router", symbol: "wifi.slash", level: .unknown)
                isUnreachable = true
            default:
                switch router.wan.value?.isConnected {
                case true?:
                    self.init(title: "Internet is working", symbol: "checkmark.circle.fill", level: .good)
                case false?:
                    self.init(title: "No internet connection", symbol: "xmark.circle.fill", level: .bad)
                case nil:
                    // The placeholder while it loads; afterwards the read failed, or the router doesn't say.
                    if router.wan.isPlaceholder {
                        self.init(title: "Internet is working", symbol: "checkmark.circle.fill", level: .good)
                    } else {
                        self.init(
                            title: "Can't tell whether the internet works", symbol: "questionmark.circle",
                            level: .unknown)
                    }
                }
            }
        }

        init(title: LocalizedStringKey, symbol: String, level: StatusLevel) {
            self.title = title
            self.symbol = symbol
            self.level = level
        }
    }
}

private struct StatusLabel: View {
    var status: StatusSection.Status

    var body: some View {
        Label {
            Text(status.title)
                .font(.title3.weight(.semibold))
        } icon: {
            Image(systemName: status.symbol)
                .foregroundStyle(status.level.color)
                .accessibilityHidden(true)
        }
        .accessibilityIdentifier("status")
    }
}

/// Alerts, only when there are any (01 › Home).
private struct AlertsSection: View {
    @Environment(Navigator.self) private var navigator
    @Environment(RouterStore.self) private var router
    @Environment(\.advancedMode) private var advancedMode

    var body: some View {
        let alerts = router.alerts(advanced: advancedMode)
        if !alerts.isEmpty {
            Section("Alerts") {
                ForEach(alerts) { alert in
                    switch alert.kind {
                    case .restarted:
                        NavigationLink(value: Route.router) { AlertRow(alert: alert) }
                    case .weakFibre:
                        NavigationLink(value: Route.internet) { AlertRow(alert: alert) }
                    case .dmz, .upnp:
                        NavigationLink(value: Route.security) { AlertRow(alert: alert) }
                    case .conflict(let address):
                        OpeningRow {
                            navigator.showDevices(search: address)
                        } label: {
                            AlertRow(alert: alert)
                        }
                    case .blocked:
                        OpeningRow {
                            navigator.showDevices(filter: .blocked)
                        } label: {
                            AlertRow(alert: alert)
                        }
                    case .wifiOff:
                        OpeningRow {
                            navigator.tab = .wifi
                        } label: {
                            AlertRow(alert: alert)
                        }
                    }
                }
            }
        }
    }
}

private struct AlertRow: View {
    var alert: HomeAlert

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.title)
                if let detail = alert.detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: alert.symbol)
                .foregroundStyle(alert.level.color)
        }
    }
}

/// ↓ and ↑ now, with the last 15 minutes as a small chart, from the router's history read every 30 s (01 › Home,
/// 04 › *Home*). Tap: Live.
private struct InternetNow: View {
    @Environment(Navigator.self) private var navigator
    @Environment(LiveStore.self) private var live
    @Environment(RouterStore.self) private var router

    /// The history is read every 30 s: its figure lasts for 3 reads.
    static let maxAge: TimeInterval = 90

    var body: some View {
        let now = Date.now
        let series = live.snapshot.internet
        let speed = series.currentSpeed(now: now, maxAge: Self.maxAge)
        let start = now.addingTimeInterval(-15 * 60)
        let points = series.speeds().filter { $0.date >= start }
        if router.state.allowsReads, !live.snapshot.unavailable.contains(.internetHistory) {
            Section {
                OpeningRow {
                    navigator.tab = .live
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        SummaryRow(title: "Internet now", systemImage: "arrow.up.arrow.down") {
                            Text(speed.map(Words.speeds) ?? "↓ – ↑ –")
                                .monospacedDigit()
                        }
                        SpeedChart(points: points, domain: start...now, height: 56, isCompact: true)
                    }
                }
                .redacted(reason: speed == nil && points.isEmpty ? .placeholder : [])
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Internet now")
                .accessibilityValue(speed.map(Words.spokenSpeeds) ?? "")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("internetNow")
            }
        }
    }
}

/// "13 connected · 4 on Wi-Fi, 9 wired", and the devices that are new since the list was last shown.
private struct DevicesSummary: View {
    @Environment(Navigator.self) private var navigator
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        Section {
            OpeningRow {
                navigator.showDevices()
            } label: {
                SummaryRow(title: "Devices", systemImage: "laptopcomputer.and.iphone") {
                    if devices.list.value != nil || devices.list.isPlaceholder {
                        let connected = devices.connected
                        Text(
                            "\(connected.count) connected · \(connected.filter(\.isOnWiFi).count) on Wi-Fi, \(connected.filter(\.isWired).count) wired"
                        )
                        let new = devices.newSinceLastLook.count
                        if new > 0 {
                            Text("\(new) new since you last looked")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
            .loadState(devices.list)
            .accessibilityIdentifier("devicesSummary")
            CouldntUpdate(loaded: devices.list) { await devices.refresh() }
        }
    }
}

/// "Wi-Fi on · Guest off", and the guest Wi-Fi's switch.
private struct WiFiSummary: View {
    @Environment(Navigator.self) private var navigator
    @Environment(WiFiStore.self) private var wifi
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        Section {
            OpeningRow {
                navigator.tab = .wifi
            } label: {
                SummaryRow(title: "Wi-Fi", systemImage: "wifi") {
                    if let state {
                        Text(state)
                    }
                }
            }
            .loadState(wifi.summary)
            .accessibilityIdentifier("wifiSummary")
            if SectionLook(wifi.guest, isOffline: isOffline).showsRows {
                GuestSwitch()
                    .loadState(wifi.guest)
            }
            CouldntUpdate(loaded: wifi.summary) { await wifi.refresh() }
        }
    }

    private var state: String? {
        guard let on = wifi.isOn else {
            return wifi.summary.isPlaceholder
                ? "\(String(localized: "Wi-Fi on")) · \(String(localized: "Guest off"))" : nil
        }
        let guestOn = wifi.isGuestOn.map { $0 ? String(localized: "Guest on") : String(localized: "Guest off") }
        return [on ? String(localized: "Wi-Fi on") : String(localized: "Wi-Fi off"), guestOn].compactMap(\.self)
            .joined(separator: " · ")
    }
}

/// The router's health (01 › Home): the processor with "Normal" or "Busy" and the hottest temperature with "Normal"
/// or "Hot" (08 › Q7), and memory in use, from Live (S8, S10) when it has them. Tap: Router health.
private struct RouterSummary: View {
    @Environment(RouterStore.self) private var router
    @Environment(LiveStore.self) private var live

    var body: some View {
        let snapshot = live.snapshot
        Section {
            NavigationLink(value: Route.routerHealth) {
                SummaryRow(title: "Router", systemImage: "wifi.router") {
                    Text(Words.model(router.info.value?.modelName))
                    if let processor = HealthRows.processor(snapshot, now: .now) {
                        Text("Processor: \(processor)")
                    }
                    if let sensors = snapshot.temperatures ?? router.sensors.value,
                        let hottest = sensors.hottest?.celsius
                    {
                        let level = TemperatureLevel(sensors: sensors, mitigation: router.mitigation.value)
                        Text("Temperature: \(Words.temperatureLevel(level)), \(Words.celsius(hottest))")
                    }
                    if let used = snapshot.systemInfo?.memoryUsedFraction ?? router.memory.value?.usedFraction {
                        Text("Memory: \(Words.percent(used)) used")
                    }
                }
            }
            .loadState(router.info)
            .accessibilityIdentifier("routerSummary")
        }
    }
}

/// *Speed test*, *Share Wi-Fi* and *Restart router* (01 › Home).
private struct QuickActions: View {
    @Environment(RouterStore.self) private var router
    @Environment(WiFiStore.self) private var wifi

    var body: some View {
        Section("Quick actions") {
            if router.capabilities?.has("speedtest.status") != false {
                NavigationLink(value: Route.speedTest) {
                    Label("Speed test", systemImage: "gauge.with.needle")
                }
            }
            if !wifi.homeCards.isEmpty {
                ShareWiFiButton(card: wifi.homeCards.first)
                    .loadState(wifi.summary)
            }
            RestartButton()
        }
    }
}

/// The one-time tip after onboarding (01 › Onboarding).
private struct VPNTip: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Section {
            HStack(alignment: .top) {
                Button {
                    app.dismissVPNTip()
                    navigator.open(.remoteAccess)
                } label: {
                    Label("Away from home? Set up a VPN in More › Remote access.", systemImage: "lock.shield")
                        .foregroundStyle(.primary)
                }
                Spacer()
                Button("Close", systemImage: "xmark") { app.dismissVPNTip() }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            HomeView()
                .withRoutes()
        }
    }
}
