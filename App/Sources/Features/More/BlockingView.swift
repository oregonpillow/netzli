import InternetBoxKit
import SwiftUI

/// More › Internet blocking (01): the devices with blocking set up, always, on a schedule or after a daily time limit,
/// in *On* and *Off*, with a *Blocked* badge while it's blocked now, and *Add a device*.
struct BlockingView: View {
    @Environment(DevicesStore.self) private var devices
    @Environment(\.isOffline) private var isOffline
    @State private var adds = false

    var body: some View {
        let all = DeviceBlocking.list(
            devices: devices.all, schedules: devices.schedules.value ?? [], limits: devices.allTimeLimits.value ?? [:])
        List {
            if devices.allTimeLimits.isPlaceholder, all.isEmpty {
                Section {
                    ForEach(0..<2, id: \.self) { _ in
                        BlockingRow(blocking: .placeholder)
                    }
                }
                .redacted(reason: .placeholder)
            }
            section("On", all.filter(\.isOn))
            section("Off", all.filter { !$0.isOn })
            // One line for both reads: they make one list.
            if devices.schedules.didFail {
                CouldntUpdate(loaded: devices.schedules) {
                    await devices.refresh()
                    await devices.loadAllTimeLimits()
                }
            } else {
                CouldntUpdate(loaded: devices.allTimeLimits) { await devices.loadAllTimeLimits() }
            }
        }
        .overlay {
            if all.isEmpty, !devices.allTimeLimits.isPlaceholder, devices.schedules.value != nil {
                ContentUnavailableView {
                    Label("No device is blocked", systemImage: "hand.raised")
                } description: {
                    Text(
                        "Add a device to block its internet always or at set times. Its screen in Devices also has a daily time limit."
                    )
                } actions: {
                    Button("Add a device") { adds = true }
                        .disabled(isOffline)
                }
            }
        }
        .navigationTitle("Internet blocking")
        .toolbar {
            if !devices.schedules.isHidden {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add a device", systemImage: "plus") { adds = true }
                        .disabled(isOffline || devices.schedules.value == nil)
                        .accessibilityIdentifier("addBlockedDevice")
                }
            }
        }
        .refreshable {
            await devices.refresh()
            await devices.loadAllTimeLimits()
        }
        .task { await devices.loadAllTimeLimits() }
        .sheet(isPresented: $adds) {
            AddBlockedDeviceSheet(listed: Set(all.map(\.mac)))
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ list: [DeviceBlocking]) -> some View {
        if !list.isEmpty {
            Section(title) {
                ForEach(list) { blocking in
                    NavigationLink(value: Route.device(blocking.mac)) {
                        BlockingRow(blocking: blocking)
                    }
                }
                .loadState(devices.schedules)
            }
        }
    }
}

/// *Add a device* (01 › More, *Internet blocking*): a device that isn't in the list, then the schedule editor, which
/// starts from all week, as *Block internet* does. Saving turns *Block internet* on, also for all week unchanged.
struct AddBlockedDeviceSheet: View {
    /// The MAC addresses of the devices in the list already.
    var listed: Set<String>
    @Environment(DevicesStore.self) private var devices
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var picked: DeviceSummary?

    var body: some View {
        if let picked, let mac = picked.mac {
            DeviceScheduleEditor(mac: mac, title: Text(verbatim: DeviceRow.name(picked)), isNew: true)
        } else {
            NavigationStack {
                picker
                    .navigationTitle("Add a device")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { dismiss() }
                        }
                    }
            }
        }
    }

    /// The devices that aren't in the list, and match the search: connected ones by name, then offline ones by when
    /// they were last seen.
    static func candidates(_ devices: [DeviceSummary], listed: Set<String>, search: String) -> [DeviceSummary] {
        DeviceList.sorted(DeviceList.filtered(devices, filter: .all, search: search, blocked: []), by: .name)
            .filter { $0.mac.map { !listed.contains($0) } ?? false }
    }

    private var picker: some View {
        let shown = Self.candidates(devices.all, listed: listed, search: search)
        let connected = shown.filter(\.isConnected)
        let offline = shown.filter { !$0.isConnected }
        return List {
            if devices.list.isPlaceholder {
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
                        row(device)
                    }
                }
            }
            if !offline.isEmpty {
                Section("Offline") {
                    ForEach(offline, id: \.mac) { device in
                        row(device)
                    }
                }
            }
            CouldntUpdate(loaded: devices.list) { await devices.refresh() }
        }
        .overlay {
            if shown.isEmpty, devices.list.value != nil {
                if search.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView(
                        "No other devices", systemImage: "laptopcomputer.and.iphone",
                        description: Text("Every device is in Internet blocking already."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .searchable(
            text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name, IP or MAC address")
    }

    private func row(_ device: DeviceSummary) -> some View {
        OpeningRow {
            picked = device
        } label: {
            DeviceRow(device: device, badges: device.mac == devices.thisDevice ? [.thisDevice] : [])
        }
    }
}

/// A device in Internet blocking: its schedule and its daily time limit.
struct DeviceBlocking: Identifiable, Equatable {
    var mac: String
    var device: DeviceSummary?
    /// A schedule with blocked times, unless it's *Block internet*'s all-week one and off.
    var schedule: Schedule?
    /// A daily time limit below a whole day on some day.
    var limit: DeviceTimeLimit?

    var id: String { mac }

    static let placeholder = DeviceBlocking(mac: "")

    /// The devices with a schedule that has blocked times, or a time limit below a day on some day, by name. An all-week
    /// schedule that's off doesn't count: it's what *Block internet* leaves when it's turned off (03 › Quirks to keep).
    static func list(
        devices: [DeviceSummary], schedules: [Schedule], limits: [String: DeviceTimeLimit]
    ) -> [DeviceBlocking] {
        var list: [String: DeviceBlocking] = [:]
        for schedule in schedules where !schedule.spans.isEmpty && (schedule.isEnabled || !schedule.blocksAllWeek) {
            guard let mac = schedule.id?.uppercased() else { continue }
            list[mac, default: DeviceBlocking(mac: mac)].schedule = schedule
        }
        for (mac, limit) in limits where limit.limit?.hasLimit == true {
            list[mac.uppercased(), default: DeviceBlocking(mac: mac.uppercased())].limit = limit
        }
        let byMAC = Dictionary(devices.compactMap { device in device.mac.map { ($0, device) } }) { a, _ in a }
        return list.values.map { blocking in
            var blocking = blocking
            blocking.device = byMAC[blocking.mac]
            return blocking
        }.sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.mac < b.mac : order == .orderedAscending
        }
    }

    init(mac: String, device: DeviceSummary? = nil, schedule: Schedule? = nil, limit: DeviceTimeLimit? = nil) {
        self.mac = mac
        self.device = device
        self.schedule = schedule
        self.limit = limit
    }

    var name: String { device.map(DeviceRow.name) ?? mac }

    /// In *On*: its schedule or its time limit is on.
    var isOn: Bool { schedule?.isEnabled == true || limit?.limit?.isEnabled == true }

    /// Blocked now, by its schedule or by a time limit that's used up today: the *Blocked* badge.
    var isBlockedNow: Bool {
        schedule?.isBlockingNow == true || (limit?.limit?.isEnabled == true && limit?.use?.isUsedUp == true)
    }

    /// The lines under its name: when it blocks, an override, and the time limit with today's use. In *On* only what's
    /// on; in *Off* what's kept.
    var lines: [String] {
        // The placeholder while the list loads.
        guard !mac.isEmpty else { return ["Every night, 21:00–07:00", "Time limit: 1 hr every day"] }
        var lines: [String] = []
        if let schedule, schedule.isEnabled || !isOn {
            lines.append(Words.blockedTimes(schedule.summary))
            if schedule.isEnabled, schedule.override != .none {
                lines.append(Words.scheduleNow(schedule))
            }
        }
        if let timeLimit = limit?.limit, timeLimit.isEnabled || !isOn {
            lines.append(String(localized: "Time limit: \(Words.timeLimit(timeLimit.summary))"))
            if timeLimit.isEnabled, let use = limit?.use, let words = Words.timeUse(use) {
                lines.append(words)
            }
        }
        return lines
    }
}

private struct BlockingRow: View {
    var blocking: DeviceBlocking

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: DeviceIcons.symbol(for: blocking.device?.type))
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                // "Blocked" ends the first line, as in the device list.
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(blocking.mac.isEmpty ? "Device name" : blocking.name)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if blocking.isBlockedNow {
                        Badge("Blocked", tint: .orange)
                    }
                }
                ForEach(blocking.lines, id: \.self) { line in
                    Text(line)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            BlockingView()
                .withRoutes()
        }
    }
}

#Preview("Add a device") {
    DemoPreview {
        AddBlockedDeviceSheet(listed: [])
    }
}
