import InternetBoxKit
import SwiftUI

/// A device's daily time limit (01 › Devices): none, the same every day, for weekdays and weekends, or for each day.
/// Saving turns it on (`mst.set`); *No time limit* deletes it (`mst.delete`).
struct TimeLimitEditor: View {
    let mac: String
    /// The limit the device has; nil if it has none.
    var limit: TimeLimit?
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Kind
    @State private var everyDay: Int
    @State private var weekdays: Int
    @State private var weekend: Int
    /// Monday first.
    @State private var days: [Int]
    @State private var saving = false

    enum Kind: Hashable {
        case noLimit
        case everyDay
        case weekdaysAndWeekend
        case eachDay
    }

    /// The minutes a day of the week has, from 0 to 1440 (no limit).
    static let choices = [0, 15, 30, 45, 60, 90, 120, 150, 180, 210, 240, 300, 360, 420, 480, 600, 720, 1440]

    init(mac: String, limit: TimeLimit?) {
        self.mac = mac
        self.limit = limit
        let minutes = Self.minutes(of: limit) ?? [120, 120, 120, 120, 120, 240, 240]
        let kind: Kind =
            switch limit?.summary ?? .noLimit {
            case .noLimit: .noLimit
            case .everyDay: .everyDay
            case .weekdaysAndWeekend: .weekdaysAndWeekend
            case .perDay: .eachDay
            }
        _kind = State(initialValue: kind)
        _everyDay = State(initialValue: kind == .everyDay ? minutes[0] : 120)
        _weekdays = State(initialValue: minutes[0])
        _weekend = State(initialValue: minutes[5])
        _days = State(initialValue: minutes)
    }

    /// A limit's minutes for each day, Monday first; nil if it doesn't limit any day.
    static func minutes(of limit: TimeLimit?) -> [Int]? {
        guard let limit, limit.hasLimit else { return nil }
        return Weekday.allCases.map(limit.minutes(on:))
    }

    /// The minutes chosen for each day, Monday first; nil for no limit, also when every day has the whole day.
    var chosen: [Int]? {
        let days: [Int] =
            switch kind {
            case .noLimit: []
            case .everyDay: Array(repeating: everyDay, count: 7)
            case .weekdaysAndWeekend: Array(repeating: weekdays, count: 5) + [weekend, weekend]
            case .eachDay: self.days
            }
        return days.contains { $0 < TimeLimit.wholeDay } ? days : nil
    }

    /// Whether saving changes anything: other minutes, or a limit that's off turned on.
    var changesSomething: Bool {
        let current = Self.minutes(of: limit)
        return chosen != current || (chosen != nil && limit?.isEnabled == false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Limit", selection: $kind) {
                        Text("No time limit").tag(Kind.noLimit)
                        Text("Every day").tag(Kind.everyDay)
                        Text("Weekdays and weekends").tag(Kind.weekdaysAndWeekend)
                        Text("Each day").tag(Kind.eachDay)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } footer: {
                    Text("Once a day's time is used up, the router blocks the device's internet until the next day.")
                }
                switch kind {
                case .noLimit:
                    EmptyView()
                case .everyDay:
                    Section {
                        MinutesPicker(title: String(localized: "Every day"), minutes: $everyDay)
                    } footer: {
                        footer
                    }
                case .weekdaysAndWeekend:
                    Section {
                        MinutesPicker(title: String(localized: "Monday to Friday"), minutes: $weekdays)
                        MinutesPicker(title: String(localized: "Saturday and Sunday"), minutes: $weekend)
                    } footer: {
                        footer
                    }
                case .eachDay:
                    Section {
                        ForEach(Weekday.allCases, id: \.self) { day in
                            MinutesPicker(title: Words.dayName(day), minutes: $days[day.rawValue])
                        }
                    } footer: {
                        footer
                    }
                }
            }
            .navigationTitle("Daily time limit")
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
                        Button("Save") {
                            saving = true
                            Task {
                                let saved = await save()
                                saving = false
                                if saved { dismiss() }
                            }
                        }
                        .disabled(!changesSomething)
                    }
                }
            }
        }
        .changeHost()
        .interactiveDismissDisabled(saving || changesSomething)
    }

    @ViewBuilder
    private var footer: some View {
        if limit?.isEnabled == false, Self.minutes(of: limit) != nil {
            Text("This time limit is off now. Saving turns it on.")
        }
    }

    private func save() async -> Bool {
        let mac = mac
        guard let minutes = chosen else {
            let change = Change("mst.delete", arguments: ["mac": .string(mac)], key: "timeLimit:\(mac)") {
                try await $0.mst.delete(mac: mac)
            }
            return await changes.perform(change).result != nil
        }
        let change = Change("mst.set", arguments: ["mac": .string(mac), "enable": true], key: "timeLimit:\(mac)") {
            box in
            if Set(minutes).count == 1 { return try await box.mst.set(mac: mac, minutesPerDay: minutes[0]) }
            return try await box.mst.set(
                mac: mac, allowedTime: Dictionary(uniqueKeysWithValues: zip(Weekday.allCases, minutes)))
        }
        return await changes.perform(change).result != nil
    }
}

/// The time a day has: a menu of times, from none to no limit.
private struct MinutesPicker: View {
    var title: String
    @Binding var minutes: Int

    var body: some View {
        Picker(title, selection: $minutes) {
            ForEach(Self.choices(with: minutes), id: \.self) { choice in
                Text(Words.dailyLimit(choice)).tag(choice)
            }
        }
    }

    /// The choices, with the current one if it's another, e.g. 75 minutes set elsewhere.
    static func choices(with current: Int) -> [Int] {
        Set(TimeLimitEditor.choices + [current]).sorted()
    }
}

#Preview {
    DemoPreview {
        TimeLimitEditor(
            mac: "02:00:00:00:00:0C",
            limit: TimeLimit(
                json: ["enable": true, "allowedTime": ["Mon": 120, "Tue": 120, "Wed": 120, "Thu": 120, "Fri": 120]]))
    }
}
