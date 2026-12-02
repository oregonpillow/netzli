import InternetBoxKit
import LiveMetrics
import SwiftUI

/// A device's screen (01 › Devices, *Device*): how it's connected, its speed now and data used, its internet blocking
/// and its addresses, with the controls for them, its port forwarding rules in Advanced mode, and *Wake up* and *Forget
/// device* while it's offline.
struct DeviceView: View {
    /// Upper case, like the router's lists and the changes' read-back.
    let mac: String
    @Environment(RouterStore.self) private var router
    @Environment(DevicesStore.self) private var devices
    @Environment(MoreStore.self) private var more
    @Environment(\.isOffline) private var isOffline
    @Environment(\.advancedMode) private var advancedMode

    init(mac: String) {
        self.mac = mac.uppercased()
    }

    var body: some View {
        Group {
            if let device = devices.device(mac) {
                List {
                    Header(device: device, isThisDevice: devices.thisDevice?.uppercased() == mac)
                        .loadState(devices.list)
                    if device.isConnected {
                        NowSection(device: device)
                    }
                    if let usage = device.usage {
                        UsageSection(usage: usage)
                            .loadState(devices.list)
                    }
                    BlockingSection(mac: mac)
                    NetworkSection(device: device)
                        .loadState(devices.list)
                    DevicePortForwardingSection(device: device)
                        .advanced()
                    if !device.isConnected {
                        ActionsSection(device: device)
                    }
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
        .task(id: advancedMode) { await load() }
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

    /// In Advanced mode, the port forwarding rules too, and the VPN, whose port a rule mustn't take while it's on.
    private func load() async {
        async let limit: Void = devices.loadTimeLimit(for: mac)
        async let addresses: Void = devices.loadFixedAddresses()
        if advancedMode {
            async let rules: Void = more.loadPortForwarding()
            async let vpn: Void = more.loadVPNServer()
            _ = await (rules, vpn)
        }
        _ = await (limit, addresses)
    }
}

/// Icon, name, type, and "Connected via Wi-Fi 5 GHz for 8 h" or "Offline since Tue 14:02". The name renames the device
/// (`devices.rename`); the icon and the type open the icon picker (`devices.set_type`).
private struct Header: View {
    var device: DeviceSummary
    var isThisDevice: Bool
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    @State private var renaming = false
    @State private var newName = ""
    @State private var picking = false

    var body: some View {
        let mac = device.mac?.uppercased() ?? ""
        let typeChange = changes.phase(of: "type:\(mac)")
        let nameChange = changes.phase(of: "name:\(mac)")
        Section {
            HStack(spacing: 16) {
                Button {
                    picking = true
                } label: {
                    Image(systemName: DeviceIcons.symbol(for: device.type))
                        .font(.largeTitle)
                        .foregroundStyle(device.isConnected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(width: 56)
                        .opacity(typeChange == nil ? 1 : 0.3)
                        .overlay {
                            if typeChange != nil {
                                ProgressView()
                            }
                        }
                }
                .buttonStyle(.plain)
                .disabled(typeChange != nil || isOffline)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        newName = device.name ?? ""
                        renaming = true
                    } label: {
                        HStack(spacing: 8) {
                            Text(DeviceRow.name(device))
                                .font(.title3.weight(.semibold))
                                .multilineTextAlignment(.leading)
                            if nameChange != nil {
                                ProgressView()
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(nameChange != nil || isOffline)
                    .accessibilityHint("Renames the device")
                    .accessibilityIdentifier("deviceName")
                    Button {
                        picking = true
                    } label: {
                        Text(DeviceIcons.entry(for: device.type).name)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(typeChange != nil || isOffline)
                    .accessibilityHint("Chooses its icon")
                    .accessibilityIdentifier("deviceType")
                    if isThisDevice {
                        Badge("This iPhone")
                    }
                }
            }
            .alert("Rename device", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { rename(mac: mac, to: newName) }
            }
            .sheet(isPresented: $picking) {
                DeviceTypePicker(mac: mac, current: device.type)
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(Self.state(of: device, now: context.date))
                    .accessibilityIdentifier("deviceState")
            }
        }
    }

    private func rename(mac: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != device.name else { return }
        let changes = changes
        Task {
            await changes.perform(
                Change("devices.rename", arguments: ["key": .string(mac), "name": .string(name)], key: "name:\(mac)") {
                    try await $0.devices.rename(key: mac, name: name)
                })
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

/// IPv4 and IPv6 addresses, MAC address, manufacturer, and the fixed IP address.
private struct NetworkSection: View {
    var device: DeviceSummary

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
            if let first = device.firstSeenDate {
                LabeledContent("First seen", value: first.formatted(date: .abbreviated, time: .shortened))
            }
            FixedAddressRows(device: device)
        }
    }
}

/// (A) The device's port forwarding rules, as in Security (01 › Security (A)), and *Add a rule* for it when port
/// forwarding can send it connections (`DevicesStore.forwardingTarget`).
private struct DevicePortForwardingSection: View {
    var device: DeviceSummary
    @Environment(MoreStore.self) private var more
    @Environment(DevicesStore.self) private var devices
    @Environment(\.isOffline) private var isOffline
    @State private var editing: PortForwardingEditor.Target?

    var body: some View {
        let rules = more.shownRules.filter { rule in
            device.mac != nil && rule.destinationIPAddress.flatMap(devices.device(at:))?.mac == device.mac
        }
        let canAdd = devices.forwardingTarget(device) != nil
        if !more.portForwarding.isHidden, !rules.isEmpty || canAdd {
            Section {
                LoadedRows(more.portForwarding, retry: { await more.loadPortForwarding() }) {
                    if more.portForwarding.value == nil {
                        PortForwardingRow.placeholder
                    }
                    ForEach(rules) { rule in
                        PortForwardingRow(rule: rule, showsDevice: false) { editing = $0 }
                    }
                }
                if canAdd {
                    Button("Add a rule", systemImage: "plus") { editing = .new(mac: device.mac) }
                        .disabled(isOffline || more.portForwarding.value == nil)
                        .accessibilityIdentifier("addRule")
                }
            } header: {
                Text("Port forwarding")
            } footer: {
                Text("Sends connections from the internet to this device, e.g. to a game server.")
            }
            .sheet(item: $editing) { target in
                PortForwardingEditor(target: target)
            }
        }
    }
}

/// *Wake up* (Wake-on-LAN) and *Forget device*, for a device that's offline (01 › Devices). Forgetting asks first: it
/// deletes the device's fixed IP address, schedule and time limit too.
private struct ActionsSection: View {
    var device: DeviceSummary
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    @Environment(\.dismiss) private var dismiss
    @State private var woke = false

    var body: some View {
        let mac = device.mac?.uppercased() ?? ""
        let waking = changes.phase(of: "wake:\(mac)")
        let forgetting = changes.phase(of: "forget:\(mac)")
        Section {
            Button {
                Task { await wake(mac) }
            } label: {
                ChangeLabel("Wake up", phase: waking)
            }
            .disabled(waking != nil || isOffline)
            .accessibilityIdentifier("wakeUp")
            Button(role: .destructive) {
                Task { await forget(mac) }
            } label: {
                ChangeLabel("Forget device", phase: forgetting)
            }
            .disabled(forgetting != nil || isOffline)
            .accessibilityIdentifier("forgetDevice")
        } footer: {
            if woke {
                Text("Sent. The device shows as connected once it's awake.")
            } else {
                Text("Wake up works for devices that have Wake-on-LAN turned on.")
            }
        }
    }

    private func wake(_ mac: String) async {
        let outcome = await changes.perform(
            Change("devices.wake_on_lan", arguments: ["mac": .string(mac)], key: "wake:\(mac)") {
                try await $0.devices.wakeOnLAN(mac: mac)
            })
        woke = outcome.result != nil
    }

    private func forget(_ mac: String) async {
        let outcome = await changes.perform(
            Change(
                "devices.remove", arguments: ["mac": .string(mac)], key: "forget:\(mac)",
                question: String(
                    localized:
                        "Forget “\(DeviceRow.name(device))”? Its fixed IP addresses, schedule and daily time limit are deleted too. If it connects again, it shows up as a new device."
                ),
                confirm: String(localized: "Forget")
            ) { try await $0.devices.remove(mac: mac) })
        if outcome.result != nil { dismiss() }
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

#Preview("Offline") {
    DemoPreview {
        NavigationStack {
            DeviceView(mac: "02:00:00:00:00:05")
        }
    }
}

#Preview("Block internet, with an override") {
    DemoPreview {
        NavigationStack {
            DeviceView(mac: "02:00:00:00:00:04")
        }
    }
}
