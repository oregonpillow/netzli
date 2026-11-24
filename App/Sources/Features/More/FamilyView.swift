import InternetBoxKit
import SwiftUI

/// More › Family (01): every device with a schedule that blocks some time, or a daily time limit below 24 hours,
/// with whether it's blocked now and today's use. *Block internet* counts only while it's on. *Add a device* comes
/// with P3.
struct FamilyView: View {
    @Environment(DevicesStore.self) private var devices

    var body: some View {
        let members = FamilyMember.list(
            devices: devices.all, schedules: devices.schedules.value ?? [], limits: devices.allTimeLimits.value ?? [:])
        List {
            ForEach(members) { member in
                NavigationLink(value: Route.device(member.mac)) {
                    FamilyRow(member: member)
                }
            }
            .loadState(devices.schedules)
            if devices.allTimeLimits.isPlaceholder, members.isEmpty {
                ForEach(0..<2, id: \.self) { _ in
                    FamilyRow(member: .placeholder)
                }
                .redacted(reason: .placeholder)
            }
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
            if members.isEmpty, !devices.allTimeLimits.isPlaceholder, devices.schedules.value != nil {
                ContentUnavailableView(
                    "No device has a schedule yet.", systemImage: "figure.and.child.holdinghands",
                    description: Text("Schedules and daily time limits limit when a device can use the internet."))
            }
        }
        .navigationTitle("Family")
        .refreshable {
            await devices.refresh()
            await devices.loadAllTimeLimits()
        }
        .task { await devices.loadAllTimeLimits() }
    }
}

/// A device in Family: its schedule and time limit.
struct FamilyMember: Identifiable, Equatable {
    var mac: String
    var device: DeviceSummary?
    var schedule: Schedule?
    var limit: DeviceTimeLimit?

    var id: String { mac }

    static let placeholder = FamilyMember(mac: "", device: nil, schedule: nil, limit: nil)

    /// The devices with a schedule that has blocked times, or a time limit below a day on some day, by name. An all-week
    /// schedule that's off doesn't count: it's what *Block internet* leaves when it's turned off (03 › Quirks to keep).
    static func list(
        devices: [DeviceSummary], schedules: [Schedule], limits: [String: DeviceTimeLimit]
    ) -> [FamilyMember] {
        var members: [String: FamilyMember] = [:]
        for schedule in schedules where !schedule.spans.isEmpty && (schedule.isEnabled || !schedule.blocksAllWeek) {
            guard let mac = schedule.id?.uppercased() else { continue }
            members[mac, default: FamilyMember(mac: mac)].schedule = schedule
        }
        for (mac, limit) in limits where limit.limit?.hasLimit == true {
            members[mac.uppercased(), default: FamilyMember(mac: mac.uppercased())].limit = limit
        }
        let byMAC = Dictionary(devices.compactMap { device in device.mac.map { ($0, device) } }) { a, _ in a }
        return members.values.map { member in
            var member = member
            member.device = byMAC[member.mac]
            return member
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
}

private struct FamilyRow: View {
    var member: FamilyMember

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: DeviceIcons.symbol(for: member.device?.type))
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(member.device == nil && member.mac.isEmpty ? "Device name" : member.name)
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(lines(now: context.date), id: \.self) { line in
                            Text(line)
                        }
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func lines(now: Date) -> [String] {
        // The placeholder while the list loads.
        guard !member.mac.isEmpty else { return ["Blocked now, until 07:00", "Blocked every night, 21:00–07:00"] }
        var lines: [String] = []
        if let schedule = member.schedule {
            if !schedule.isEnabled {
                lines.append(String(localized: "Parental controls off"))
            } else if schedule.blocksAllWeek {
                lines.append(
                    schedule.override == .none
                        ? String(localized: "Internet blocked") : Words.scheduleNow(schedule, now: now))
            } else {
                lines.append(Words.scheduleNow(schedule, now: now))
                lines.append(String(localized: "Blocked \(Words.schedule(schedule.summary))"))
            }
        }
        if let limit = member.limit?.limit {
            if limit.isEnabled {
                lines.append(Words.timeLimit(limit.summary))
                if let use = member.limit?.use, let words = Words.timeUse(use) { lines.append(words) }
            } else {
                lines.append(String(localized: "Daily time limit off"))
            }
        }
        return lines
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            FamilyView()
                .withRoutes()
        }
    }
}
