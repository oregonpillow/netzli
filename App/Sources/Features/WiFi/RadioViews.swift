import InternetBoxKit
import LiveMetrics
import SwiftUI

/// (A) The Wi-Fi tab's radios, nearby networks and band steering (01 › Wi-Fi).
struct RadioSections: View {
    @Environment(WiFiStore.self) private var wifi

    var body: some View {
        let bands = wifi.radioBands
        if let first = bands.first, !wifi.radios.isHidden {
            Section {
                LoadedRows(wifi.radios, retry: { await wifi.loadRadios() }) {
                    ForEach(bands, id: \.self) { band in
                        NavigationLink(value: Route.radio(band)) {
                            RadioRow(band: band, radio: wifi.radio(for: band), isPlaceholder: wifi.radios.isPlaceholder)
                        }
                        .accessibilityIdentifier("radio-\(band.rawValue)")
                    }
                }
                NavigationLink(value: Route.neighbours(first)) {
                    Label("Nearby networks", systemImage: "wifi")
                }
                .accessibilityIdentifier("neighbours")
            } header: {
                Text("Radios")
            }
        }
        if !wifi.steering.isHidden {
            Section {
                LoadedRows(wifi.steering, retry: { await wifi.loadSteering() }) {
                    SteeringSwitch()
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Moves devices between 2.4 and 5 GHz, to the band that suits them best.")
                    LearnMoreButton(.bandSteering)
                }
            }
        }
    }
}

/// A radio in the Wi-Fi tab: its band, channel and width.
private struct RadioRow: View {
    var band: WiFiBand
    var radio: RadioStatus?
    var isPlaceholder: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Wi-Fi \(Words.band(band))")
            if radio?.isEnabled == false {
                Text("Off")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let radio {
                Text(Words.radio(radio))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if isPlaceholder {
                Text(verbatim: "Channel 00 · 000 MHz")
                    .font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Band steering on or off (01 › Wi-Fi): turning it on asks first, and needs the same name and password on 2.4 and
/// 5 GHz, as the router does.
struct SteeringSwitch: View {
    @Environment(WiFiStore.self) private var wifi
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        let phase = changes.phase(of: "wifi.set_steering_enabled")
        let isOn = wifi.steering.value?.isEnabled == true
        Toggle(
            isOn: Binding {
                asked ?? isOn
            } set: { on in
                asked = on
                Task {
                    await changes.perform(Self.change(on))
                    asked = nil
                }
            }
        ) {
            ChangeLabel("Band steering", phase: phase)
            if !isOn, !wifi.bandsSuitSteering {
                Text("Give 2.4 and 5 GHz the same name and password first.")
            }
        }
        .disabled(phase != nil || isOffline || wifi.steering.value == nil || (!isOn && !wifi.bandsSuitSteering))
        .accessibilityIdentifier("steeringSwitch")
    }

    /// `wifi.set_steering_enabled`: on asks first, as the router then moves devices between bands, and they lose their
    /// connection for a moment when it does.
    static func change(_ on: Bool) -> Change<RouterAnswer> {
        Change("wifi.set_steering_enabled", arguments: ["enable": .bool(on)], cutsOff: on ? .allHomeWiFi : .nothing) {
            try await $0.wifi.setSteeringEnabled(on)
        }
    }
}

/// (A) A band's radio (01 › Wi-Fi): the band on or off; its channel and width, which *Change channel* sets; *Find a
/// better channel now* while the router chooses the channel; and how busy the channel is, from Live while the screen
/// is on show.
struct RadioView: View {
    let band: WiFiBand
    @Environment(RouterStore.self) private var router
    @Environment(WiFiStore.self) private var wifi
    @Environment(LiveStore.self) private var live
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    @State private var editing = false

    var body: some View {
        let name = wifi.radioName(for: band)
        let radio = name.flatMap { wifi.radios.value?[$0] ?? live.snapshot.radios[$0] }
        List {
            if name != nil {
                Section {
                    BandSwitch(band: band, radio: radio)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            "Turning it off moves its devices to another band. Those that can't move lose their connection, on the guest network too."
                        )
                        LearnMoreButton(.bands)
                    }
                }
                settings(radio)
                if let radio {
                    now(radio)
                }
                Section {
                    NavigationLink(value: Route.neighbours(band)) {
                        Label("Nearby networks", systemImage: "wifi")
                    }
                }
            } else if router.capabilities != nil {
                ContentUnavailableView("This router has no \(Words.band(band)) Wi-Fi.", systemImage: "wifi.slash")
            }
        }
        .navigationTitle(String(localized: "Wi-Fi \(Words.band(band))"))
        .navigationBarTitleDisplayMode(.inline)
        .watchLive([.radios])
        .onChange(of: name.flatMap { live.snapshot.radios[$0] }, initial: true) { _, new in
            if let name, let new { wifi.takeLive(new, named: name) }
        }
        .task(id: name) {
            if name != nil { await wifi.loadRadios() }
        }
        .sheet(isPresented: $editing) {
            if let radio {
                ChannelEditor(band: band, radio: radio)
            }
        }
    }

    /// The channel and width, and the buttons that change them.
    @ViewBuilder
    private func settings(_ radio: RadioStatus?) -> some View {
        let canChange = !InternetBox.WiFi.channelWidths(band).isEmpty
        let editPhase = changes.phase(of: ChannelEditor.key(band))
        let searchPhase = changes.phase(of: Self.searchKey(band))
        Section {
            LoadedRows(wifi.radios, retry: { await wifi.loadRadios() }) {
                LabeledContent("Channel", value: radio.flatMap(Words.radioChannel) ?? "–")
                LabeledContent("Channel width", value: radio.flatMap(Words.radioWidth) ?? "–")
                if radio?.isSearchingChannel == true {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Finding a better channel…")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if canChange {
                Button {
                    editing = true
                } label: {
                    Label {
                        VStack(alignment: .leading) {
                            ChangeLabel("Change channel", phase: editPhase)
                        }
                    } icon: {
                        Image(systemName: "slider.horizontal.3")
                    }
                }
                .disabled(radio == nil || editPhase != nil || searchPhase != nil || isOffline)
                .accessibilityIdentifier("changeChannel")
                if radio?.isAutoChannel == true {
                    Button {
                        Task { await changes.perform(Self.search(band)) }
                    } label: {
                        Label {
                            VStack(alignment: .leading) {
                                ChangeLabel("Find a better channel now", phase: searchPhase)
                            }
                        } icon: {
                            Image(systemName: "sparkle.magnifyingglass")
                        }
                    }
                    .disabled(
                        editPhase != nil || searchPhase != nil || isOffline || radio?.isSearchingChannel == true
                            || radio?.isEnabled == false
                    )
                    .accessibilityIdentifier("searchChannel")
                }
            }
        } footer: {
            if let footer = Self.footer(band: band, radio: radio) {
                Text(footer)
            }
        }
    }

    /// How busy the channel is now.
    @ViewBuilder
    private func now(_ radio: RadioStatus) -> some View {
        Section {
            if let load = radio.channelLoad {
                LabeledContent("Busy", value: Words.percent(Double(load) / 100))
            }
            if let interference = radio.interference {
                LabeledContent("Interference", value: Words.percent(Double(interference) / 100))
            }
            if let noise = radio.noiseDBm {
                LabeledContent("Noise", value: Words.dBm(noise))
            }
            if let devices = radio.connectedDevices {
                LabeledContent("Devices", value: String(localized: "\(devices) devices connected"))
            }
        } header: {
            Text("Now")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Busy: how much of the time the channel is in use, by your Wi-Fi and your neighbours'.")
                Text(Words.liveEvery(live.snapshot.pace.radiosInterval))
            }
        }
    }

    /// What the channel means: radar on 5 GHz channels 52 to 144 (DFS), what *Find a better channel now* does.
    static func footer(band: WiFiBand, radio: RadioStatus?) -> String? {
        var lines: [String] = []
        if band == .fiveGHz, let channel = radio?.channel, (52...144).contains(channel) {
            lines.append(
                String(
                    localized:
                        "On this channel, the router listens for radar, and moves to another one by itself when it hears one."
                ))
        }
        if radio?.isAutoChannel == true, !InternetBox.WiFi.channelWidths(band).isEmpty {
            lines.append(
                String(
                    localized:
                        "Find a better channel now: the router looks for the least busy channel, and moves there if it finds a better one."
                ))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n\n")
    }

    static func searchKey(_ band: WiFiBand) -> String {
        "wifi.search_channel:\(band.rawValue)"
    }

    static func bandKey(_ band: WiFiBand) -> String {
        "wifi.set_band_enabled:\(band.rawValue)"
    }

    /// `wifi.set_band_enabled`: off asks first, as devices on the band, the guest Wi-Fi's too, move to another band or
    /// lose their connection. A band takes about 20 seconds to come back on: the switch stays busy until the radio
    /// shows it, as it does while the radio goes down.
    static func turn(_ band: WiFiBand, on: Bool) -> Change<RouterAnswer> {
        var change = Change(
            "wifi.set_band_enabled", arguments: ["band": .string(band.rawValue), "enable": .bool(on)],
            key: bandKey(band), details: [ChangeDetail(label: String(localized: "Band"), value: Words.band(band))],
            cutsOff: on ? .nothing : .radio(band)
        ) { try await $0.wifi.setBandEnabled(band, on) }
        change.shows = { router in
            guard let radio = router.wifi.radio(for: band) else { return true }
            return radio.isEnabled == on && (radio.status == "Up") == on
        }
        return change
    }

    /// `wifi.search_channel`: it asks first, as devices on the band lose their connection for a moment if the router
    /// moves to another channel.
    static func search(_ band: WiFiBand) -> Change<RouterAnswer> {
        Change(
            "wifi.search_channel", arguments: ["band": .string(band.rawValue)], key: searchKey(band),
            cutsOff: .radio(band)
        ) { try await $0.wifi.searchChannel(band: band) }
    }
}

/// (A) A band on or off (01 › Wi-Fi), like each band's switch on the router's web page, on the band's own screen
/// (owner). Off asks first, with the *This iPhone* warning when it's on the band.
private struct BandSwitch: View {
    let band: WiFiBand
    let radio: RadioStatus?
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        let phase = changes.phase(of: RadioView.bandKey(band))
        Toggle(
            isOn: Binding {
                asked ?? radio?.isEnabled ?? true
            } set: { on in
                asked = on
                Task {
                    await changes.perform(RadioView.turn(band, on: on))
                    asked = nil
                }
            }
        ) {
            ChangeLabel(verbatim: String(localized: "Wi-Fi \(Words.band(band))"), phase: phase)
        }
        .disabled(phase != nil || isOffline || radio?.isEnabled == nil)
        .accessibilityIdentifier("bandSwitch")
    }
}

/// (A) A band's channel and width (01 › Wi-Fi): automatic or one of the channels the web UI offers, and one of its
/// widths (wifi.py: _5GHZ_CHANNELS, _BANDWIDTHS). Save asks first, and sends the width only when it changed.
struct ChannelEditor: View {
    let band: WiFiBand
    let radio: RadioStatus
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.dismiss) private var dismiss
    @State private var channel: WiFiChannel
    @State private var width: String
    @State private var saving = false

    init(band: WiFiBand, radio: RadioStatus) {
        self.band = band
        self.radio = radio
        _channel = State(initialValue: Self.channel(of: radio))
        _width = State(initialValue: radio.channelWidthSetting ?? InternetBox.WiFi.channelWidths(band).first ?? "")
    }

    /// The radio's channel as the editor shows it: automatic, or the channel it's set to.
    static func channel(of radio: RadioStatus) -> WiFiChannel {
        guard radio.isAutoChannel == false, let channel = radio.channel else { return .automatic }
        return .number(Int(channel))
    }

    /// The channels it offers, and the one the radio is set to, if the web UI doesn't offer it.
    var channels: [Int] {
        var channels = InternetBox.WiFi.channels(band, possible: radio.possibleChannels ?? [])
        if case .number(let current) = Self.channel(of: radio), !channels.contains(current) {
            channels = (channels + [current]).sorted()
        }
        return channels
    }

    /// The widths it offers, and the one the radio is set to, if the web UI doesn't offer it.
    var widths: [String] {
        let widths = InternetBox.WiFi.channelWidths(band)
        guard let current = radio.channelWidthSetting, !widths.contains(current) else { return widths }
        return widths + [current]
    }

    /// The new width, or nil if it stays.
    private var newWidth: String? {
        width == radio.channelWidthSetting || width.isEmpty ? nil : width
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Channel", selection: $channel) {
                        Text(Words.channel(.automatic)).tag(WiFiChannel.automatic)
                        ForEach(channels, id: \.self) { channel in
                            Text(String(channel)).tag(WiFiChannel.number(channel))
                        }
                    }
                    .accessibilityIdentifier("channelPicker")
                } footer: {
                    Text(channelFooter)
                }
                if !widths.isEmpty {
                    Section {
                        Picker("Channel width", selection: $width) {
                            ForEach(widths, id: \.self) { width in
                                Text(Words.channelWidth(width)).tag(width)
                            }
                        }
                        .accessibilityIdentifier("widthPicker")
                    } footer: {
                        Text(widthFooter)
                    }
                }
            }
            .navigationTitle(String(localized: "Wi-Fi \(Words.band(band))"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .disabled(channel == Self.channel(of: radio) && newWidth == nil)
                            .accessibilityIdentifier("saveChannel")
                    }
                }
            }
        }
        .changeHost()
        .interactiveDismissDisabled(saving)
    }

    private var channelFooter: String {
        switch channel {
        case .automatic:
            return String(localized: "The router chooses the channel, and may move to another one by itself.")
        case .number(let number) where band == .fiveGHz && (52...144).contains(number):
            return String(
                localized:
                    "On this channel, the router first listens for radar for about a minute: devices can't connect on 5 GHz meanwhile. It moves to another channel by itself when it hears radar."
            )
        case .number:
            return String(
                localized: "Devices on \(Words.band(band)) lose their connection for a moment when the channel changes."
            )
        }
    }

    /// What the widths mean, and what "Auto" chooses from on the band (wifi.py: _BANDWIDTHS).
    var widthFooter: String {
        let wider = String(
            localized: "A wider channel is faster, but shares the air with more of your neighbours' networks.")
        guard widths.contains("Auto") else { return wider }
        let automatic =
            band == .sixGHz
            ? String(localized: "Automatic: 160 or 320 MHz, as the router chooses.")
            : String(localized: "Automatic: 80 or 160 MHz, as the router chooses.")
        return wider + " " + automatic
    }

    private func save() {
        saving = true
        Task {
            let outcome = await changes.perform(Self.change(band: band, channel: channel, width: newWidth))
            saving = false
            switch outcome {
            case .done, .unconfirmed: dismiss()
            case .cancelled, .failed: break
            }
        }
    }

    static func key(_ band: WiFiBand) -> String {
        "wifi.set_channel:\(band.rawValue)"
    }

    /// `wifi.set_channel`: it asks first, as devices on the band, the guest Wi-Fi's too, lose their connection for a
    /// moment, and for about a minute on 5 GHz channels where the router listens for radar.
    static func change(band: WiFiBand, channel: WiFiChannel, width: String?) -> Change<RouterAnswer> {
        var arguments: [String: JSONValue] = ["band": .string(band.rawValue)]
        switch channel {
        case .automatic: arguments["channel"] = "auto"
        case .number(let number): arguments["channel"] = JSONValue(number)
        }
        var details = [ChangeDetail(label: String(localized: "Channel"), value: Words.channel(channel))]
        if let width {
            arguments["bandwidth"] = .string(width)
            details.append(ChangeDetail(label: String(localized: "Channel width"), value: Words.channelWidth(width)))
        }
        return Change(
            "wifi.set_channel", arguments: arguments, key: key(band), details: details, cutsOff: .radio(band)
        ) { try await $0.wifi.setChannel(band: band, channel: channel, width: width) }
    }
}

/// (A) The Wi-Fi networks around the router (01 › Wi-Fi), from a scan of a band: the strongest first, each with its
/// channel and width, and its signal here. It scans when it opens, and with *Scan again*.
struct NeighboursView: View {
    @State private var band: WiFiBand
    @Environment(WiFiStore.self) private var wifi
    @Environment(\.isOffline) private var isOffline

    init(band: WiFiBand) {
        _band = State(initialValue: band)
    }

    var body: some View {
        let scan = wifi.neighbours[band] ?? Loaded()
        let bands = wifi.radioBands
        List {
            if bands.count > 1 {
                Section {
                    Picker("Band", selection: $band) {
                        ForEach(bands, id: \.self) { band in
                            Text(Words.band(band)).tag(band)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            Section {
                if scan.isLoading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Scanning…")
                            .foregroundStyle(.secondary)
                    }
                }
                LoadedRows(scan, retry: { await wifi.scan(band) }) {
                    if let networks = scan.value {
                        if networks.isEmpty {
                            Text("No networks found.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(networks) { network in
                            NeighbourRow(network: network)
                        }
                    }
                }
            } header: {
                if let count = scan.value?.count, count > 0 {
                    Text("\(count) networks")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let radio = wifi.radio(for: band), let channel = radio.channel {
                        Text(Self.yours(channel: channel, width: radio.channelWidth))
                    }
                    UpdatedLabel(date: scan.updated)
                }
            }
        }
        .navigationTitle("Nearby networks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Scan again", systemImage: "arrow.clockwise") {
                    Task { await wifi.scan(band) }
                }
                .disabled(scan.isLoading || isOffline)
                .accessibilityIdentifier("scanAgain")
            }
        }
        .task(id: [band.rawValue, wifi.radioName(for: band)]) {
            // A band scanned in the last minute shows as it is.
            if let updated = scan.updated, Date.now.timeIntervalSince(updated) < 60 { return }
            await wifi.scan(band)
        }
    }

    /// "Your Wi-Fi: channel 52, 160 MHz.", for comparing.
    static func yours(channel: Int64, width: String?) -> String {
        guard let width = width.map(Words.channelWidth) else {
            return String(localized: "Your Wi-Fi: channel \(channel).")
        }
        return String(localized: "Your Wi-Fi: channel \(channel), \(width).")
    }
}

/// A nearby network: its name, or "Hidden network"; its channel and width; its signal, as bars and in dBm with a word.
private struct NeighbourRow: View {
    var network: NeighbourNetwork

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi", variableValue: Self.bars(network.signalQuality))
                .foregroundStyle(.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if network.isHidden {
                    Text("Hidden network")
                        .foregroundStyle(.secondary)
                } else {
                    Text(network.ssid)
                        .lineLimit(1)
                }
                Text(Self.details(network))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let dBm = network.signalDBm {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Words.signal(SignalQuality(dBm: dBm)))
                    Text(Words.dBm(dBm))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Channel 6 · 20 MHz".
    static func details(_ network: NeighbourNetwork) -> String {
        var parts: [String] = []
        if let channel = network.channel { parts.append(String(localized: "Channel \(channel)")) }
        if let width = network.widthMHz { parts.append(Words.megahertz(width)) }
        return parts.joined(separator: " · ")
    }

    /// How full the Wi-Fi symbol is.
    static func bars(_ quality: SignalQuality?) -> Double {
        switch quality {
        case .excellent?: 1
        case .good?: 0.67
        case .fair?: 0.34
        case .weak?, nil: 0
        }
    }
}

#Preview("5 GHz") {
    DemoPreview(advanced: true) {
        NavigationStack {
            RadioView(band: .fiveGHz)
                .withRoutes()
        }
    }
}

#Preview("Change channel") {
    DemoPreview(advanced: true) {
        ChannelEditor(
            band: .twoPointFourGHz,
            radio: RadioStatus(json: [
                "OperatingFrequencyBand": "2.4GHz", "Channel": 13, "AutoChannelEnable": false,
                "OperatingChannelBandwidth": "20MHz", "PossibleChannels": "1,2,3,4,5,6,7,8,9,10,11,12,13",
            ]))
    }
}

#Preview("Nearby networks") {
    DemoPreview(advanced: true) {
        NavigationStack {
            NeighboursView(band: .twoPointFourGHz)
        }
    }
}
