import InternetBoxKit
import SwiftUI

/// The schedule editor (01 › Schedule editor): the presets, the week grid, and what it blocks in words. A device's
/// schedule uses it, and the Wi-Fi schedule, for when Wi-Fi is off.
struct ScheduleEditor: View {
    /// What the schedule turns off.
    enum Kind {
        /// A device's internet (01 › Devices).
        case internet
        /// The Wi-Fi (01 › Wi-Fi). It can't be off all week: its switch does that.
        case wifi
    }

    var title: Text
    var kind: Kind
    var initial: WeekGrid
    /// A line about what saving does, e.g. that it turns the schedule on.
    var note: String?
    /// Saving does something even without new times, e.g. it turns the schedule on.
    var savesUnchanged = false
    /// Makes the change; true if it was made, and the editor closes.
    var save: (WeekGrid) async -> Bool
    @State private var grid: WeekGrid
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        title: LocalizedStringKey, kind: Kind = .internet, initial: WeekGrid, note: String? = nil,
        savesUnchanged: Bool = false, save: @escaping (WeekGrid) async -> Bool
    ) {
        self.init(
            title: Text(title), kind: kind, initial: initial, note: note, savesUnchanged: savesUnchanged, save: save)
    }

    /// - Parameter title: e.g. a device's name, as `Text(verbatim:)`.
    init(
        title: Text, kind: Kind = .internet, initial: WeekGrid, note: String? = nil, savesUnchanged: Bool = false,
        save: @escaping (WeekGrid) async -> Bool
    ) {
        self.title = title
        self.kind = kind
        self.initial = initial
        self.note = note
        self.savesUnchanged = savesUnchanged
        self.save = save
        _grid = State(initialValue: initial)
    }

    /// Whether the Wi-Fi would be off all week, which its schedule can't do.
    private var isWiFiOffAllWeek: Bool { kind == .wifi && grid.isFull }

    /// The summary, and how the grid works.
    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Self.summary(of: grid, kind: kind))
                .font(.headline)
                .accessibilityIdentifier("scheduleSummary")
            if isWiFiOffAllWeek {
                Text("Wi-Fi can't be off all week on a schedule. Its switch turns it off.")
                    .foregroundStyle(.red)
            }
            switch kind {
            case .internet: Text("Drag over times to block them, or over blocked times to allow them again.")
            case .wifi: Text("Drag over times to turn Wi-Fi off then, or over off times to turn it on again.")
            }
            if let note {
                Text(note)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal) {
                    HStack {
                        Button("School nights") { grid = WeekGrid(.schoolNights) }
                        Button("Every night") { grid = WeekGrid(.everyNight) }
                        if kind == .internet {
                            Button("All week") { grid = WeekGrid(.allWeek) }
                        }
                        Button("Clear") { grid = WeekGrid() }
                            .disabled(grid.isEmpty)
                    }
                    .buttonStyle(.bordered)
                }
                .scrollIndicators(.hidden)
                if dynamicTypeSize.isAccessibilitySize {
                    // The grid keeps a height a finger can drag over, and the text scrolls on its own: a drag over the
                    // grid can't scroll.
                    WeekGridView(grid: $grid, kind: kind)
                        .frame(minHeight: 300)
                    ScrollView {
                        notes
                    }
                } else {
                    WeekGridView(grid: $grid, kind: kind)
                    notes
                        // All of it: the grid takes the height that's left.
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding([.horizontal, .bottom])
            .navigationTitle(title)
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
                                let saved = await save(grid)
                                saving = false
                                if saved { dismiss() }
                            }
                        }
                        .disabled(grid.isEmpty || isWiFiOffAllWeek || (grid == initial && !savesUnchanged))
                    }
                }
            }
        }
        .changeHost()
        // A drag over the grid doesn't close the sheet.
        .interactiveDismissDisabled()
    }

    /// "Blocked Sun–Thu, 21:00–07:00", "Blocked all week" or "Nothing blocked"; for the Wi-Fi "Wi-Fi off every night,
    /// 00:00–06:00" or "Wi-Fi always on".
    static func summary(of grid: WeekGrid, kind: Kind = .internet) -> String {
        switch (kind, grid.isEmpty) {
        case (.internet, true): String(localized: "Nothing blocked")
        case (.internet, false): String(localized: "Blocked \(Words.schedule(grid.summary))")
        case (.wifi, true): String(localized: "Wi-Fi always on")
        case (.wifi, false): String(localized: "Wi-Fi off \(Words.schedule(grid.summary))")
        }
    }
}

/// The week grid (01 › Schedule editor): Monday to Sunday by 24 hours, in steps of 15 minutes. A drag blocks the same
/// times on each day it covers, or allows them again when it starts on a blocked time. For VoiceOver, each hour of each
/// day is an element that blocks or allows the whole hour.
struct WeekGridView: View {
    @Binding var grid: WeekGrid
    var kind = ScheduleEditor.Kind.internet
    @State private var drag: Drag?

    private struct Drag {
        var start: WeekGrid.Cell
        var current: WeekGrid.Cell
        /// Whether it blocks, or allows.
        var blocks: Bool
        var before: WeekGrid
    }

    /// Where the columns and steps are.
    private struct Layout {
        static let labels: CGFloat = 44
        var size: CGSize

        var column: CGFloat { (size.width - Self.labels) / 7 }
        var step: CGFloat { size.height / CGFloat(WeekGrid.stepsPerDay) }

        func cell(at point: CGPoint) -> WeekGrid.Cell {
            let day = min(max(Int(((point.x - Self.labels) / column).rounded(.down)), 0), 6)
            return WeekGrid.Cell(day: Weekday(rawValue: day) ?? .monday, step: Int((point.y / step).rounded(.down)))
        }

        func rect(_ day: Weekday, _ steps: Range<Int>) -> CGRect {
            CGRect(
                x: Self.labels + CGFloat(day.rawValue) * column + 1.5, y: CGFloat(steps.lowerBound) * step,
                width: column - 3, height: CGFloat(steps.count) * step)
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: Layout.labels, height: 1)
                ForEach(Weekday.allCases, id: \.self) { day in
                    Text(Words.day(day))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            GeometryReader { proxy in
                let layout = Layout(size: proxy.size)
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in draw(in: &context, layout) }
                    ForEach(Array(stride(from: 0, to: 24, by: 3)), id: \.self) { hour in
                        Text(Words.time(minutes: hour * 60))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(width: Layout.labels - 6, alignment: .leading)
                            .offset(y: CGFloat(hour * 4) * layout.step - (hour == 0 ? 0 : 7))
                    }
                }
                .contentShape(.rect)
                .gesture(dragGesture(layout))
                .sensoryFeedback(.selection, trigger: drag?.current)
                .accessibilityChildren { hours }
                .accessibilityIdentifier("weekGrid")
            }
        }
        // Its labels fit their columns up to this size; VoiceOver reads each hour in full (`hours`).
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func draw(in context: inout GraphicsContext, _ layout: Layout) {
        for day in Weekday.allCases {
            let column = layout.rect(day, 0..<WeekGrid.stepsPerDay)
            context.fill(Path(roundedRect: column, cornerRadius: 4), with: .color(Color(uiColor: .tertiarySystemFill)))
            for hour in stride(from: 3, to: 24, by: 3) {
                let y = CGFloat(hour * 4) * layout.step
                context.fill(
                    Path(CGRect(x: column.minX, y: y - 0.25, width: column.width, height: 0.5)),
                    with: .color(Color(uiColor: .separator)))
            }
            for run in grid.runs(on: day) {
                context.fill(Path(roundedRect: layout.rect(day, run), cornerRadius: 3), with: .color(.orange))
            }
        }
    }

    private func dragGesture(_ layout: Layout) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                var current =
                    drag
                    ?? {
                        let cell = layout.cell(at: value.startLocation)
                        return Drag(start: cell, current: cell, blocks: !grid[cell], before: grid)
                    }()
                current.current = layout.cell(at: value.location)
                drag = current
                var updated = current.before
                updated.set(current.blocks, from: current.start, to: current.current)
                if updated != grid { grid = updated }
            }
            .onEnded { _ in drag = nil }
    }

    /// An element for each hour of each day, for VoiceOver.
    private var hours: some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: Layout.labels)
            ForEach(Weekday.allCases, id: \.self) { day in
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { hour in
                        let from = Words.time(minutes: hour * 60)
                        let to = Words.time(minutes: (hour + 1) * 60)
                        Rectangle()
                            .accessibilityLabel("\(Words.dayName(day)), \(from) to \(to)")
                            .accessibilityValue(Self.state(of: hour, on: day, in: grid, kind: kind))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { toggle(hour, on: day) }
                            .accessibilityIdentifier("hour")
                    }
                }
                // A day at a time, with VoiceOver's rotor (Containers), rather than 24 hours each.
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Words.dayName(day))
            }
        }
    }

    /// How many of an hour's four steps are blocked.
    static func blockedSteps(of hour: Int, on day: Weekday, in grid: WeekGrid) -> Int {
        (hour * 4..<hour * 4 + 4).filter { grid[WeekGrid.Cell(day: day, step: $0)] }.count
    }

    /// "Blocked", "Allowed", or "Blocked for 30 min"; for the Wi-Fi "Wi-Fi off", "Wi-Fi on" or "Wi-Fi off for 30 min".
    static func state(of hour: Int, on day: Weekday, in grid: WeekGrid, kind: ScheduleEditor.Kind = .internet) -> String
    {
        switch (kind, blockedSteps(of: hour, on: day, in: grid)) {
        case (.internet, 0): String(localized: "Allowed")
        case (.internet, 4): String(localized: "Blocked")
        case (.internet, let steps): String(localized: "Blocked for \(Words.minutes(steps * 15))")
        case (.wifi, 0): String(localized: "Wi-Fi on")
        case (.wifi, 4): String(localized: "Wi-Fi off")
        case (.wifi, let steps): String(localized: "Wi-Fi off for \(Words.minutes(steps * 15))")
        }
    }

    /// Blocks the whole hour, or allows it if it's all blocked.
    private func toggle(_ hour: Int, on day: Weekday) {
        let blocks = Self.blockedSteps(of: hour, on: day, in: grid) < 4
        grid.set(
            blocks, from: WeekGrid.Cell(day: day, step: hour * 4), to: WeekGrid.Cell(day: day, step: hour * 4 + 3))
    }
}

#Preview {
    DemoPreview {
        ScheduleEditor(title: "Schedule", initial: WeekGrid(.schoolNights)) { _ in true }
    }
}

#Preview("Wi-Fi") {
    DemoPreview {
        ScheduleEditor(title: "Wi-Fi schedule", kind: .wifi, initial: WeekGrid(.everyNight)) { _ in true }
    }
}
