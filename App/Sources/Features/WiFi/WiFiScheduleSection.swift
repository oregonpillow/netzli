import InternetBoxKit
import SwiftUI

/// The Wi-Fi schedule (01 › Wi-Fi): when Wi-Fi is off, e.g. at night. With a schedule: its switch, which asks first
/// when turning it on, its times, which open the editor, and *Delete schedule*. Without one: *Set a schedule*.
struct WiFiScheduleSection: View {
    /// Opens the editor with the schedule as it is: nil for a new one.
    var edit: (Schedule?) -> Void
    @Environment(WiFiStore.self) private var wifi
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    static let functions = [
        "scheduler.enable_wifi_schedule", "scheduler.set_wifi_schedule", "scheduler.remove_wifi_schedule",
    ]

    var body: some View {
        if !wifi.schedule.isHidden {
            Section {
                LoadedRows(wifi.schedule, retry: { await wifi.refresh() }) {
                    // One change at a time for the whole schedule.
                    let busy = Self.functions.contains(where: changes.isBusy) || isOffline
                    let saving = changes.phase(of: "scheduler.set_wifi_schedule")
                    if let schedule = wifi.schedule.value ?? nil {
                        WiFiScheduleToggle(schedule: schedule, busy: busy)
                        OpeningRow {
                            edit(schedule)
                        } label: {
                            LabeledContent {
                                Text(Words.blockedTimes(schedule.summary))
                                    .multilineTextAlignment(.trailing)
                                    .foregroundStyle(.secondary)
                            } label: {
                                ChangeLabel("Wi-Fi off", phase: saving)
                            }
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("wifiScheduleTimes")
                        DeleteWiFiScheduleButton(busy: busy)
                    } else {
                        Button {
                            edit(nil)
                        } label: {
                            ChangeLabel("Set a schedule", phase: saving)
                        }
                        .disabled(busy || wifi.schedule.value == nil)
                        .accessibilityIdentifier("setWiFiSchedule")
                    }
                }
            } header: {
                Text("Schedule")
            } footer: {
                Text("A schedule turns Wi-Fi off at set times, e.g. at night.")
            }
        }
    }
}

/// The Wi-Fi schedule on or off, keeping its times (`scheduler.enable_wifi_schedule`). Turning it on asks first, and
/// warns when this iPhone is on Wi-Fi. A schedule without times can't come on: saving times turns it on.
struct WiFiScheduleToggle: View {
    var schedule: Schedule
    var busy: Bool
    @Environment(ChangeCoordinator.self) private var changes
    /// Where it was switched to, until the router's answer is read back.
    @State private var asked: Bool?

    var body: some View {
        Toggle(
            isOn: Binding {
                asked ?? schedule.isEnabled
            } set: { on in
                asked = on
                Task {
                    await changes.perform(Self.change(on, schedule: schedule))
                    asked = nil
                }
            }
        ) {
            ChangeLabel("Wi-Fi schedule", phase: changes.phase(of: "scheduler.enable_wifi_schedule"))
        }
        .disabled(busy || (!schedule.isEnabled && schedule.spans.isEmpty))
        .accessibilityIdentifier("wifiSchedule")
    }

    /// Turning the schedule on cuts this iPhone off at once only if Wi-Fi is then off.
    static func change(_ on: Bool, schedule: Schedule, now: Date = .now) -> Change<RouterAnswer> {
        let offNow = schedule.span(containing: WeekTime.seconds(of: now)) != nil
        return Change(
            "scheduler.enable_wifi_schedule", arguments: ["enable": .bool(on)],
            cutsOff: on ? .wifiSchedule(offNow: offNow) : .nothing
        ) { try await $0.scheduler.enableWiFiSchedule(enable: on) }
    }
}

/// *Delete schedule* (`scheduler.remove_wifi_schedule`): it can't be undone, so it asks first (01 › Safety).
struct DeleteWiFiScheduleButton: View {
    var busy: Bool
    @Environment(ChangeCoordinator.self) private var changes

    var body: some View {
        Button(role: .destructive) {
            Task { await changes.perform(Self.change) }
        } label: {
            ChangeLabel("Delete schedule", phase: changes.phase(of: "scheduler.remove_wifi_schedule"))
        }
        .disabled(busy)
        .accessibilityIdentifier("deleteWiFiSchedule")
    }

    static var change: Change<RouterAnswer> {
        Change(
            "scheduler.remove_wifi_schedule",
            question: String(localized: "Delete the Wi-Fi schedule? Wi-Fi then stays on."),
            confirm: String(localized: "Delete")
        ) { try await $0.scheduler.removeWiFiSchedule() }
    }
}

/// The schedule editor for the Wi-Fi schedule (01 › Schedule editor): saving sends the off times and turns the schedule
/// on (`scheduler.set_wifi_schedule`), which asks first, and warns when this iPhone is on Wi-Fi.
struct WiFiScheduleEditor: View {
    /// The schedule as it was when the editor opened: nil for a new one.
    var schedule: Schedule?
    @Environment(ChangeCoordinator.self) private var changes

    var body: some View {
        let isOn = schedule?.isEnabled == true
        let changes = changes
        ScheduleEditor(
            title: "Wi-Fi schedule", kind: .wifi, initial: schedule.map { WeekGrid(periods: $0.periods) } ?? WeekGrid(),
            note: schedule != nil && !isOn
                ? String(localized: "The Wi-Fi schedule is off now. Saving turns it on.") : nil,
            savesUnchanged: schedule != nil && !isOn
        ) { grid in
            await changes.perform(Self.change(grid, isOn: isOn)).result != nil
        }
    }

    /// The off times, with the schedule on: it cuts this iPhone off at once only if Wi-Fi is then off. While it's on
    /// already, the question's button says "Save".
    static func change(_ grid: WeekGrid, isOn: Bool, now: Date = .now) -> Change<RouterAnswer> {
        let periods = grid.periods
        let offNow =
            Schedule(id: nil, isEnabled: true, periods: periods).span(containing: WeekTime.seconds(of: now)) != nil
        return Change(
            "scheduler.set_wifi_schedule",
            arguments: [
                "off_periods": .array(periods.map { ["begin": JSONValue($0.begin), "end": JSONValue($0.end)] }),
                "enable": true,
            ],
            confirm: isOn ? String(localized: "Save") : nil,
            details: [ChangeDetail(label: String(localized: "Wi-Fi off"), value: Words.blockedTimes(grid.summary))],
            cutsOff: .wifiSchedule(offNow: offNow)
        ) { try await $0.scheduler.setWiFiSchedule(offPeriods: periods, enable: true) }
    }
}

#Preview {
    DemoPreview {
        List {
            WiFiScheduleSection { _ in }
        }
    }
}

#Preview("Editor") {
    DemoPreview {
        WiFiScheduleEditor(
            schedule: Schedule(
                id: "wl0", isEnabled: false, periods: WeekGrid(.everyNight).periods, value: "Enable"))
    }
}
