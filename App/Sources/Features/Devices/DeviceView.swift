import InternetBoxKit
import LiveMetrics
import SwiftUI

/// A device's screen (01 › Devices, *Device*), reading: how it's connected, its speed now and data used, its internet
/// access and its addresses. The switches and actions come with P3.
struct DeviceView: View {
    let mac: String
    @Environment(RouterStore.self) private var router
    @Environment(DevicesStore.self) private var devices
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        Group {
            if let device = devices.device(mac) {
                List {
                    Header(device: device, isThisDevice: devices.thisDevice == mac)
                        .loadState(devices.list)
                    if device.isConnected {
                        NowSection(device: device)
                    }
                    if let usage = device.usage {
                        UsageSection(usage: usage)
                            .loadState(devices.list)
                    }
                    AccessSection(mac: mac)
                    NetworkSection(device: device)
                        .loadState(devices.list)
                }
            } else if devices.list.didFail, devices.list.value == nil, !isOffline {
                ContentUnavailableView {
                    Label("Couldn't load this.", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Try again") { Task { await devices.refresh() } }
                }
            } else if devices.list.value == nil {
                // Its shape until the list arrives (01 › *When something's missing*).
                List {
                    Section {
                        Text(verbatim: "Device name")
                        Text(verbatim: "Connected via Wi-Fi 5 GHz for 2 hours")
                    }
                    Section {
                        LabeledContent("IP address", value: "192.168.1.10")
                        LabeledContent("MAC address", value: "00:00:00:00:00:00")
                    }
                }
                .redacted(reason: .placeholder)
            } else {
                ContentUnavailableView(
                    "This device isn't there", systemImage: "questionmark.circle",
                    description: Text("The router doesn't list it any more."))
            }
        }
        .navigationTitle(devices.device(mac).map(DeviceRow.name) ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await devices.refresh()
            await load()
        }
        .task { await load() }
        .watchLive(topics)
    }

    /// What *Now* shows (04 › What each view uses): the device; for a wired one, the port's devices, to tell whether
    /// it's alone there; for one alone on the guest Wi-Fi, the guest Wi-Fi's traffic.
    private var topics: Set<LiveTopic> {
        guard let device = devices.device(mac), device.isConnected, let connection = device.connection else {
            return []
        }
        switch connection {
        case .wifi(_, guest: true) where devices.aloneOnGuestWiFi == mac.uppercased():
            return [.device(mac: mac, connection: connection), .guestNetwork]
        case .wifi: return [.device(mac: mac, connection: connection)]
        case .ethernet: return [.device(mac: mac, connection: connection), .ports]
        case .other: return []
        }
    }

    private func load() async {
        async let limit: Void = devices.loadTimeLimit(for: mac)
        async let addresses: Void = devices.loadFixedAddresses()
        _ = await (limit, addresses)
    }
}

/// Icon, name, type, and "Connected via Wi-Fi 5 GHz for 8 h" or "Offline since Tue 14:02".
private struct Header: View {
    var device: DeviceSummary
    var isThisDevice: Bool

    var body: some View {
        Section {
            HStack(spacing: 16) {
                Image(systemName: DeviceIcons.symbol(for: device.type))
                    .font(.largeTitle)
                    .foregroundStyle(device.isConnected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(DeviceRow.name(device))
                        .font(.title3.weight(.semibold))
                    Text(DeviceIcons.entry(for: device.type).name)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if isThisDevice {
                        Badge("This iPhone")
                    }
                }
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(Self.state(of: device, now: context.date))
                    .accessibilityIdentifier("deviceState")
            }
        }
    }

    static func state(of device: DeviceSummary, now: Date) -> String {
        let link = Words.link(of: device)
        let since = device.lastConnectionDate
        if device.isConnected {
            switch (link, since) {
            case (let link?, let since?):
                return String(localized: "Connected via \(link) for \(Words.duration(now.timeIntervalSince(since)))")
            case (let link?, nil): return String(localized: "Connected via \(link)")
            case (nil, _): return String(localized: "Connected")
            }
        }
        guard let since else { return String(localized: "Offline") }
        return String(localized: "Offline since \(Words.dayAndTime(since, now: now))")
    }
}

/// A connected device now (01 › Devices, *Now*). On Wi-Fi: its speed with the router's last ~25 minutes, extended
/// live, and its signal; the link's rates from its access point (S7), not on the guest Wi-Fi (04 › Guest Wi-Fi), where
/// the router keeps no speeds, so a device alone there has the guest Wi-Fi's. Wired: its port, and the port's traffic
/// if it's alone there.
private struct NowSection: View {
    var device: DeviceSummary
    @Environment(LiveStore.self) private var live
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        let snapshot = live.snapshot
        let now = Date.now
        let mac = device.mac ?? ""
        switch device.connection {
        case .wifi(_, let guest):
            let watched = snapshot.device(mac)
            let station = guest ? nil : snapshot.station(mac)
            // 08 › H11: the router keeps no history for guest devices; a router that does is used first.
            let hasLog = watched?.traffic.isEmpty == false && !snapshot.hasNoSamples(mac)
            let alone = guest && !hasLog && devices.aloneOnGuestWiFi == mac.uppercased()
            let noSpeeds = guest && !alone && snapshot.hasNoSamples(mac)
            Section {
                if alone {
                    SpeedFigures(speed: snapshot.guestSpeed(now: now))
                        .accessibilityIdentifier("deviceSpeed")
                    SpeedChart(points: snapshot.guestSpeeds(now: now, step: snapshot.pace.networksInterval))
                } else if !noSpeeds {
                    SpeedFigures(speed: watched?.traffic.currentSpeed(now: now))
                        .accessibilityIdentifier("deviceSpeed")
                    SpeedChart(points: watched?.traffic.speeds() ?? [])
                }
                SignalRows(device: device, station: station, signal: watched?.signal)
                if let station {
                    LinkRows(stats: station.stats)
                }
                if let standard = Words.wifiStandard(device) {
                    LabeledContent("Wi-Fi standard", value: standard)
                }
                if let width = station?.stats.channelWidth ?? device.channelWidth {
                    LabeledContent("Channel width", value: width.replacingOccurrences(of: "MHz", with: " MHz"))
                }
                if let ratio = station?.stats.signalNoiseRatio ?? device.signalNoiseRatio {
                    LabeledContent("Signal-to-noise ratio", value: "\(ratio) dB")
                }
            } header: {
                Text("Now")
            } footer: {
                if alone {
                    let seconds = Int(snapshot.pace.networksInterval.rounded())
                    Text("The guest Wi-Fi's traffic, from the router, every \(seconds) s. It's the only device there.")
                } else if noSpeeds {
                    Text("The router keeps no speeds for this device on the guest Wi-Fi.")
                } else if guest {
                    Text("From the router, every 15 s.")
                } else {
                    Text(Words.liveEvery(snapshot.pace.stationsInterval))
                }
            }
        case .ethernet(let port):
            let connected = devices.connectedMACs
            let behind = snapshot.devices(behind: port, connected: connected)
            let traffic = snapshot.ports[port.uppercased()]?.traffic
            let link = snapshot.ports[port.uppercased()]?.status.flatMap(Words.portLink)
            Section {
                NavigationLink(value: Route.port(port)) {
                    LabeledContent("Port", value: link.map { "\(port) · \($0)" } ?? port)
                }
                if behind == [mac.uppercased()] {
                    SpeedFigures(speed: traffic?.currentSpeed(now: now))
                        .accessibilityIdentifier("deviceSpeed")
                    SpeedChart(points: traffic?.speeds() ?? [])
                } else if behind.count > 1 {
                    Text("Shares \(port) with \(Words.inflected("^[\(behind.count - 1) other device](inflect: true)"))")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Now")
            } footer: {
                if behind == [mac.uppercased()] {
                    Text("Its port's traffic, from the router, every 15 s.")
                } else if behind.count > 1 {
                    Text("The router measures traffic per port, not per wired device.")
                }
            }
        case .other(let interface):
            Section("Now") {
                LabeledContent("Interface", value: interface)
            }
        case nil:
            EmptyView()
        }
    }
}

/// The signal now, with a word, and its last ~25 minutes (S6, then S7).
private struct SignalRows: View {
    var device: DeviceSummary
    var station: LiveSnapshot.Station?
    var signal: Series<Int64>?

    var body: some View {
        let dBm = signal?.latest?.value ?? station?.stats.signalDBm ?? device.signalDBm
        if let dBm {
            LabeledContent("Signal", value: "\(Words.signal(SignalQuality(dBm: dBm))) · \(Words.dBm(dBm))")
        }
        let points = (signal?.chart() ?? []).map {
            ChartPoint(date: $0.date, value: Double($0.value), segment: $0.segment)
        }
        if points.count > 1 {
            let values = points.map(\.value)
            ReadingChart(
                points: points, label: "Signal", format: { Words.dBm(Int64($0.rounded())) },
                domain: min(-90, (values.min() ?? 0) - 5)...max(-20, (values.max() ?? 0) + 5), height: 100)
        }
    }
}

/// The link's rates: towards the device and from it (S7).
private struct LinkRows: View {
    var stats: StationStats

    var body: some View {
        if let down = stats.downlinkRateKbps, let up = stats.uplinkRateKbps, down > 0 || up > 0 {
            LabeledContent("Link rate") {
                Text(verbatim: "↓ \(Words.bitRate(kbps: down)) ↑ \(Words.bitRate(kbps: up))")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Link rate")
            .accessibilityValue(
                String(localized: "Download \(Words.bitRate(kbps: down)), upload \(Words.bitRate(kbps: up))"))
        }
    }
}

/// Data used over the last day, week and month (S13): the router counts Wi-Fi devices only, and adds to the totals
/// every 10 minutes (08 › H8).
private struct UsageSection: View {
    var usage: UsageTotals

    var body: some View {
        Section {
            row("Last day", usage.day)
            row("Last week", usage.week)
            row("Last month", usage.month)
        } header: {
            Text("Data used")
        } footer: {
            Text("The router updates these totals every 10 minutes.")
        }
    }

    @ViewBuilder
    private func row(_ title: LocalizedStringKey, _ amount: UsageTotals.Amount?) -> some View {
        if let amount {
            LabeledContent(title, value: Words.amounts(amount))
                .accessibilityValue(Words.spokenAmounts(amount))
        }
    }
}

/// Internet access (01 › Devices): *Block internet* for a device without a schedule of its own, *Parental controls*
/// with one; and the daily time limit.
private struct AccessSection: View {
    let mac: String
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        if !devices.schedules.isHidden || devices.timeLimits[mac]?.isHidden == false {
            let schedule = devices.schedule(for: mac)
            Section {
                LoadedRows(devices.schedules, retry: { await devices.refresh() }) {
                    ScheduleRows(schedule: schedule)
                }
                TimeLimitRows(mac: mac)
            } header: {
                Text("Internet access")
            } footer: {
                if !devices.schedules.isHidden, schedule == nil || schedule?.blocksAllWeek == true {
                    Text("Block internet blocks this device's internet until you turn it off.")
                }
            }
        }
    }
}

private struct ScheduleRows: View {
    var schedule: Schedule?

    var body: some View {
        if let schedule, !schedule.blocksAllWeek {
            LabeledContent {
                Text(Words.onOff(schedule.isEnabled))
            } label: {
                Text("Parental controls")
                Text("Blocked \(Words.schedule(schedule.summary))")
            }
            if schedule.isEnabled {
                ScheduleNow(schedule: schedule)
            }
        } else {
            LabeledContent("Block internet", value: Words.onOff(schedule?.isEnabled ?? false))
                .accessibilityIdentifier("blockInternet")
            if let schedule, schedule.isEnabled, schedule.override != .none {
                ScheduleNow(schedule: schedule)
            }
        }
    }
}

/// "Blocked now, until 07:00", kept current.
private struct ScheduleNow: View {
    var schedule: Schedule

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Text(Words.scheduleNow(schedule, now: context.date))
                .foregroundStyle(schedule.isBlockingNow ? Color.orange : Color.secondary)
                .accessibilityIdentifier("scheduleNow")
        }
    }
}

/// The daily time limit and today's use (`mst.config`, `mst.stats`).
private struct TimeLimitRows: View {
    let mac: String
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        if let loaded = devices.timeLimits[mac] {
            LoadedRows(loaded, retry: reload) {
                let limit = loaded.value?.limit
                LabeledContent("Daily time limit") {
                    Text(
                        limit.map { $0.isEnabled ? Words.timeLimit($0.summary) : Words.onOff(false) }
                            ?? Words.timeLimit(.noLimit)
                    )
                    .multilineTextAlignment(.trailing)
                }
                if let limit, limit.isEnabled, limit.hasLimit, let use = loaded.value?.use,
                    let words = Words.timeUse(use)
                {
                    Text(words)
                        .foregroundStyle(use.isUsedUp ? Color.orange : Color.secondary)
                }
            }
        }
    }

    private func reload() async {
        await devices.loadTimeLimit(for: mac)
    }
}

/// IPv4 and IPv6 addresses, MAC address, manufacturer, and the fixed IP address.
private struct NetworkSection: View {
    var device: DeviceSummary
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        Section("Network") {
            if let ip = device.ip {
                CopyableRow(title: device.isConnected ? "IP address" : "Last IP address", value: ip)
            }
            ForEach(device.ipv6Addresses ?? [], id: \.self) { address in
                CopyableRow(title: "IPv6 address", value: address)
            }
            if let mac = device.mac {
                CopyableRow(title: "MAC address", value: mac)
            }
            if let manufacturer = device.manufacturer {
                LabeledContent("Manufacturer", value: manufacturer)
            }
            if let mac = device.mac, !devices.homeLeases.isHidden,
                devices.homeLeases.value != nil || devices.homeLeases.isPlaceholder
            {
                Group {
                    if let fixed = devices.fixedAddress(of: mac)?.ipAddress {
                        CopyableRow(title: "Fixed IP address", value: fixed)
                    } else {
                        LabeledContent("Fixed IP address", value: String(localized: "None"))
                    }
                }
                .loadState(devices.homeLeases)
            }
            if let first = device.firstSeenDate {
                LabeledContent("First seen", value: first.formatted(date: .abbreviated, time: .shortened))
            }
        }
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            DeviceView(mac: "02:00:00:00:00:06")
        }
    }
}

#Preview("Alone on the guest Wi-Fi") {
    DemoPreview {
        NavigationStack {
            DeviceView(mac: "02:00:00:00:00:0F")
        }
    }
}
