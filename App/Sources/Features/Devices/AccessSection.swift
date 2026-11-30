import InternetBoxKit
import SwiftUI

/// Internet access (01 › Devices). Without a schedule of its own, a device has *Block internet* and *Set a schedule*;
/// with one, *Parental controls*, the schedule's summary, which opens the editor, and *Delete schedule*. While the
/// schedule is on: what it does now, and *Right now*'s button. Then the daily time limit, which opens its editor.
struct AccessSection: View {
    let mac: String
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    @State private var editsSchedule = false

    var body: some View {
        if !devices.schedules.isHidden || devices.timeLimits[mac]?.isHidden == false {
            let schedule = devices.schedule(for: mac)
            // The all-week schedule of *Block internet* isn't one of its own (01 › Devices).
            let own = schedule.flatMap { $0.blocksAllWeek ? nil : $0 }
            Section {
                LoadedRows(devices.schedules, retry: { await devices.refresh() }) {
                    AccessToggle(mac: mac, schedule: schedule)
                    OpeningRow {
                        editsSchedule = true
                    } label: {
                        if let own {
                            Text("Blocked \(Words.schedule(own.summary))")
                        } else {
                            Text("Set a schedule")
                        }
                    }
                    .disabled(isOffline)
                    .accessibilityIdentifier("schedule")
                    .sheet(isPresented: $editsSchedule) {
                        scheduleEditor(own: own)
                    }
                    // *Block internet*'s schedule shows its state only with an override, e.g. one of pyinternetbox's.
                    if let schedule, schedule.isEnabled, own != nil || schedule.override != .none {
                        ScheduleNow(schedule: schedule)
                        RightNowButton(mac: mac, schedule: schedule)
                    }
                    if own != nil {
                        DeleteScheduleButton(mac: mac)
                    }
                }
                TimeLimitRows(mac: mac)
            } header: {
                Text("Internet access")
            } footer: {
                if !devices.schedules.isHidden, own == nil {
                    Text("Blocks this device's internet until you turn this off.")
                }
            }
        }
    }

    /// The editor for the device's own schedule, or for a new one, which replaces *Block internet*'s. Saving turns it
    /// on (`scheduler.set_device_schedule`).
    private func scheduleEditor(own: Schedule?) -> some View {
        let mac = mac
        let changes = changes
        let isOff = own.map { !$0.isEnabled } ?? false
        return ScheduleEditor(
            title: own == nil ? "Set a schedule" : "Schedule",
            initial: own.map { WeekGrid(periods: $0.periods) } ?? WeekGrid(),
            note: isOff ? String(localized: "Parental controls are off now. Saving turns them on.") : nil,
            savesUnchanged: isOff
        ) { grid in
            let periods = grid.periods
            let change = Change(
                "scheduler.set_device_schedule", arguments: ["mac": .string(mac), "enable": true],
                key: "schedule:\(mac)"
            ) { try await $0.scheduler.setDeviceSchedule(mac: mac, blockedPeriods: periods, enable: true) }
            return await changes.perform(change).result != nil
        }
    }
}

/// *Block internet*, or *Parental controls* with a schedule of its own: on while the device's schedule is on. On:
/// `devices.block`, which also turns on its time limit; off: `devices.unblock`, which turns both off and keeps them.
private struct AccessToggle: View {
    let mac: String
    var schedule: Schedule?
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        let phase = changes.phase(of: "access:\(mac)")
        let isOwn = schedule.map { !$0.blocksAllWeek } ?? false
        Toggle(
            isOn: Binding {
                asked ?? schedule?.isEnabled ?? false
            } set: { on in
                asked = on
                Task {
                    await turn(on)
                    asked = nil
                }
            }
        ) {
            if isOwn {
                ChangeLabel("Parental controls", phase: phase)
            } else {
                ChangeLabel("Block internet", phase: phase)
            }
        }
        .disabled(phase != nil || isOffline)
        .accessibilityIdentifier(isOwn ? "parentalControls" : "blockInternet")
    }

    private func turn(_ on: Bool) async {
        let mac = mac
        await changes.perform(
            Change(on ? "devices.block" : "devices.unblock", arguments: ["mac": .string(mac)], key: "access:\(mac)") {
                box in
                if on { return try await box.devices.block(mac: mac) }
                return try await box.devices.unblock(mac: mac)
            })
    }
}

/// *Right now* (01 › Devices). While the schedule decides, the opposite of what it does now, which ends by itself when
/// the schedule next changes (`scheduler.override_device_schedule` with `until_next_change`): *Allow until the schedule
/// next blocks* while it blocks, *Block until the schedule next allows* while it allows. While an override is on,
/// *Follow the schedule* ends it. *Block internet*'s schedule never changes: it only gets *Follow the schedule*, for an
/// override made elsewhere, e.g. with pyinternetbox.
struct RightNowButton: View {
    enum Choice {
        case follow, allowUntilNextChange, blockUntilNextChange
    }

    let mac: String
    var schedule: Schedule
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        if let choice = Self.choice(for: schedule) {
            let phase = changes.phase(of: "override:\(mac)")
            Button {
                Task { await choose(choice) }
            } label: {
                switch choice {
                case .follow: ChangeLabel("Follow the schedule", phase: phase)
                case .allowUntilNextChange: ChangeLabel("Allow until the schedule next blocks", phase: phase)
                case .blockUntilNextChange: ChangeLabel("Block until the schedule next allows", phase: phase)
                }
            }
            .disabled(phase != nil || isOffline)
            .accessibilityIdentifier("rightNow")
        }
    }

    /// Nil for a schedule that's off, or that never changes and has no override.
    static func choice(for schedule: Schedule) -> Choice? {
        guard schedule.isEnabled else { return nil }
        guard schedule.override == .none else { return .follow }
        guard schedule.nextChange(after: 0) != nil else { return nil }
        return schedule.isBlockingNow ? .allowUntilNextChange : .blockUntilNextChange
    }

    private func choose(_ choice: Choice) async {
        let mac = mac
        let (access, untilNextChange): (InternetBox.Scheduler.Access, Bool) =
            switch choice {
            case .follow: (.schedule, false)
            case .allowUntilNextChange: (.allow, true)
            case .blockUntilNextChange: (.block, true)
            }
        await changes.perform(
            Change(
                "scheduler.override_device_schedule",
                arguments: [
                    "mac": .string(mac), "access": .string(access.rawValue),
                    "until_next_change": .bool(untilNextChange),
                ],
                key: "override:\(mac)"
            ) {
                try await $0.scheduler.overrideDeviceSchedule(
                    mac: mac, access: access, untilNextChange: untilNextChange)
            }
        )
    }
}

/// *Delete schedule* (`scheduler.remove_device_schedule`): it can't be undone, so it asks first (01 › Safety).
private struct DeleteScheduleButton: View {
    let mac: String
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        let phase = changes.phase(of: "schedule:\(mac)")
        Button(role: .destructive) {
            Task { await delete() }
        } label: {
            ChangeLabel("Delete schedule", phase: phase)
        }
        .disabled(phase != nil || isOffline)
        .accessibilityIdentifier("deleteSchedule")
    }

    private func delete() async {
        let mac = mac
        await changes.perform(
            Change(
                "scheduler.remove_device_schedule", arguments: ["mac": .string(mac)], key: "schedule:\(mac)",
                question: String(
                    localized: "Delete this schedule? The device's internet is no longer blocked at its times."),
                confirm: String(localized: "Delete")
            ) { try await $0.scheduler.removeDeviceSchedule(mac: mac) })
    }
}

/// "Blocked now, until 07:00", kept current.
struct ScheduleNow: View {
    var schedule: Schedule

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Text(Words.scheduleNow(schedule, now: context.date))
                .foregroundStyle(schedule.isBlockingNow ? Color.orange : Color.secondary)
                .accessibilityIdentifier("scheduleNow")
        }
    }
}

/// The daily time limit and today's use (`mst.config`, `mst.stats`); it opens the time limit's editor.
struct TimeLimitRows: View {
    let mac: String
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    @State private var edits = false

    var body: some View {
        if let loaded = devices.timeLimits[mac] {
            LoadedRows(loaded, retry: reload) {
                let limit = loaded.value?.limit
                OpeningRow {
                    edits = true
                } label: {
                    LabeledContent {
                        Text(Self.words(for: limit))
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.secondary)
                    } label: {
                        ChangeLabel("Daily time limit", phase: changes.phase(of: "timeLimit:\(mac)"))
                    }
                }
                .disabled(isOffline || loaded.value == nil)
                .accessibilityIdentifier("timeLimit")
                .sheet(isPresented: $edits) {
                    TimeLimitEditor(mac: mac, limit: devices.timeLimits[mac]?.value?.limit)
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

    /// "2 hr on weekdays, 4 hr at weekends", "Off" for a limit that's off, or "No time limit", also for one of 1440
    /// minutes a day, e.g. the one `devices.block` makes, which `devices.unblock` turns off.
    static func words(for limit: TimeLimit?) -> String {
        guard let limit, limit.hasLimit else { return Words.timeLimit(.noLimit) }
        return limit.isEnabled ? Words.timeLimit(limit.summary) : Words.onOff(false)
    }
}
