import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import LiveMetrics

/// 04 › From counters to speeds.
@Suite("Speeds")
struct SpeedTests {
    typealias Point = Series<Counters>.Point

    static let start = Date(timeIntervalSinceReferenceDate: 816_000_000)

    static func date(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    /// One of the phone's samples, `seconds` after the start on both clocks.
    static func live(_ seconds: Double, _ down: Int64, _ up: Int64 = 0, interval: Double = 2) -> Point {
        Point(at: Moment(time: seconds, date: date(seconds)), interval: interval, value: Counters(down: down, up: up))
    }

    /// A sample of the router's history at the router's time `seconds` after the start.
    static func history(_ seconds: Double, _ down: Int64, interval: Double = 10, offset: Double = 0) -> Point {
        Point(routerTime: date(seconds), interval: interval, offset: offset, value: Counters(down: down, up: 0))
    }

    static func liveSeries(_ points: [Point]) -> Series<Counters> {
        var series = Series<Counters>()
        for (index, point) in points.enumerated() { series.add(point, startsRun: index == 0) }
        return series
    }

    @Test(
        "Speeds show in kbit/s below 1 Mbit/s and in Gbit/s from 1 000 Mbit/s, with three significant digits",
        arguments: [
            (0.0, "0 kbit/s"), (400, "0 kbit/s"), (12_345, "12.3 kbit/s"), (999_400, "999 kbit/s"),
            (999_600, "1 Mbit/s"), (85_234_000, "85.2 Mbit/s"), (100_000_000, "100 Mbit/s"),
            (999_700_000, "1 Gbit/s"), (2_468_000_000, "2.47 Gbit/s"), (-5, "0 kbit/s"), (.nan, "0 kbit/s"),
        ])
    func units(bitsPerSecond: Double, text: String) {
        #expect(BitRate(bitsPerSecond: bitsPerSecond).formatted(locale: Locale(identifier: "en_US")) == text)
    }

    @Test("A speed is the difference between two samples, in bits per second")
    func speed() {
        let series = Self.liveSeries([Self.live(0, 1_000, 100), Self.live(2, 1_001_000, 2_100)])
        let expected = Speed(down: 4_000_000, up: 8_000)
        #expect(series.speeds() == [SpeedPoint(date: Self.date(2), value: expected, segment: 0)])
        #expect(series.currentSpeed(now: Self.date(2)) == expected)
    }

    @Test("The first sample gives no speed yet")
    func firstSample() {
        let series = Self.liveSeries([Self.live(0, 1_000)])
        #expect(series.speeds().isEmpty)
        #expect(series.currentSpeed(now: Self.date(0)) == nil)
        #expect(series.latest?.value == Counters(down: 1_000, up: 0))
        #expect(Series<Counters>().currentSpeed(now: Self.date(0)) == nil)
    }

    @Test("A counter that goes down drops its pair, and the next pair is fine again")
    func resets() {
        let series = Self.liveSeries([
            Self.live(0, 1_000, 10), Self.live(2, 3_000, 30), Self.live(4, 500, 40), Self.live(6, 2_500, 60),
            // Only the upload going down is a reset too.
            Self.live(8, 4_500, 5), Self.live(10, 6_500, 25),
        ])
        let speeds = series.speeds()
        #expect(speeds.map(\.date) == [Self.date(2), Self.date(6), Self.date(10)])
        #expect(speeds.map(\.value) == Array(repeating: Speed(down: 8_000, up: 80), count: 3))
        #expect(speeds.map(\.segment) == [0, 1, 2])
    }

    @Test("A pair more than 3 intervals apart is a gap")
    func gaps() {
        // Every 2 s: 6 s apart is still a pair, 7 s apart is a gap.
        let series = Self.liveSeries([
            Self.live(0, 0), Self.live(2, 2_000), Self.live(8, 8_000), Self.live(15, 15_000), Self.live(17, 17_000),
        ])
        let speeds = series.speeds()
        #expect(speeds.map(\.date) == [Self.date(2), Self.date(8), Self.date(17)])
        #expect(speeds.allSatisfy { $0.value.down == 8_000 })
        #expect(speeds.map(\.segment) == [0, 0, 1])
        #expect(series.chart().map(\.segment) == [0, 0, 0, 1, 1])
    }

    @Test("The figure shown is the average of the last 3 speeds")
    func averaging() {
        // 1, 2, 3, 4 and 8 Mbit/s, every 2 s.
        var counters: Int64 = 0
        var points = [Self.live(0, 0)]
        for (index, megabits) in [1, 2, 3, 4, 8].enumerated() {
            counters += Int64(megabits) * 250_000
            points.append(Self.live(Double(index + 1) * 2, counters))
        }
        var series = Self.liveSeries(points)
        #expect(series.currentSpeed(now: Self.date(10))?.down == 5_000_000)
        // Only speeds since the last reset or gap count.
        series.add(Self.live(12, 0), startsRun: false)
        series.add(Self.live(14, 1_500_000), startsRun: false)
        #expect(series.currentSpeed(now: Self.date(14))?.down == 6_000_000)
        // Gone when the newest is older than 3 intervals, unless the caller allows more.
        #expect(series.currentSpeed(now: Self.date(20))?.down == 6_000_000)
        #expect(series.currentSpeed(now: Self.date(20.1)) == nil)
        #expect(series.currentSpeed(now: Self.date(44), maxAge: 30)?.down == 6_000_000)
        // A new run (polling resumed) has no speed of its own yet: the run before still gives the figure.
        series.add(Self.live(16, 2_000_000), startsRun: true)
        #expect(series.currentSpeed(now: Self.date(16))?.down == 6_000_000)
        #expect(series.speeds().count == 6)
    }

    @Test("The router's history uses its nominal interval when the timestamps are within a second of it")
    func historyIntervals() {
        var series = Series<Counters>()
        series.addHistory([
            Self.history(0, 0), Self.history(11, 1_000), Self.history(20, 2_000), Self.history(32, 3_200),
        ])
        // 11 s and 9 s count as 10 s; 12 s stays 12 s.
        #expect(series.speeds().map(\.value.down) == [800, 800, 800])
        #expect(series.speeds().map(\.segment) == [0, 0, 0])

        // The phone's samples use their own times.
        let live = Self.liveSeries([Self.live(0, 0), Self.live(2.5, 1_000)])
        #expect(live.speeds().map(\.value.down) == [3_200])
    }

    @Test("History and live samples on one chart, with the clock offset, and no speed across the join")
    func join() {
        // The router's clock is 7.5 s behind the phone's.
        let offset = ClockOffset.measure(
            sent: Self.date(100), received: Self.date(100.4), routerTime: Self.date(92.7))
        #expect(abs(offset - 7.5) < 1e-9)

        var series = Series<Counters>()
        series.addHistory([
            Self.history(0, 0, offset: offset), Self.history(10, 10_000, offset: offset),
            Self.history(20, 20_000, offset: offset),
        ])
        #expect(series.latest?.date == Self.date(27.5))
        #expect(series.latest?.time == Self.date(20).timeIntervalSinceReferenceDate)

        // The phone's continuous clock counts from anywhere.
        func live(_ seconds: Double, _ down: Int64) -> Point {
            let moment = Moment(time: 5_000 + seconds, date: Self.date(seconds))
            return Point(at: moment, interval: 2, value: Counters(down: down, up: 0))
        }
        // Before the history's newest sample, at the phone's time: left out.
        series.add(live(25, 20_500), startsRun: true)
        #expect(series.points.count == 3)
        series.add(live(29, 21_000), startsRun: true)
        #expect(series.runs.map(\.isHistory) == [true, false])
        // No speed across the join: until the phone's samples give one, the figure is the history's.
        #expect(series.speeds().count == 2)
        #expect(series.currentSpeed(now: Self.date(29)) == Speed(down: 8_000, up: 0))
        series.add(live(31, 22_000), startsRun: false)
        #expect(series.currentSpeed(now: Self.date(31)) == Speed(down: 4_000, up: 0))
        #expect(series.speeds().map(\.segment) == [0, 0, 1])
        #expect(series.speeds().map(\.date) == [Self.date(17.5), Self.date(27.5), Self.date(31)])
    }

    @Test("A log read again continues its run")
    func historyAgain() {
        var series = Series<Counters>()
        series.addHistory([0, 15, 30].map { Self.history($0, Int64($0) * 100, interval: 15) })
        series.addHistory([15, 30, 45, 60].map { Self.history($0, Int64($0) * 100, interval: 15) })
        #expect(series.runs.count == 1)
        #expect(series.points.map(\.date) == [0, 15, 30, 45, 60].map(Self.date))
        #expect(series.speeds().map(\.segment) == [0, 0, 0, 0])
        #expect(series.speeds().allSatisfy { $0.value.down == 800 })
        // Read again after a pause: the same run, with a gap.
        series.addHistory([120, 135].map { Self.history($0, Int64($0) * 100, interval: 15) })
        #expect(series.runs.count == 1)
        #expect(series.speeds().map(\.segment) == [0, 0, 0, 0, 1])
    }

    @Test("Coming back, the history fills what the series doesn't cover")
    func resume() {
        var series = Series<Counters>()
        series.addHistory(stride(from: 0.0, through: 100, by: 10).map { Self.history($0, Int64($0) * 1_000) })
        for (index, seconds) in stride(from: 102.0, through: 120, by: 2).enumerated() {
            series.add(Self.live(seconds, Int64(seconds) * 1_000), startsRun: index == 0)
        }
        #expect(series.runs.map(\.isHistory) == [true, false])

        // A short pause: the router's history covers the live samples, and goes on after them.
        series.addHistory(stride(from: 40.0, through: 140, by: 10).map { Self.history($0, Int64($0) * 1_000) })
        #expect(series.runs.map(\.isHistory) == [true, false, true])
        #expect(series.runs[2].points.map(\.date) == [130, 140].map(Self.date))
        #expect(series.runs[1].points.count == 10)
        series.add(Self.live(142, 142_000), startsRun: true)
        series.add(Self.live(144, 144_000), startsRun: false)
        #expect(series.runs.map(\.isHistory) == [true, false, true, false])
        // Speeds within each run: 10 in the history, 9 live, 1 in the new history, 1 live.
        #expect(series.speeds().count == 21)
        #expect(Set(series.speeds().map(\.value.down)) == [8_000])
    }

    @Test("History that comes after the phone's first samples goes before them")
    func lateHistory() {
        var series = Self.liveSeries([Self.live(100, 100_000), Self.live(102, 102_000)])
        series.addHistory(stride(from: 0.0, through: 100, by: 10).map { Self.history($0, Int64($0) * 1_000) })
        #expect(series.runs.map(\.isHistory) == [true, false])
        #expect(series.runs[0].points.map(\.date) == stride(from: 0.0, through: 90, by: 10).map(Self.date))
        #expect(series.speeds().map(\.segment) == Array(repeating: 0, count: 9) + [1])
    }

    @Test("A series keeps 30 minutes")
    func window() {
        var series = Series<Counters>()
        series.addHistory(stride(from: 0.0, through: 600, by: 10).map { Self.history($0, Int64($0)) })
        series.add(Self.live(1_900, 0), startsRun: true)
        series.trim(now: Self.date(2_000))
        #expect(series.points.first?.date == Self.date(200))
        series.trim(now: Self.date(3_000))
        #expect(series.runs.count == 1)
        #expect(series.points.map(\.date) == [Self.date(1_900)])
        series.trim(now: Self.date(4_000))
        #expect(series.isEmpty)
    }

    @Test("The time of a live sample is halfway between the request and its answer")
    func moments() {
        let sent = Moment(time: 10, date: Self.date(0))
        let received = Moment(time: 10.4, date: Self.date(0.5))
        #expect(Moment.halfway(sent, received) == Moment(time: 10.2, date: Self.date(0.25)))
    }

    @Test("Readings such as a signal or the load")
    func readings() {
        var load = Series<Double>()
        for (index, seconds) in [0.0, 5, 10, 40, 45].enumerated() {
            let point = Series<Double>.Point(
                at: Moment(time: seconds, date: Self.date(seconds)), interval: 5, value: Double(index))
            load.add(point, startsRun: index == 0)
        }
        #expect(load.chart().map(\.segment) == [0, 0, 0, 1, 1])
        #expect(load.current(now: Self.date(60)) == 4)
        #expect(load.current(now: Self.date(61)) == nil)

        var signal = Series<Int64>()
        signal.addHistory([Series<Int64>.Point(routerTime: Self.date(0), interval: 15, offset: 1, value: -58)])
        let now = Series<Int64>.Point(at: Moment(time: 0, date: Self.date(3)), interval: 5, value: -60)
        signal.add(now, startsRun: true)
        #expect(signal.chart().map(\.segment) == [0, 1])
        #expect(signal.chart().map(\.value) == [-58, -60])
    }

    @Test("The recorded internet history")
    func recordedHistory() async throws {
        let box = InternetBox(connection: DemoRouter(fixture: try DemoRouter.bundledFixture()))
        let samples = EventLogSample.list(in: try await box.devices.networkXT().body, interface: "veip0")
        var series = Series<Counters>()
        series.addHistory(samples.map { Point($0, source: .internet, offset: 0) })
        let speeds = series.speeds()
        // 99 samples (one has no counters): 98 speeds, the one across the missing sample over 20 s, without a gap.
        #expect(speeds.count == 98)
        #expect(Set(speeds.map(\.segment)) == [0])
        #expect(speeds.allSatisfy { $0.value.down >= 0 && $0.value.up >= 0 })
        let first = try #require(samples.first)
        let last = try #require(samples.last)
        let seconds = last.timestamp.timeIntervalSince(first.timestamp)
        let average = Double(last.rxBytes - first.rxBytes) * 8 / seconds
        let mean = speeds.map(\.value.down).reduce(0, +) / Double(speeds.count)
        #expect(abs(mean - average) / average < 0.05)
    }
}
