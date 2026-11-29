import Foundation
import InternetBoxKit

/// A speed for a chart, in bits per second, drawn at the time of the second sample of its pair.
public typealias SpeedPoint = ChartPoint<Speed>

/// From counters to speeds (04 › From counters to speeds).
public enum Speeds {
    /// Two samples further apart than this many intervals give no speed: the chart shows a gap.
    public static let gapFactor = 3.0
    /// The figure shown is the average of this many speeds, so that it doesn't jump around.
    public static let averaged = 3
    /// The router's history is timed to the second: an interval within this of the nominal one counts as nominal.
    public static let historyTolerance = 1.0

    static func isGap<Value>(from first: Series<Value>.Point, to second: Series<Value>.Point) -> Bool {
        second.time - first.time > gapFactor * max(first.interval, second.interval)
    }

    /// The speeds of a run: one for each pair of samples, except across a gap and where a counter went down (the
    /// router restarted, or the device reconnected). Both start a new segment.
    static func speeds(of run: Series<Counters>.Run, segment: inout Int) -> [SpeedPoint] {
        var speeds: [SpeedPoint] = []
        for (first, second) in zip(run.points, run.points.dropFirst()) {
            guard let speed = speed(from: first, to: second, isHistory: run.isHistory) else {
                segment += 1
                continue
            }
            speeds.append(SpeedPoint(date: second.date, value: speed, segment: segment))
        }
        return speeds
    }

    /// The speed between two samples of a run: none across a gap, or where a counter went down.
    static func speed(
        from first: Series<Counters>.Point, to second: Series<Counters>.Point, isHistory: Bool
    ) -> Speed? {
        var seconds = second.time - first.time
        guard seconds > 0, !isGap(from: first, to: second), second.value.down >= first.value.down,
            second.value.up >= first.value.up
        else { return nil }
        if isHistory, abs(seconds - second.interval) <= historyTolerance { seconds = second.interval }
        return Speed(
            down: Double(second.value.down - first.value.down) * 8 / seconds,
            up: Double(second.value.up - first.value.up) * 8 / seconds)
    }

    /// The average of speeds.
    static func average(_ speeds: some Collection<Speed>) -> Speed? {
        guard !speeds.isEmpty else { return nil }
        let count = Double(speeds.count)
        return Speed(
            down: speeds.reduce(0) { $0 + $1.down } / count, up: speeds.reduce(0) { $0 + $1.up } / count)
    }
}

extension Series where Value == Counters {
    /// The speeds for a chart: between the samples of each run, with a new segment for each run, gap and reset.
    public func speeds() -> [SpeedPoint] {
        var segment = -1
        return runs.flatMap { run in
            segment += 1
            return Speeds.speeds(of: run, segment: &segment)
        }
    }

    /// A pair's speed with the time it covers, from its first sample to its second, and the interval its source was
    /// read at.
    typealias Span = (from: Date, to: Date, interval: Double, speed: Speed)

    /// Each pair's span, oldest first.
    func spans() -> [Span] {
        runs.flatMap { run in
            zip(run.points, run.points.dropFirst()).compactMap { first, second in
                Speeds.speed(from: first, to: second, isHistory: run.isHistory).map {
                    (first.date, second.date, second.interval, $0)
                }
            }
        }
    }

    /// The figure shown: the average of the last 3 speeds of the newest run that has any, within their segment.
    /// Right after the router's history, before the phone's samples give a speed, that's the history's. Nil when the
    /// newest of them is older than `maxAge`: by default 3 of its source's intervals.
    public func currentSpeed(now: Date, maxAge: TimeInterval? = nil) -> Speed? {
        for run in runs.reversed() {
            var segment = 0
            let speeds = Speeds.speeds(of: run, segment: &segment)
            guard let last = speeds.last, let point = run.points.last else { continue }
            let limit = maxAge ?? Speeds.gapFactor * max(point.interval, 1)
            guard now.timeIntervalSince(last.date) <= limit else { return nil }
            let recent = speeds.suffix(Speeds.averaged).filter { $0.segment == last.segment }
            return Speeds.average(recent.map(\.value))
        }
        return nil
    }
}

extension Series.Point {
    /// A sample of the router's history (S1, S5, S6), drawn at the phone's time: the router's time plus the clock
    /// offset.
    ///
    /// - Parameters:
    ///   - interval: the history's interval: 10 s for the internet, 15 s for ports and Wi-Fi devices.
    ///   - offset: the phone's clock minus the router's (`ClockOffset`).
    public init(routerTime: Date, interval: Double, offset: TimeInterval, value: Value) {
        self.init(
            date: routerTime.addingTimeInterval(offset), time: routerTime.timeIntervalSinceReferenceDate,
            interval: interval, value: value)
    }
}

extension Series.Point where Value == Counters {
    /// A sample of the router's history (S1, S5, S6), at the phone's time, in the app's directions.
    public init(_ sample: EventLogSample, source: CounterSource, offset: TimeInterval) {
        self.init(
            routerTime: sample.timestamp, interval: source.historyInterval ?? 15, offset: offset,
            value: source.counters(sample))
    }
}

/// The difference between the phone's clock and the router's (04 › *History and live on one chart*).
public enum ClockOffset {
    /// The phone's time minus the router's, from asking the router its time (`sysbus.time()`): the router's answer
    /// against the moment halfway between sending the request and receiving the answer. The router gives its time to
    /// the second, like its history, so adding the offset to the history's times carries that rounding over.
    public static func measure(sent: Date, received: Date, routerTime: Date) -> TimeInterval {
        let halfway = sent.addingTimeInterval(received.timeIntervalSince(sent) / 2)
        return halfway.timeIntervalSince(routerTime)
    }
}
