import InternetBoxKit
import SwiftUI

/// The device list (01 › Devices): connected and offline devices, with search, filters, sorting, and badges for this
/// iPhone, new devices and blocked ones.
struct DevicesView: View {
    @Environment(AppModel.self) private var app
    @Environment(RouterStore.self) private var router
    @Environment(DevicesStore.self) private var devices
    @State private var sort = DeviceList.Sort.name
    @State private var showsOffline = false
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        @Bindable var navigator = app.navigator
        let blocked = devices.blocked
        let shown = DeviceList.sorted(
            DeviceList.filtered(
                devices.all, filter: navigator.devicesFilter, search: navigator.devicesSearch, blocked: blocked),
            by: sort)
        let connected = shown.filter(\.isConnected)
        let offline = shown.filter { !$0.isConnected }
        List {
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
                .redacted(reason: .placeholder)
            }
            if !connected.isEmpty {
                Section("Connected") {
                    ForEach(connected, id: \.mac) { device in
                        row(device, blocked: blocked)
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
                        Text("^[\(offline.count) offline device](inflect: true)")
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
                        Text("Last seen").tag(DeviceList.Sort.lastSeen)
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .refreshable { await router.refresh() }
        .onChange(of: app.navigator.tab, initial: true) { _, tab in
            if tab == .devices { devices.listAppeared() }
        }
    }

    private func row(_ device: DeviceSummary, blocked: Set<String>) -> some View {
        NavigationLink(value: Route.device(device.mac ?? "")) {
            DeviceRow(device: device, badges: badges(device, blocked: blocked))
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

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: DeviceIcons.symbol(for: device?.type))
                .font(.title2)
                .foregroundStyle(device?.isConnected == false ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.map(Self.name) ?? "Device name")
                        .lineLimit(1)
                    if badges.contains(.thisDevice) {
                        Badge("This iPhone")
                    }
                    if badges.contains(.new) {
                        Badge("New", tint: .green)
                    }
                }
                Text(device.map { Words.connection(of: $0) } ?? "Wi-Fi 5 GHz · Excellent signal")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if badges.contains(.blocked) {
                Badge("Blocked", tint: .orange)
            }
        }
        .accessibilityElement(children: .combine)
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
