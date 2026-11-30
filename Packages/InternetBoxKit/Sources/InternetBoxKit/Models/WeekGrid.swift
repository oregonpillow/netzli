import Foundation

/// A week in steps of 15 minutes, for the schedule editor (01 › Schedule editor): which of the week's 672 quarter
/// hours, from Monday 00:00 to Sunday 24:00, a schedule blocks; for the Wi-Fi's schedule, when Wi-Fi is off.
///
/// Blocked times may run across midnight, and from Sunday into Monday. `periods` gives them as the router takes them,
/// with a time that runs past Sunday midnight split there (03 › Quirks to keep).
public struct WeekGrid: Sendable, Hashable {
    /// A step: 15 minutes, in seconds.
    public static let step = 900
    /// The steps in a day: 96.
    public static let stepsPerDay = WeekTime.day / step
    /// The steps in the week: 672.
    public static let steps = WeekTime.week / step

    /// A step of a day, e.g. Monday 21:00–21:15: a cell of the editor's grid.
    public struct Cell: Sendable, Hashable {
        public var day: Weekday
        /// The step within the day, from 0 (00:00–00:15) to 95 (23:45–24:00).
        public var step: Int

        public init(day: Weekday, step: Int) {
            self.day = day
            self.step = min(max(step, 0), WeekGrid.stepsPerDay - 1)
        }
    }

    /// The presets (01 › Schedule editor).
    public enum Preset: Sendable, Hashable, CaseIterable {
        /// From Sunday to Thursday night, 21:00–07:00.
        case schoolNights
        /// Every night, 21:00–07:00.
        case everyNight
        case allWeek
    }

    /// Whether each step is blocked, from Monday 00:00–00:15 on.
    private var blocked: [Bool]

    /// Nothing blocked.
    public init() {
        blocked = Array(repeating: false, count: Self.steps)
    }

    /// The steps that blocked periods cover, e.g. a schedule's. A period that begins or ends between two steps covers
    /// the whole steps it touches, so the grid never shows less than the schedule blocks.
    public init(periods: [Schedule.Period]) {
        self.init()
        for period in periods {
            let first = max(0, period.begin) / Self.step
            let end = (min(WeekTime.week, period.end) + Self.step - 1) / Self.step
            for index in first..<max(first, end) { blocked[index] = true }
        }
    }

    public init(_ preset: Preset) {
        self.init()
        switch preset {
        case .schoolNights:
            set(true, on: [.sunday, .monday, .tuesday, .wednesday, .thursday], from: 21 * 60, to: 7 * 60)
        case .everyNight:
            set(true, on: Set(Weekday.allCases), from: 21 * 60, to: 7 * 60)
        case .allWeek:
            blocked = Array(repeating: true, count: Self.steps)
        }
    }

    public subscript(cell: Cell) -> Bool {
        get { blocked[Self.index(of: cell)] }
        set { blocked[Self.index(of: cell)] = newValue }
    }

    public var isEmpty: Bool { !blocked.contains(true) }
    public var isFull: Bool { !blocked.contains(false) }

    /// The blocked periods in seconds since Monday 00:00, as `Scheduler.setDeviceSchedule` and
    /// `Scheduler.setWiFiSchedule` take them: one for each run of blocked steps, so a time that runs past Sunday
    /// midnight is two. `[]` blocks nothing; all week is one period, from 0 to 604 800.
    public var periods: [Schedule.Period] {
        var periods: [Schedule.Period] = []
        var start: Int?
        for index in 0...Self.steps {
            let isBlocked = index < Self.steps && blocked[index]
            if isBlocked, start == nil { start = index }
            if !isBlocked, let first = start {
                periods.append(Schedule.Period(begin: first * Self.step, end: index * Self.step))
                start = nil
            }
        }
        return periods
    }

    /// What it blocks, in words' shape, e.g. Sun–Thu, 21:00–07:00.
    public var summary: ScheduleSummary {
        Schedule(id: nil, isEnabled: true, periods: periods).summary
    }

    /// The blocked steps of a day, in runs, e.g. `84..<96` for 21:00–24:00.
    public func runs(on day: Weekday) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var start: Int?
        for step in 0...Self.stepsPerDay {
            let isBlocked = step < Self.stepsPerDay && self[Cell(day: day, step: step)]
            if isBlocked, start == nil { start = step }
            if !isBlocked, let first = start {
                runs.append(first..<step)
                start = nil
            }
        }
        return runs
    }

    /// Blocks or allows the same time on each of `days`: from `start` to `end`, in minutes after midnight, widened to
    /// whole steps. A time that ends at or before its start runs into the next day, e.g. 21:00–07:00, and from Sunday
    /// into Monday; one that ends where it starts lasts a whole day.
    public mutating func set(_ isBlocked: Bool, on days: Set<Weekday>, from start: Int, to end: Int) {
        let first = min(max(start, 0), 1440) * 60 / Self.step
        let last = (min(max(end, 0), 1440) * 60 + Self.step - 1) / Self.step
        let count = last > first ? last - first : last - first + Self.stepsPerDay
        for day in days {
            let begin = day.rawValue * Self.stepsPerDay + first
            for offset in 0..<count { blocked[(begin + offset) % Self.steps] = isBlocked }
        }
    }

    /// Blocks or allows what a drag over the grid covers: the same steps on each day from one corner to the other,
    /// e.g. from Monday 21:00 to Friday 22:45 covers 21:00–23:00 from Monday to Friday. The corners can come either
    /// way round.
    public mutating func set(_ isBlocked: Bool, from corner: Cell, to other: Cell) {
        let days = min(corner.day.rawValue, other.day.rawValue)...max(corner.day.rawValue, other.day.rawValue)
        let steps = min(corner.step, other.step)...max(corner.step, other.step)
        for day in days {
            for step in steps { blocked[day * Self.stepsPerDay + step] = isBlocked }
        }
    }

    static func index(of cell: Cell) -> Int {
        cell.day.rawValue * stepsPerDay + cell.step
    }
}
