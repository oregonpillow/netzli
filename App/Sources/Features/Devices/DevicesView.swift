import InternetBoxKit
import LiveMetrics
import SwiftUI

/// The device list (01 › Devices): connected and offline devices, with search, filters, sorting, badges for this
/// iPhone, new devices and blocked ones, and the download speed of those whose traffic the router measures.
struct DevicesView: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.listSelection) private var selection
    @Environment(RouterStore.self) private var router
    @Environment(DevicesStore.self) private var devices
    @Environment(LiveStore.self) private var live
    @State private var sort = DeviceList.Sort.name
    @State private var showsOffline = false
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        @Bindable var navigator = navigator
        let blocked = devices.blocked
        let speeds = live.snapshot.speeds(of: devices.all, now: .now)
        let shown = DeviceList.sorted(
            DeviceList.filtered(
                devices.all, filter: navigator.devicesFilter, search: navigator.devicesSearch, blocked: blocked),
            by: sort, activity: speeds.mapValues { $0.down + $0.up })
        let connected = shown.filter(\.isConnected)
        let offline = shown.filter { !$0.isConnected }
        List(selection: selection) {
            Section {
                Picker("Show", selection: $navigator.devicesFilter) {
                    ForEach(DeviceList.Filter.allCases, id: \.self) { filter in
                        Text(Self.name(of: filter)).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if devices.list.isPlaceholder || (isOffline && devices.list.value == nil) {
                Section {
                    ForEach(0..<6, id: \.self) { _ in
                        DeviceRow(device: nil, badges: [])
                    }
                }
                .placeholder()
            }
            if !connected.isEmpty {
                Section("Connected") {
                    ForEach(connected, id: \.mac) { device in
                        row(device, blocked: blocked, speed: device.mac.flatMap { speeds[$0.uppercased()] })
                    }
                    .loadState(devices.list)
                }
            }
            if !offline.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: offlineExpanded(navigator.devicesSearch)) {
                        ForEach(offline, id: \.mac) { device in
                            row(device, blocked: blocked)
                        }
                    } label: {
                        Text("\(offline.count) offline devices")
                    }
                    .loadState(devices.list)
                    .accessibilityIdentifier("offlineDevices")
                }
            }
            CouldntUpdate(loaded: devices.list) { await devices.refresh() }
        }
        .overlay {
            if shown.isEmpty, !devices.list.isPlaceholder {
                empty(search: navigator.devicesSearch, filter: navigator.devicesFilter)
            }
        }
        .searchable(text: $navigator.devicesSearch, prompt: "Name, IP or MAC address")
        .navigationTitle("Devices")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Sort by", selection: $sort) {
                        Text("Name").tag(DeviceList.Sort.name)
                        Text("Activity").tag(DeviceList.Sort.activity)
                        Text("Last seen").tag(DeviceList.Sort.lastSeen)
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .refreshing { await router.refresh() }
        .onChange(of: navigator.tab, initial: true) { _, tab in
            if tab == .devices { devices.listAppeared() }
        }
        .watchLive([.wifiDevices, .ports])
    }

    private func row(_ device: DeviceSummary, blocked: Set<String>, speed: Speed? = nil) -> some View {
        NavigationLink(value: Route.device(device.mac ?? "")) {
            DeviceRow(device: device, badges: badges(device, blocked: blocked), download: speed?.down)
        }
        .disabled(device.mac == nil)
    }

    private func badges(_ device: DeviceSummary, blocked: Set<String>) -> [DeviceRow.Mark] {
        guard let mac = device.mac else { return [] }
        var badges: [DeviceRow.Mark] = []
        if mac == devices.thisDevice { badges.append(.thisDevice) }
        if devices.newBadges.contains(mac) { badges.append(.new) }
        if blocked.contains(mac) { badges.append(.blocked) }
        return badges
    }

    /// Offline devices are collapsed, except while searching.
    private func offlineExpanded(_ search: String) -> Binding<Bool> {
        Binding(
            get: { showsOffline || !search.trimmingCharacters(in: .whitespaces).isEmpty },
            set: { showsOffline = $0 })
    }

    @ViewBuilder
    private func empty(search: String, filter: DeviceList.Filter) -> some View {
        if !search.trimmingCharacters(in: .whitespaces).isEmpty {
            ContentUnavailableView.search(text: search)
        } else if devices.list.value != nil {
            switch filter {
            case .all:
                ContentUnavailableView(
                    "No devices", systemImage: "laptopcomputer.and.iphone",
                    description: Text("Devices show up here once they connect to your router."))
            case .blocked:
                ContentUnavailableView(
                    "No device is blocked now", systemImage: "hand.raised",
                    description: Text("Devices show up here while their schedule blocks their internet."))
            case .wifi, .wired, .guest:
                ContentUnavailableView(
                    "No devices", systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("No device here connects this way."))
            }
        }
    }

    static func name(of filter: DeviceList.Filter) -> LocalizedStringKey {
        switch filter {
        case .all: "All"
        case .wifi: "Wi-Fi"
        case .wired: "Wired"
        case .guest: "Guest"
        case .blocked: "Blocked"
        }
    }
}

/// A device in the list: its icon, name and connection, with badges.
struct DeviceRow: View {
    enum Mark: Hashable {
        case thisDevice, new, blocked
    }

    var device: DeviceSummary?
    var badges: [Mark]
    /// Its download speed now, in bit/s, if the router measures it.
    var download: Double?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At the accessibility text sizes, nothing is cut: the icon, the name, the marks and the speed each get a line.
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout =
            isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Image(systemName: DeviceIcons.symbol(for: device?.type))
                .font(.title2)
                .foregroundStyle(device?.isConnected == false ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                .frame(width: isLarge ? nil : 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if isLarge {
                    Text(device.map(Self.name) ?? "Device name")
                    marks
                    end
                } else {
                    // The speed or "Blocked" ends the first line, as a date does in Mail, so the second has the width.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(device.map(Self.name) ?? "Device name")
                            .lineLimit(1)
                        marks
                        Spacer(minLength: 0)
                        end
                    }
                }
                Text(device.map { Words.connection(of: $0) } ?? "Wi-Fi 5 GHz · Excellent signal")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(isLarge ? nil : 1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var marks: some View {
        if badges.contains(.thisDevice) {
            Badge("This iPhone")
        }
        if badges.contains(.new) {
            Badge("New", tint: .green)
        }
    }

    /// "Blocked", or the speed.
    @ViewBuilder private var end: some View {
        if badges.contains(.blocked) {
            Badge("Blocked", tint: .orange)
        } else if let download {
            Text(verbatim: "↓ \(Words.speed(download))")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityLabel(String(localized: "Download \(Words.speed(download))"))
        }
    }

    /// The device's name, or its MAC address if it has none.
    nonisolated static func name(_ device: DeviceSummary) -> String {
        if let name = device.name, !name.isEmpty { return name }
        return device.mac ?? String(localized: "Unknown device")
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            DevicesView()
                .withRoutes()
        }
    }
}
