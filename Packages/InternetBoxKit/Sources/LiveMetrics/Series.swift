import Foundation

/// A moment on both of the phone's clocks (04 › From counters to speeds): the continuous one, which never jumps, for
/// working out speeds, and the wall clock, for drawing charts and joining them with the router's history.
public struct Moment: Sendable, Hashable {
    /// Seconds on the continuous clock, from any starting point that stays the same.
    public var time: Double
    public var date: Date

    public init(time: Double, date: Date) {
        self.time = time
        self.date = date
    }

    /// The time of a live sample: halfway between sending the request and receiving the answer.
    public static func halfway(_ sent: Moment, _ received: Moment) -> Moment {
        Moment(
            time: (sent.time + received.time) / 2,
            date: sent.date.addingTimeInterval(received.date.timeIntervalSince(sent.date) / 2))
    }
}

/// Values over time for a chart (04 › From counters to speeds): counters, or readings such as a signal or the load.
/// Points come in runs: the router's history, or the phone's own samples since polling last started. Speeds are worked
/// out within a run, never across two, and a chart joins points only within a run.
public struct Series<Value: Sendable & Hashable>: Sendable, Hashable {
    /// A value at a time.
    public struct Point: Sendable, Hashable {
        /// When, by the phone's wall clock: for drawing. The router's history is moved there with the clock offset.
        public var date: Date
        /// When, in seconds on a clock that doesn't jump, for working out speeds: the continuous clock for the phone's
        /// samples, the router's time for its history.
        public var time: Double
        /// The interval the source was read at before this point, in seconds: 10 or 15 for the router's history, the
        /// pace for the phone's samples.
        public var interval: Double
        public var value: Value

        public init(date: Date, time: Double, interval: Double, value: Value) {
            self.date = date
            self.time = time
            self.interval = interval
            self.value = value
        }

        /// One of the phone's samples, taken at `moment` (04 › From counters to speeds, *Time of a live sample*).
        public init(at moment: Moment, interval: Double, value: Value) {
            self.init(date: moment.date, time: moment.time, interval: interval, value: value)
        }
    }

    /// Points read one after another from one source.
    public struct Run: Sendable, Hashable {
        /// The router's history, or the phone's samples.
        public var isHistory: Bool
        public var points: [Point]
    }

    /// The longest time a series keeps: 30 minutes (04 › The engine, *Buffers*).
    public static var window: TimeInterval { 30 * 60 }

    public private(set) var runs: [Run] = []

    public init() {}

    public var isEmpty: Bool { runs.isEmpty }
    /// The newest point.
    public var latest: Point? { runs.last?.points.last }
    /// Every point, oldest first.
    public var points: [Point] { runs.flatMap(\.points) }

    /// Adds the router's history (S1, S5, S6), oldest first, at the phone's time. It fills only the time the series
    /// doesn't cover yet: what's newer than its newest point, and older than its oldest. A log read again continues
    /// the history run it read before; after the phone's own samples, its newer samples start a new run, so no speed
    /// is worked out across the join (04 › *History and live on one chart*).
    public mutating func addHistory(_ history: [Point]) {
        guard let oldest = runs.first?.points.first, let newest = latest else {
            if !history.isEmpty { runs = [Run(isHistory: true, points: history)] }
            return
        }
        // Samples of one log have the router's clock: compare them by `time`, others by `date`.
        if runs[runs.count - 1].isHistory {
            runs[runs.count - 1].points += history.filter { $0.time > newest.time }
        } else {
            let newer = history.filter { $0.date > newest.date }
            if !newer.isEmpty { runs.append(Run(isHistory: true, points: newer)) }
        }
        if runs[0].isHistory {
            runs[0].points.insert(contentsOf: history.filter { $0.time < oldest.time }, at: 0)
        } else {
            let older = history.filter { $0.date < oldest.date }
            if !older.isEmpty { runs.insert(Run(isHistory: true, points: older), at: 0) }
        }
    }

    /// Adds one of the phone's samples. `startsRun`: polling just started or resumed, so no speed is worked out
    /// across from the point before.
    public mutating func add(_ point: Point, startsRun: Bool) {
        // Only the phone's samples after the router's last one (04 › *History and live on one chart*).
        if let last = runs.last, last.isHistory, let newest = last.points.last, point.date <= newest.date { return }
        if startsRun || runs.isEmpty || runs[runs.count - 1].isHistory {
            runs.append(Run(isHistory: false, points: [point]))
        } else {
            runs[runs.count - 1].points.append(point)
        }
    }

    /// Forgets what's older than the window before `now` (04 › The engine, *Buffers*).
    public mutating func trim(now: Date) {
        let oldest = now.addingTimeInterval(-Self.window)
        guard let first = runs.first?.points.first, first.date < oldest else { return }
        runs = runs.compactMap { run in
            var run = run
            run.points.removeAll { $0.date < oldest }
            return run.points.isEmpty ? nil : run
        }
    }
}

/// A reading for a chart, e.g. the load or a signal: a run, or a gap, starts a new segment.
public struct ChartPoint<Value: Sendable & Hashable>: Sendable, Hashable {
    public var date: Date
    public var value: Value
    /// Points are joined by a line only within a segment.
    public var segment: Int

    public init(date: Date, value: Value, segment: Int) {
        self.date = date
        self.value = value
        self.segment = segment
    }
}

extension Series {
    /// The readings for a chart: a new segment for each run, and after a gap of more than 3 intervals (04 › From
    /// counters to speeds, *Gaps*).
    public func chart() -> [ChartPoint<Value>] {
        var chart: [ChartPoint<Value>] = []
        var segment = -1
        for run in runs {
            segment += 1
            var previous: Point?
            for point in run.points {
                if let previous, Speeds.isGap(from: previous, to: point) { segment += 1 }
                chart.append(ChartPoint(date: point.date, value: point.value, segment: segment))
                previous = point
            }
        }
        return chart
    }

    /// The newest reading, if it isn't older than 3 intervals.
    public func current(now: Date) -> Value? {
        guard let latest, now.timeIntervalSince(latest.date) <= Speeds.gapFactor * max(latest.interval, 1) else {
            return nil
        }
        return latest.value
    }
}
