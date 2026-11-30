import Foundation

/// A day of the week, Monday first, as schedules and time limits count them.
public enum Weekday: Int, Sendable, Hashable, Codable, CaseIterable, Comparable {
    case monday, tuesday, wednesday, thursday, friday, saturday, sunday

    /// The key in a time limit's `allowedTime`, e.g. "Mon".
    public var routerKey: String { ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][rawValue] }

    public var isWeekend: Bool { self == .saturday || self == .sunday }

    public var next: Weekday { Weekday(rawValue: (rawValue + 1) % 7)! }
    public var previous: Weekday { Weekday(rawValue: (rawValue + 6) % 7)! }

    /// `Calendar`'s number of this day: 1 is Sunday.
    public var calendarWeekday: Int { (rawValue + 1) % 7 + 1 }

    public init(of date: Date, calendar: Calendar = .current) {
        self = Weekday(rawValue: (calendar.component(.weekday, from: date) + 5) % 7)!
    }

    public static func < (lhs: Weekday, rhs: Weekday) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Days in runs of days that follow each other, also across the week's end: Sun, Mon, Tue, Wed and Thu are one
    /// run, Sun–Thu. In the week's order, by the first day.
    public static func runs(of days: Set<Weekday>) -> [ClosedRun] {
        guard days.count < 7 else { return [ClosedRun(first: .monday, last: .sunday)] }
        return days.filter { !days.contains($0.previous) }.sorted().map { first in
            var last = first
            while days.contains(last.next) { last = last.next }
            return ClosedRun(first: first, last: last)
        }
    }

    /// Days from `first` to `last`, e.g. Sun–Thu.
    public struct ClosedRun: Sendable, Hashable {
        public var first: Weekday
        public var last: Weekday

        public var count: Int { (last.rawValue - first.rawValue + 7) % 7 + 1 }
    }
}

/// Times in schedules: seconds since Monday 00:00, in the router's time zone, which the app takes to be the phone's
/// (03 › Quirks to keep).
public enum WeekTime {
    public static let week = 604_800
    public static let day = 86_400

    /// Seconds since Monday 00:00 of `date`.
    public static func seconds(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Weekday(of: date, calendar: calendar).rawValue * day + (parts.hour ?? 0) * 3600 + (parts.minute ?? 0)
            * 60 + (parts.second ?? 0)
    }

    /// The first moment at `weekSeconds` after `date`, or `date` itself if it's at that moment.
    public static func date(at weekSeconds: Int, after date: Date, calendar: Calendar = .current) -> Date? {
        let target = ((weekSeconds % week) + week) % week
        let now = seconds(of: date, calendar: calendar)
        var days = target / day - now / day
        if days < 0 || (days == 0 && target % day < now % day) { days += 7 }
        let start = calendar.startOfDay(for: date)
        guard let targetDay = calendar.date(byAdding: .day, value: days, to: start) else { return nil }
        let rest = target % day
        return calendar.date(bySettingHour: rest / 3600, minute: rest % 3600 / 60, second: rest % 60, of: targetDay)
    }
}

/// A schedule, from `scheduler.deviceSchedule(mac:)`, `scheduler.wifiSchedule()` or the list of
/// `scheduler.completeSchedules(type:)`: for a device, when its internet access is blocked; for the Wi-Fi, when it's
/// off.
public struct Schedule: Sendable, Hashable, Codable {
    /// A blocked period (`"state": "Disable"`): seconds since Monday 00:00. The router drops periods that run past
    /// Sunday midnight, so they're split there (03 › Quirks to keep).
    public struct Period: Sendable, Hashable, Codable {
        public var begin: Int
        public var end: Int

        public init(begin: Int, end: Int) {
            self.begin = begin
            self.end = end
        }
    }

    /// A blocked time, with periods split at the week's end joined again: `length` seconds from `start`, which may
    /// run past Sunday midnight.
    public struct Span: Sendable, Hashable {
        public var start: Int
        public var length: Int

        public var end: Int { (start + length) % WeekTime.week }

        public func contains(_ weekSeconds: Int) -> Bool {
            length >= WeekTime.week || ((weekSeconds - start) % WeekTime.week + WeekTime.week) % WeekTime.week < length
        }
    }

    /// An override of the schedule (`scheduler.override_device_schedule`, 03 › Quirks to keep).
    public enum Override: Sendable, Hashable, Codable {
        case none
        /// Allowed until the schedule next blocks.
        case allowUntilNextChange
        /// Blocked until the schedule next allows.
        case blockUntilNextChange
        /// Allowed until set back to the schedule, e.g. with pyinternetbox.
        case allow
        /// Blocked until set back to the schedule.
        case block
    }

    /// The device's MAC address, or "wl0" for the Wi-Fi's.
    public var id: String?
    /// Whether the schedule is on.
    public var isEnabled: Bool
    public var periods: [Period]
    /// The state now: "Disable" while blocked (or, for the Wi-Fi, off), "Enable" otherwise. While the schedule is off
    /// it isn't the state: "Unsynchronized" on the tested box for one that had long been off, "Enable" (the default)
    /// in pyinternetbox's tests right after unblocking. `isBlockingNow` checks both.
    public var value: String?
    /// "Enable" or "Disable" for an override that lasts, empty otherwise.
    public var overrideState: String?
    /// Whether an override lasts until the schedule next changes.
    public var temporaryOverride: Bool

    public init(json info: JSONValue) {
        id = info["ID"]?.stringValue
        isEnabled = info["enable"]?.boolValue ?? false
        periods = (info["schedule"]?.arrayValue ?? []).compactMap { period in
            guard (period["state"]?.stringValue ?? "Disable") == "Disable", let begin = period["begin"]?.intValue,
                let end = period["end"]?.intValue, begin < end
            else { return nil }
            return Period(begin: Int(begin), end: Int(end))
        }
        value = info["value"]?.stringValue
        overrideState = info["override"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        temporaryOverride = info["temporaryOverride"]?.boolValue ?? false
    }

    public init(
        id: String?, isEnabled: Bool, periods: [Period], value: String? = nil, overrideState: String? = nil,
        temporaryOverride: Bool = false
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.periods = periods
        self.value = value
        self.overrideState = overrideState
        self.temporaryOverride = temporaryOverride
    }

    /// The schedule in `getSchedule`'s answer body (`data`): nil when there's none (`{"status": false}`).
    /// (scheduler.py: _schedule_info)
    public static func single(in body: JSONValue) -> Schedule? {
        guard let info = body["scheduleInfo"], info.objectValue?.isEmpty == false else { return nil }
        return Schedule(json: info)
    }

    /// The schedules in `getCompleteSchedules`'s answer body.
    public static func list(in body: JSONValue) -> [Schedule] {
        (body["scheduleInfo"]?.arrayValue ?? []).map(Schedule.init(json:))
    }

    /// Whether it blocks now: it's on, and the router says "Disable". For the Wi-Fi's: the Wi-Fi is off now.
    public var isBlockingNow: Bool { isEnabled && value == "Disable" }

    /// Whether it blocks all week: the schedule `devices.block` gives a device without one (01 › Devices).
    public var blocksAllWeek: Bool { spans.contains { $0.length >= WeekTime.week } }

    public var override: Override {
        switch overrideState {
        case "Enable": return .allow
        case "Disable": return .block
        default:
            guard temporaryOverride else { return .none }
            return value == "Disable" ? .blockUntilNextChange : .allowUntilNextChange
        }
    }

    /// The blocked times: periods sorted and merged, and the one ending at Sunday midnight joined with the one starting
    /// at Monday 00:00.
    public var spans: [Span] {
        var merged: [Period] = []
        for period in periods.sorted(by: { $0.begin < $1.begin }) {
            let period = Period(begin: max(0, period.begin), end: min(WeekTime.week, period.end))
            guard period.begin < period.end else { continue }
            if let last = merged.last, period.begin <= last.end {
                merged[merged.count - 1].end = max(last.end, period.end)
            } else {
                merged.append(period)
            }
        }
        var spans = merged.map { Span(start: $0.begin, length: $0.end - $0.begin) }
        if spans.count > 1, let first = merged.first, let last = merged.last, first.begin == 0,
            last.end == WeekTime.week
        {
            spans.removeLast()
            spans[0] = Span(start: last.begin, length: last.end - last.begin + first.end)
        }
        return spans
    }

    /// The blocked time that `weekSeconds` is in.
    public func span(containing weekSeconds: Int) -> Span? {
        spans.first { $0.contains(weekSeconds) }
    }

    /// When the schedule next switches after `weekSeconds`: the end of the blocked time it's in, or the start of the
    /// next one. Nil if it never switches.
    public func nextChange(after weekSeconds: Int) -> Int? {
        let spans = spans
        guard !spans.isEmpty, !spans.contains(where: { $0.length >= WeekTime.week }) else { return nil }
        if let current = spans.first(where: { $0.contains(weekSeconds) }) { return current.end }
        return spans.min { a, b in
            (a.start - weekSeconds + WeekTime.week) % WeekTime.week < (b.start - weekSeconds + WeekTime.week)
                % WeekTime.week
        }?.start
    }

    public var summary: ScheduleSummary { ScheduleSummary(spans: spans) }
}

/// A schedule's blocked times in words' shape: e.g. "Sun–Thu, 21:00–07:00" (01 › Devices). The app words it.
public enum ScheduleSummary: Sendable, Hashable {
    /// No blocked time.
    case nothing
    case allWeek
    case parts([Part])

    /// Blocked times with the same hours, by the days they start on. One that lasts more than a day is a part of its
    /// own, with the day it ends (`endDay`).
    public struct Part: Sendable, Hashable {
        /// The days it starts on, in the week's order.
        public var days: [Weekday]
        /// Minutes after midnight.
        public var start: Int
        /// Minutes after midnight, 1 to 1440 (midnight at the day's end).
        public var end: Int
        /// It ends the next day, e.g. 21:00–07:00.
        public var endsNextDay: Bool
        /// The day it ends, for a part longer than a day; nil otherwise.
        public var endDay: Weekday?
    }

    public init(spans: [Schedule.Span]) {
        if spans.isEmpty {
            self = .nothing
            return
        }
        if spans.contains(where: { $0.length >= WeekTime.week }) {
            self = .allWeek
            return
        }
        var parts: [Part] = []
        for span in spans.sorted(by: { $0.start < $1.start }) {
            let day = Weekday(rawValue: span.start / WeekTime.day)!
            let startSeconds = span.start % WeekTime.day
            let endSeconds = startSeconds + span.length
            let start = startSeconds / 60
            if span.length > WeekTime.day {
                let end = span.end % WeekTime.day
                let endDay = Weekday(rawValue: (span.start + span.length) / WeekTime.day % 7)!
                parts.append(Part(days: [day], start: start, end: end / 60, endsNextDay: true, endDay: endDay))
                continue
            }
            let endsNextDay = endSeconds > WeekTime.day
            let end = endsNextDay ? (endSeconds - WeekTime.day) / 60 : endSeconds / 60
            if let index = parts.firstIndex(where: {
                $0.endDay == nil && $0.start == start && $0.end == end && $0.endsNextDay == endsNextDay
            }) {
                parts[index].days.append(day)
            } else {
                parts.append(Part(days: [day], start: start, end: end, endsNextDay: endsNextDay, endDay: nil))
            }
        }
        // The spans are sorted by their start, so each part's days are in the week's order.
        self = .parts(parts)
    }
}

/// A device's daily internet time limit, from `mst.config(id:)` ("Max Surf Time").
public struct TimeLimit: Sendable, Hashable, Codable {
    /// 1440 minutes a day is no limit: `devices.block` creates limits like that (01 › Devices).
    public static let wholeDay = 1440

    public var isEnabled: Bool
    /// e.g. "Active" or "Disabled".
    public var status: String?
    /// The device's MAC address, from `subject` ("MAC:<MAC>").
    public var mac: String?
    /// The minutes allowed on each day, by `Weekday.routerKey`.
    public var allowedMinutes: [String: Int]

    public init(json: JSONValue) {
        isEnabled = json["enable"]?.boolValue ?? false
        status = json["status"]?.stringValue
        let subject = json["subject"]?.stringValue ?? ""
        mac = subject.hasPrefix("MAC:") ? String(subject.dropFirst(4)).uppercased() : nil
        var allowed: [String: Int] = [:]
        for day in Weekday.allCases {
            if let minutes = json["allowedTime"]?[day.routerKey]?.intValue { allowed[day.routerKey] = Int(minutes) }
        }
        allowedMinutes = allowed
    }

    /// The minutes allowed on `day`; a day without a limit has the whole day.
    public func minutes(on day: Weekday) -> Int {
        min(allowedMinutes[day.routerKey] ?? Self.wholeDay, Self.wholeDay)
    }

    /// Whether some day is limited: below 24 hours.
    public var hasLimit: Bool { Weekday.allCases.contains { minutes(on: $0) < Self.wholeDay } }

    public var summary: TimeLimitSummary {
        let days = Weekday.allCases.map(minutes(on:))
        guard hasLimit else { return .noLimit }
        if Set(days).count == 1 { return .everyDay(minutes: days[0]) }
        let weekdays = Set(days[0..<5])
        let weekend = Set(days[5..<7])
        if weekdays.count == 1, weekend.count == 1 {
            return .weekdaysAndWeekend(weekdays: days[0], weekend: days[5])
        }
        return .perDay(days)
    }

    /// The IDs in `mst.get()`'s answer body: each a device's MAC address in lower case without separators.
    public static func ids(in body: JSONValue) -> [String] {
        (body["ids"]?.arrayValue ?? []).compactMap(\.stringValue)
    }
}

/// A time limit in words' shape: "2 h on weekdays, 4 h at weekends" (01 › Devices). The app words it.
public enum TimeLimitSummary: Sendable, Hashable {
    case noLimit
    case everyDay(minutes: Int)
    case weekdaysAndWeekend(weekdays: Int, weekend: Int)
    /// Minutes for each day, Monday first.
    case perDay([Int])
}

/// Today's use of a time limit, from `mst.stats(id:)`.
public struct TimeLimitUse: Sendable, Hashable, Codable {
    public var consumedMinutes: Int?
    public var leftMinutes: Int?
    public var isEnabled: Bool
    public var status: String?

    public init(json: JSONValue) {
        consumedMinutes = json["consumed"]?.intValue.map(Int.init)
        leftMinutes = json["left"]?.intValue.map(Int.init)
        isEnabled = json["enable"]?.boolValue ?? false
        status = json["status"]?.stringValue
    }

    /// Whether today's time is used up, while the limit is on.
    public var isUsedUp: Bool { isEnabled && leftMinutes == 0 }
}
