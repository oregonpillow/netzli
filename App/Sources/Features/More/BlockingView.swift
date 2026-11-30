import InternetBoxKit
import SwiftUI

/// More › Internet blocking (01): the devices with blocking set up, always, on a schedule or after a daily time limit,
/// in *On* and *Off*, with a *Blocked* badge while it's blocked now. *Add a device* comes with P3.4.
struct BlockingView: View {
    @Environment(DevicesStore.self) private var devices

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
                ContentUnavailableView(
                    "No device is blocked", systemImage: "hand.raised",
                    description: Text(
                        "Block a device's internet on its screen in Devices: always, at set times or after a daily time limit."
                    ))
            }
        }
        .navigationTitle("Internet blocking")
        .refreshable {
            await devices.refresh()
            await devices.loadAllTimeLimits()
        }
        .task { await devices.loadAllTimeLimits() }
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
