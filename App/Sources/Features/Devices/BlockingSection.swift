import InternetBoxKit
import SwiftUI

/// Internet blocking (01 › Devices): *Block internet*, and *Schedule*, which says when it blocks and opens the editor:
/// "Always" without a schedule of its own. With one: *Delete schedule*, and while it's on, what it does now and *Right
/// now*'s button. Then the daily time limit, which opens its editor, and which *Block internet* turns on and off too.
struct BlockingSection: View {
    let mac: String
    @Environment(DevicesStore.self) private var devices
    @Environment(\.isOffline) private var isOffline
    @State private var editsSchedule = false

    var body: some View {
        if !devices.schedules.isHidden || devices.timeLimits[mac]?.isHidden == false {
            let schedule = devices.schedule(for: mac)
            // The all-week schedule of *Block internet* isn't one of its own (01 › Devices).
            let own = schedule.flatMap { $0.blocksAllWeek ? nil : $0 }
            Section {
                LoadedRows(devices.schedules, retry: { await devices.refresh() }) {
                    BlockInternetToggle(mac: mac, schedule: schedule)
                    OpeningRow {
                        editsSchedule = true
                    } label: {
                        LabeledContent {
                            Text(Words.blockedTimes(own?.summary ?? .allWeek))
                                .multilineTextAlignment(.trailing)
                                .foregroundStyle(.secondary)
                        } label: {
                            Text("Schedule")
                        }
                    }
                    .disabled(isOffline)
                    .accessibilityIdentifier("schedule")
                    .sheet(isPresented: $editsSchedule) {
                        DeviceScheduleEditor(mac: mac, title: Text("Schedule"))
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
                Text("Internet blocking")
            } footer: {
                if devices.schedules.value != nil {
                    Text(Self.footer(ownSchedule: own != nil, timeLimit: devices.timeLimits[mac]?.value?.limit))
                }
            }
        }
    }

    /// What *Block internet* does: it blocks always, or at the schedule's times, and it turns the daily time limit on
    /// and off too (`devices.block`, `devices.unblock`), which is worth saying when the device has one.
    static func footer(ownSchedule: Bool, timeLimit: TimeLimit?) -> String {
        switch (ownSchedule, timeLimit?.hasLimit == true) {
        case (false, false):
            String(localized: "Blocks this device's internet until you turn this off.")
        case (false, true):
            String(
                localized:
                    "Blocks this device's internet until you turn this off. It also turns the daily time limit on and off."
            )
        case (true, false):
            String(localized: "Blocks this device's internet at the schedule's times.")
        case (true, true):
            String(
                localized:
                    "Blocks this device's internet at the schedule's times. It also turns the daily time limit on and off."
            )
        }
    }
}

/// The editor for a device's own schedule, or for a new one, from all week, which is what "Always" means; the new one
/// replaces *Block internet*'s. Saving turns it on (`scheduler.set_device_schedule`), and so *Block internet*. From the
/// device's screen, and from *Add a device* in Internet blocking.
struct DeviceScheduleEditor: View {
    let mac: String
    var title: Text
    /// A device that isn't in Internet blocking yet: saving all week as it is blocks it always.
    var isNew = false
    @Environment(DevicesStore.self) private var devices
    @Environment(ChangeCoordinator.self) private var changes

    var body: some View {
        let schedule = devices.schedule(for: mac)
        let own = schedule.flatMap { $0.blocksAllWeek ? nil : $0 }
        let isOn = schedule?.isEnabled == true
        let mac = mac
        let changes = changes
        ScheduleEditor(
            title: title,
            initial: own.map { WeekGrid(periods: $0.periods) } ?? WeekGrid(.allWeek),
            note: isOn ? nil : String(localized: "Block internet is off now. Saving turns it on."),
            savesUnchanged: isNew || (own != nil && !isOn)
        ) { grid in
            await changes.perform(Self.change(mac: mac, grid: grid)).result != nil
        }
    }

    /// `scheduler.set_device_schedule`, with the schedule on.
    static func change(mac: String, grid: WeekGrid) -> Change<RouterAnswer> {
        let periods = grid.periods
        return Change(
            "scheduler.set_device_schedule", arguments: ["mac": .string(mac), "enable": true], key: "schedule:\(mac)"
        ) { try await $0.scheduler.setDeviceSchedule(mac: mac, blockedPeriods: periods, enable: true) }
    }
}

/// *Block internet*: on while the device's schedule is on, whether or not it's one of its own, as the router has one
/// switch for both. On: `devices.block`, which also turns on its time limit; off: `devices.unblock`, which turns both
/// off and keeps them.
private struct BlockInternetToggle: View {
    let mac: String
    var schedule: Schedule?
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        let phase = changes.phase(of: "access:\(mac)")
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
            ChangeLabel("Block internet", phase: phase)
        }
        .disabled(phase != nil || isOffline)
        .accessibilityIdentifier("blockInternet")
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
