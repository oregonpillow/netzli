import Charts
import InternetBoxKit
import LiveMetrics
import SwiftUI

/// Live (01 › Live): what the network is doing right now (*Now*), and how much each Wi-Fi device has used (*Usage*).
struct LiveView: View {
    @Environment(RouterStore.self) private var router
    @Environment(\.listSelection) private var selection
    @Environment(\.advancedMode) private var advancedMode
    @State private var page = Page.now

    enum Page: Hashable {
        case now, usage
    }

    var body: some View {
        Group {
            if router.state == .notAtHome {
                // Live keeps nothing on the phone (01 › *When something's missing*).
                ContentUnavailableView {
                    Label("Can't reach your router", systemImage: "wifi.slash")
                } description: {
                    Text("Live needs your home network or your VPN.")
                }
            } else {
                List(selection: selection) {
                    Section {
                        Picker("Show", selection: $page) {
                            Text("Now").tag(Page.now)
                            Text("Usage").tag(Page.usage)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                    switch page {
                    case .now:
                        InternetSection()
                        BreakdownSection()
                        TopDevicesSection()
                        HealthSection()
                        if advancedMode {
                            RadiosSection()
                        }
                    case .usage:
                        UsageSections()
                    }
                }
                .refreshing { await router.devices.refresh() }
            }
        }
        .navigationTitle("Live")
        .watchLive(page == .now ? Self.topics(advanced: advancedMode) : [])
    }

    /// What Live › Now shows (04 › What each view uses).
    static func topics(advanced: Bool) -> Set<LiveTopic> {
        var topics: Set<LiveTopic> = [.internet, .networks, .wifiDevices, .ports, .health]
        if advanced { topics.insert(.radios) }
        return topics
    }
}

/// ↓ and ↑ now in large type, and a chart with the router's last ~16 minutes, extended while Live is open.
private struct InternetSection: View {
    @Environment(LiveStore.self) private var live

    var body: some View {
        let snapshot = live.snapshot
        let now = Date.now
        let points = snapshot.internet.speeds()
        let speed = snapshot.internet.currentSpeed(now: now)
        if !snapshot.unavailable.isSuperset(of: [.internetHistory, .internetCounters]) {
            Section {
                SpeedFigures(speed: speed)
                    .accessibilityIdentifier("internetNow")
                SpeedChart(points: points, domain: live.internetDomain(now: now))
            } header: {
                Text("Internet")
            } footer: {
                Text(Words.liveEvery(snapshot.pace.internetInterval))
            }
            .redacted(reason: points.isEmpty && speed == nil ? .placeholder : [])
        }
    }
}

/// Wired, each band of the main Wi-Fi, and guest Wi-Fi: a stacked chart of their downloads and a list of their
/// speeds now, with filters (01 › Live, *Breakdown*).
private struct BreakdownSection: View {
    @Environment(LiveStore.self) private var live
    @State private var filter = BreakdownFilter.all

    var body: some View {
        let snapshot = live.snapshot
        let now = Date.now
        let breakdown = snapshot.breakdown(now: now)
        let filters = BreakdownFilter.available(for: breakdown.map(\.part))
        let shown = breakdown.filter { filter.includes($0.part) }
        let chart = snapshot.breakdownChart(shown.map(\.part), now: now, step: snapshot.pace.networksInterval)
        Section {
            FilterChips(selection: $filter, filters: filters)
            BreakdownChart(
                points: chart, parts: breakdown.map(\.part),
                domain: LiveStore.domain(from: chart.first?.date, now: now))
            ForEach(shown, id: \.part) { row in
                switch row.part {
                case .wired:
                    NavigationLink(value: Route.ports) { BreakdownRow(part: row.part, speed: row.speed) }
                case .wifi(let band):
                    NavigationLink(value: Route.band(band)) { BreakdownRow(part: row.part, speed: row.speed) }
                case .guest:
                    BreakdownRow(part: row.part, speed: row.speed)
                }
            }
        } header: {
            Text("Breakdown")
        } footer: {
            Text(
                "Downloads since you opened Live. Wired includes traffic inside your home, e.g. from a NAS to a TV, so the parts can add up to more than the internet."
            )
        }
        .onChange(of: filters) { _, filters in
            if !filters.contains(filter) { filter = .all }
        }
    }
}

/// The breakdown's filters: All · Wired · Wi-Fi · 2.4 · 5 · 6 · Guest, for the parts the router has.
enum BreakdownFilter: Hashable {
    case all, wired, wifi, guest
    case band(WiFiBand)

    static func available(for parts: [LiveSnapshot.Part]) -> [BreakdownFilter] {
        let bands = parts.compactMap { part -> WiFiBand? in
            if case .wifi(let band) = part { return band }
            return nil
        }
        var filters: [BreakdownFilter] = [.all]
        if parts.contains(.wired) { filters.append(.wired) }
        if !bands.isEmpty { filters.append(.wifi) }
        if bands.count > 1 { filters += bands.map(BreakdownFilter.band) }
        if parts.contains(.guest) { filters.append(.guest) }
        return filters
    }

    func includes(_ part: LiveSnapshot.Part) -> Bool {
        switch (self, part) {
        case (.all, _), (.wired, .wired), (.wifi, .wifi), (.guest, .guest): true
        case (.band(let band), .wifi(let other)): band == other
        default: false
        }
    }

    var name: String {
        switch self {
        case .all: String(localized: "All")
        case .wired: String(localized: "Wired")
        case .wifi: String(localized: "Wi-Fi")
        case .guest: String(localized: "Guest")
        case .band(.twoPointFourGHz): String(localized: "2.4", comment: "Filter: the Wi-Fi 2.4 GHz band")
        case .band(.fiveGHz): String(localized: "5", comment: "Filter: the Wi-Fi 5 GHz band")
        case .band(.sixGHz): String(localized: "6", comment: "Filter: the Wi-Fi 6 GHz band")
        }
    }

    /// What VoiceOver reads: a band's frequency, e.g. "2.4 GHz".
    var spokenName: String {
        if case .band(let band) = self { return Words.band(band) }
        return name
    }
}

/// A row of small buttons, one for each filter, the chosen one filled.
private struct FilterChips: View {
    @Binding var selection: BreakdownFilter
    var filters: [BreakdownFilter]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(filters, id: \.self) { filter in
                    Group {
                        if filter == selection {
                            Button(filter.name) { selection = filter }
                                .buttonStyle(.borderedProminent)
                                .accessibilityAddTraits(.isSelected)
                        } else {
                            Button(filter.name) { selection = filter }
                                .buttonStyle(.bordered)
                        }
                    }
                    .accessibilityLabel(filter.spokenName)
                }
            }
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }
}

/// The parts' downloads over time, stacked.
private struct BreakdownChart: View {
    var points: [LiveSnapshot.PartPoint]
    /// Every part the router has, for colours that stay the same whatever the filter.
    var parts: [LiveSnapshot.Part]
    var domain: ClosedRange<Date>
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                AreaMark(
                    x: .value("Time", point.date), y: .value("Download", point.speed.down),
                    series: .value("Part", "\(Words.part(point.part)) \(point.segment)"), stacking: .standard
                )
                .foregroundStyle(by: .value("Part", Words.part(point.part)))
            }
        }
        .chartForegroundStyleScale(domain: parts.map(Words.part), range: parts.map(Self.color))
        // At the accessibility text sizes the legend doesn't fit the width. The rows under the chart show each part's
        // colour with its name.
        .chartLegend(dynamicTypeSize.isAccessibilitySize ? .hidden : .automatic)
        .chartXScale(domain: domain)
        .chartXAxis { ChartTimes.marks(in: domain) }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                if let speed = value.as(Double.self) {
                    AxisValueLabel { Text(Words.axisSpeed(speed)) }
                }
            }
        }
        .frame(height: 140)
        .chartTextSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Downloads by part, over time")
        .accessibilityChartDescriptor(
            ChartDescription(
                title: String(localized: "Downloads by part, over time"), summary: nil,
                valueTitle: String(localized: "Download"), format: { Words.speed($0) },
                lines: parts.map { part in
                    .init(
                        name: Words.part(part),
                        points: points.filter { $0.part == part }.map { ($0.date, $0.speed.down) })
                }
                .filter { !$0.points.isEmpty }))
    }

    static func color(_ part: LiveSnapshot.Part) -> Color {
        switch part {
        case .wired: .indigo
        case .wifi(.twoPointFourGHz): .teal
        case .wifi(.fiveGHz): .blue
        case .wifi(.sixGHz): .purple
        case .guest: .pink
        }
    }
}

private struct BreakdownRow: View {
    var part: LiveSnapshot.Part
    var speed: Speed?

    var body: some View {
        LabeledContent {
            SpeedLabel(speed: speed)
        } label: {
            Label {
                Text(Words.part(part))
            } icon: {
                Image(systemName: "circle.fill")
                    .foregroundStyle(BreakdownChart.color(part))
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The devices and ports using the network most right now (01 › Live, *Top devices*): Wi-Fi devices, the guest Wi-Fi's
/// too, and ports, named after their device when it's alone there.
private struct TopDevicesSection: View {
    @Environment(LiveStore.self) private var live
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        let snapshot = live.snapshot
        let users = Array(snapshot.topUsers(now: .now).prefix(10))
        let connected = devices.connectedMACs
        let shared = users.contains { item in
            if case .port(let name) = item.user {
                return snapshot.devices(behind: name, connected: connected).count > 1
            }
            return false
        }
        Section {
            if users.isEmpty {
                Text("No traffic measured yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(users, id: \.user) { item in
                switch item.user {
                case .wifi(let mac):
                    NavigationLink(value: Route.device(mac)) {
                        LiveDeviceRow(
                            symbol: DeviceIcons.symbol(for: devices.device(mac)?.type), name: name(of: mac),
                            detail: detail(snapshot.station(mac), in: snapshot), speed: item.speed)
                    }
                case .port(let port):
                    PortRow(
                        port: port, macs: snapshot.devices(behind: port, connected: connected), speed: item.speed)
                }
            }
        } header: {
            Text("Top devices")
        } footer: {
            if shared {
                Text("The router measures traffic per port, not per wired device.")
            }
        }
    }

    private func name(of mac: String) -> String {
        devices.device(mac).map(DeviceRow.name) ?? mac
    }

    /// "Guest Wi-Fi", or the main Wi-Fi's band.
    private func detail(_ station: LiveSnapshot.Station?, in snapshot: LiveSnapshot) -> String? {
        guard let station else { return nil }
        if snapshot.isOnGuestWiFi(station) { return String(localized: "Guest Wi-Fi") }
        return station.band.map { String(localized: "Wi-Fi \(Words.band($0))") }
    }
}

/// A port in *Top devices*: its device when it's alone there; otherwise the port, which lists its devices.
private struct PortRow: View {
    var port: String
    var macs: [String]
    var speed: Speed
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        if macs.count == 1, let mac = macs.first {
            NavigationLink(value: Route.device(mac)) {
                LiveDeviceRow(
                    symbol: DeviceIcons.symbol(for: devices.device(mac)?.type),
                    name: devices.device(mac).map(DeviceRow.name) ?? mac,
                    detail: String(localized: "Ethernet · \(port)"), speed: speed)
            }
        } else {
            DisclosureGroup {
                ForEach(macs, id: \.self) { mac in
                    NavigationLink(value: Route.device(mac)) {
                        Label {
                            Text(devices.device(mac).map(DeviceRow.name) ?? mac)
                        } icon: {
                            Image(systemName: DeviceIcons.symbol(for: devices.device(mac)?.type))
                        }
                    }
                }
            } label: {
                LiveDeviceRow(
                    symbol: "cable.connector", name: port,
                    detail: String(localized: "\(macs.count) devices"), speed: speed)
            }
        }
    }
}

/// The router's processor, memory, load and temperatures now (01 › Live, *Router health*).
private struct HealthSection: View {
    @Environment(LiveStore.self) private var live
    @Environment(RouterStore.self) private var router

    var body: some View {
        Section("Router") {
            NavigationLink(value: Route.routerHealth) {
                VStack(spacing: 6) {
                    HealthRows(snapshot: live.snapshot, router: router)
                }
            }
            .accessibilityIdentifier("routerHealth")
        }
    }
}

/// The processor with "Normal" or "Busy", each core, memory, load and the hottest temperature.
struct HealthRows: View {
    var snapshot: LiveSnapshot
    var router: RouterStore
    var showsCores = true

    var body: some View {
        let now = Date.now
        LabeledContent("Processor", value: Self.processor(snapshot, now: now) ?? "–")
        if showsCores, snapshot.cpuBusy.current(now: now) != nil, let cores = snapshot.cpu?.cores,
            !cores.isEmpty
        {
            LabeledContent(
                "Cores",
                value: cores.compactMap(\.busy).map { Words.percent(Double($0) / 100) }
                    .formatted(.list(type: .and, width: .narrow)))
        }
        if let used = snapshot.systemInfo?.memoryUsedFraction ?? router.memory.value?.usedFraction {
            LabeledContent("Memory", value: String(localized: "\(Words.percent(used)) used"))
        }
        if let load = snapshot.systemInfo?.load1 {
            LabeledContent("Load", value: Words.load(load))
        }
        if let sensors = snapshot.temperatures ?? router.sensors.value, let hottest = sensors.hottest?.celsius {
            let level = TemperatureLevel(sensors: sensors, mitigation: router.mitigation.value)
            LabeledContent(
                "Temperature", value: "\(Words.celsius(hottest)) · \(Words.temperatureLevel(level))")
        }
    }

    /// "9 % · Normal", or "Busy" (08 › Q7), from the latest `cpu` event; nil before the first one.
    static func processor(_ snapshot: LiveSnapshot, now: Date) -> String? {
        guard let busy = snapshot.cpuBusy.current(now: now) else { return nil }
        let word = snapshot.isBusy(now: now) ? String(localized: "Busy") : String(localized: "Normal")
        return "\(Words.percent(busy / 100)) · \(word)"
    }
}

/// (A) Each radio's channel, how busy the channel is, interference and noise (01 › Live). Each opens its radio's
/// screen.
private struct RadiosSection: View {
    @Environment(LiveStore.self) private var live

    var body: some View {
        let radios = live.snapshot.radios.sorted {
            ($0.value.band?.rawValue ?? $0.key) < ($1.value.band?.rawValue ?? $1.key)
        }
        if !radios.isEmpty {
            Section("Wi-Fi radios") {
                ForEach(radios, id: \.key) { name, radio in
                    if let band = radio.band {
                        NavigationLink(value: Route.radio(band)) {
                            row(name: name, radio: radio)
                        }
                    } else {
                        row(name: name, radio: radio)
                    }
                }
            }
        }
    }

    private func row(name: String, radio: RadioStatus) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(radio.band.map { String(localized: "Wi-Fi \(Words.band($0))") } ?? name)
            Text(Self.details(radio))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// "Channel 36 · 12 % busy · 3 % interference · −95 dBm noise".
    static func details(_ radio: RadioStatus) -> String {
        var parts: [String] = []
        if let channel = radio.channel { parts.append(String(localized: "Channel \(channel)")) }
        if let load = radio.channelLoad { parts.append(String(localized: "\(Words.percent(Double(load) / 100)) busy")) }
        if let interference = radio.interference {
            parts.append(String(localized: "\(Words.percent(Double(interference) / 100)) interference"))
        }
        if let noise = radio.noiseDBm { parts.append(String(localized: "\(Words.dBm(noise)) noise")) }
        return parts.joined(separator: " · ")
    }
}

#Preview("Now") {
    DemoPreview {
        NavigationStack {
            LiveView()
                .withRoutes()
        }
    }
}

#Preview("Now, Advanced") {
    DemoPreview(advanced: true) {
        NavigationStack {
            LiveView()
                .withRoutes()
        }
    }
}
