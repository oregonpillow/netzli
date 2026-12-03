import Charts
import InternetBoxKit
import LiveMetrics
import SwiftUI

/// Live › Usage (01 › Live): how much each Wi-Fi device received and sent over the last day, week and month, from the
/// router's totals (04 › Sources, S13).
struct UsageSections: View {
    @Environment(DevicesStore.self) private var devices
    @State private var period = UsagePeriod.day

    var body: some View {
        let rows = period.rows(devices.all)
        let largest = rows.map { $0.amount.rxBytes + $0.amount.txBytes }.max() ?? 0
        Section {
            Picker("Period", selection: $period) {
                ForEach(UsagePeriod.allCases, id: \.self) { period in
                    Text(period.name).tag(period)
                }
            }
            .pickerStyle(.segmented)
            LoadedRows(devices.list, retry: { await devices.refresh() }) {
                if rows.isEmpty, devices.list.value != nil {
                    Text("No Wi-Fi device used data then.")
                        .foregroundStyle(.secondary)
                }
                ForEach(rows, id: \.mac) { row in
                    NavigationLink(value: Route.device(row.mac)) {
                        UsageRow(device: row.device, amount: row.amount, largest: largest)
                    }
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("The router updates these totals every 10 minutes.")
                Text("The router doesn't count data for wired devices.")
                UpdatedLabel(date: devices.list.updated)
            }
        }
    }
}

/// A period of Live › Usage: the router's totals for the last day, week and month.
enum UsagePeriod: CaseIterable, Hashable {
    case day, week, month

    var name: String {
        switch self {
        case .day: String(localized: "Day")
        case .week: String(localized: "Week")
        case .month: String(localized: "Month")
        }
    }

    func amount(of usage: UsageTotals?) -> UsageTotals.Amount? {
        switch self {
        case .day: usage?.day
        case .week: usage?.week
        case .month: usage?.month
        }
    }

    /// The devices that used data in the period, the most first.
    func rows(_ devices: [DeviceSummary]) -> [(mac: String, device: DeviceSummary, amount: UsageTotals.Amount)] {
        devices.compactMap { device in
            guard let mac = device.mac, let amount = amount(of: device.usage), amount.rxBytes + amount.txBytes > 0
            else { return nil }
            return (mac, device, amount)
        }
        .sorted { ($0.amount.rxBytes + $0.amount.txBytes, $1.mac) > ($1.amount.rxBytes + $1.amount.txBytes, $0.mac) }
    }
}

/// A device's name and its data used, as a bar: ↓ downloaded, then ↑ uploaded.
private struct UsageRow: View {
    var device: DeviceSummary
    var amount: UsageTotals.Amount
    var largest: Int64
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let counters = CounterSource.usageTotals.counters(amount)
        // At the accessibility text sizes, the amounts go under the name, which then has the width.
        let isLarge = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: DeviceIcons.symbol(for: device.type))
                    .foregroundStyle(.tint)
                    .frame(width: isLarge ? nil : 28)
                    .accessibilityHidden(true)
                Text(DeviceRow.name(device))
                    .lineLimit(isLarge ? nil : 1)
                if !isLarge {
                    Spacer(minLength: 8)
                    amounts
                }
            }
            if isLarge {
                amounts
            }
            Chart {
                BarMark(xStart: .value("Start", 0), xEnd: .value("Downloaded", Double(counters.down)))
                    .foregroundStyle(SpeedChart.downloadColor)
                BarMark(
                    xStart: .value("Start", Double(counters.down)),
                    xEnd: .value("Uploaded", Double(counters.down + counters.up))
                )
                .foregroundStyle(SpeedChart.uploadColor)
            }
            .chartXScale(domain: 0...Double(max(largest, 1)))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 6)
            .padding(.leading, 40)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DeviceRow.name(device))
        .accessibilityValue(Words.spokenAmounts(amount))
    }

    private var amounts: some View {
        Text(Words.amounts(amount))
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
    }
}

/// The devices on a band of the main Wi-Fi, with their speeds, signal and link rate (01 › Live).
struct BandView: View {
    let band: WiFiBand
    @Environment(LiveStore.self) private var live
    @Environment(DevicesStore.self) private var devices
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let snapshot = live.snapshot
        let now = Date.now
        let total = snapshot.breakdown(now: now).first { $0.part == .wifi(band) }?.speed
        // The band's main Wi-Fi, as its total: the guest Wi-Fi is a part of its own (04 › What each view uses).
        let stations = snapshot.stations.values.filter {
            $0.band == band && $0.stats.isActive && !snapshot.isOnGuestWiFi($0)
        }
        .map { (station: $0, speed: $0.traffic.currentSpeed(now: now)) }
        .sorted {
            (($0.speed?.down ?? -1) + ($0.speed?.up ?? 0), $1.station.stats.mac)
                > (($1.speed?.down ?? -1) + ($1.speed?.up ?? 0), $0.station.stats.mac)
        }
        List {
            Section {
                SpeedFigures(speed: total)
            } footer: {
                Text(Words.liveEvery(snapshot.pace.networksInterval))
            }
            Section {
                if stations.isEmpty {
                    Text("No device is on this band now.")
                        .foregroundStyle(.secondary)
                }
                ForEach(stations, id: \.station.stats.mac) { item in
                    let mac = item.station.stats.mac
                    NavigationLink(value: Route.device(mac)) {
                        LiveDeviceRow(
                            symbol: DeviceIcons.symbol(for: devices.device(mac)?.type),
                            name: devices.device(mac).map(DeviceRow.name) ?? mac,
                            detail: Self.details(item.station.stats, whole: !dynamicTypeSize.isAccessibilitySize),
                            speed: item.speed)
                    }
                }
            } header: {
                Text("Devices")
            } footer: {
                Text(Words.liveEvery(snapshot.pace.stationsInterval))
            }
        }
        .navigationTitle(String(localized: "Wi-Fi \(Words.band(band))"))
        .navigationBarTitleDisplayMode(.inline)
        .watchLive([.wifiDevices, .networks])
    }

    /// "Excellent signal · Link 600 Mbit/s": the signal, and the link's rate towards the device. A line breaks only
    /// between the two, after the dot; with `whole` false, as at the accessibility text sizes where neither fits a
    /// line, inside them too.
    static func details(_ stats: StationStats, whole: Bool = true) -> String {
        var parts: [String] = []
        if let quality = stats.signalQuality { parts.append(String(localized: "\(Words.signal(quality)) signal")) }
        if let rate = stats.downlinkRateKbps, rate > 0 {
            parts.append(String(localized: "Link \(Words.bitRate(kbps: rate))"))
        }
        return parts.map { whole ? $0.replacingOccurrences(of: " ", with: "\u{00A0}") : $0 }
            .joined(separator: "\u{00A0}· ")
    }
}

/// The router's Ethernet ports: their links, devices and speeds (01 › Live, *Breakdown*: Wired).
struct PortsView: View {
    @Environment(LiveStore.self) private var live
    @Environment(RouterStore.self) private var router

    var body: some View {
        let snapshot = live.snapshot
        let now = Date.now
        let names = router.capabilities?.ethernetPorts ?? snapshot.ports.keys.sorted()
        List {
            Section {
                ForEach(names, id: \.self) { name in
                    let port = snapshot.ports[name]
                    NavigationLink(value: Route.port(name)) {
                        LiveDeviceRow(
                            symbol: "cable.connector", name: name,
                            detail: port?.status.map { Words.portLink($0) ?? String(localized: "Not connected") },
                            speed: port?.traffic.currentSpeed(now: now))
                    }
                }
            } footer: {
                Text("The router measures traffic per port, every 15 s.")
            }
        }
        .navigationTitle("Ports")
        .navigationBarTitleDisplayMode(.inline)
        .watchLive([.ports])
    }
}

/// A port (01 › Live, *Port*): its link, its traffic over the last ~18 minutes, and the devices behind it.
struct PortView: View {
    let name: String
    @Environment(LiveStore.self) private var live
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        let snapshot = live.snapshot
        let now = Date.now
        let port = snapshot.ports[name.uppercased()]
        let points = port?.traffic.speeds() ?? []
        let connected = devices.connectedMACs
        let macs = snapshot.devices(behind: name, connected: nil)
            .sorted { (connected?.contains($0) == true ? 0 : 1, $0) < (connected?.contains($1) == true ? 0 : 1, $1) }
        List {
            Section {
                LabeledContent(
                    "Link",
                    value: port?.status.map { Words.portLink($0) ?? String(localized: "Not connected") } ?? "–")
            }
            Section {
                SpeedFigures(speed: port?.traffic.currentSpeed(now: now))
                SpeedChart(points: points)
            } header: {
                Text("Traffic")
            } footer: {
                Text("From the router, every 15 s.")
            }
            .redacted(reason: port == nil ? .placeholder : [])
            if !macs.isEmpty {
                Section {
                    ForEach(macs, id: \.self) { mac in
                        NavigationLink(value: Route.device(mac)) {
                            DeviceRow(device: devices.device(mac) ?? Self.unknown(mac), badges: [])
                        }
                    }
                } header: {
                    Text("Devices")
                } footer: {
                    if (connected.map { macs.filter($0.contains).count } ?? macs.count) > 1 {
                        Text("The router measures traffic per port, not per wired device.")
                    }
                }
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .watchLive([.ports])
    }

    /// A device the router lists behind the port but not among its devices.
    static func unknown(_ mac: String) -> DeviceSummary {
        DeviceSummary(json: ["Key": .string(mac), "Active": false])
    }
}

/// The router's processor, load, memory and temperatures, as gathered while the app is open (01 › Live).
struct RouterHealthView: View {
    @Environment(LiveStore.self) private var live
    @Environment(RouterStore.self) private var router

    var body: some View {
        let snapshot = live.snapshot
        let now = Date.now
        let (cpu, load, memory) = (snapshot.cpuBusy.chart(), snapshot.load.chart(), snapshot.memory.chart())
        // The same times on every chart: since the first reading.
        let start = [cpu.first?.date, load.first?.date, memory.first?.date].compactMap(\.self).min()
        let times = LiveStore.domain(from: start, now: now)
        List {
            Section {
                HealthRows(snapshot: snapshot, router: router)
            } footer: {
                Text("Gathered while Netzli is open. Netzli keeps nothing once you leave.")
            }
            Section {
                ReadingChart(
                    points: cpu, label: "Processor", format: { Words.percent($0 / 100) }, domain: 0...100,
                    times: times, empty: "The first reading can take up to 2 minutes.")
            } header: {
                Text("Processor")
            } footer: {
                Text("The router sends this every 2 minutes.")
            }
            Section {
                ReadingChart(
                    points: load, label: "Load", format: { $0.formatted(.number.precision(.fractionLength(0...2))) },
                    times: times)
            } header: {
                Text("Load")
            } footer: {
                Text("How many tasks wait for the processor, on average over a minute. Every 5 s.")
            }
            Section {
                ReadingChart(
                    points: memory, label: "Memory", format: Words.percent, domain: 0...1, times: times)
            } header: {
                Text("Memory")
            } footer: {
                Text("Every 5 s.")
            }
            if let sensors = snapshot.temperatures ?? router.sensors.value, !sensors.isEmpty {
                Section("Temperatures") {
                    ForEach(sensors.filter { $0.isEnabled && $0.celsius != nil }, id: \.name) { sensor in
                        LabeledContent(
                            Words.sensor(sensor.name, capabilities: router.capabilities),
                            value: Words.celsius(sensor.celsius ?? 0))
                    }
                }
            }
        }
        .navigationTitle("Router health")
        .navigationBarTitleDisplayMode(.inline)
        .watchLive([.health])
    }
}

#Preview("Usage") {
    DemoPreview {
        NavigationStack {
            List {
                UsageSections()
            }
        }
    }
}

#Preview("Band") {
    DemoPreview {
        NavigationStack {
            BandView(band: .fiveGHz)
        }
    }
}

#Preview("Port") {
    DemoPreview {
        NavigationStack {
            PortView(name: "ETH4")
        }
    }
}

#Preview("Router health") {
    DemoPreview {
        NavigationStack {
            RouterHealthView()
        }
    }
}
