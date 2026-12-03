import Charts
import InternetBoxKit
import LiveMetrics
import SwiftUI

/// ↓ download and ↑ upload in large type (01 › Live, *Internet*), or dashes while there's no speed.
struct SpeedFigures: View {
    var speed: Speed?

    var body: some View {
        // Side by side when they fit, if need be a size smaller, e.g. on a 375-point iPhone, but not with large text.
        // Each figure is as wide as the widest speed, so this doesn't change with the speed.
        ViewThatFits(in: .horizontal) {
            sideBySide(.largeTitle)
            sideBySide(.title)
            VStack(alignment: .leading, spacing: 4) {
                figures(.largeTitle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(speed.map(Words.spokenSpeeds) ?? String(localized: "No speed yet"))
    }

    private func sideBySide(_ font: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            figures(font)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func figures(_ font: Font) -> some View {
        Figure(symbol: "arrow.down", bitsPerSecond: speed?.down, color: SpeedChart.downloadColor, font: font)
        Figure(symbol: "arrow.up", bitsPerSecond: speed?.up, color: SpeedChart.uploadColor, font: font)
    }

    private struct Figure: View {
        var symbol: String
        var bitsPerSecond: Double?
        var color: Color
        /// The number's: `.largeTitle`, or `.title` where that doesn't fit.
        var font: Font

        var body: some View {
            let rate = bitsPerSecond.map { BitRate(bitsPerSecond: $0) }
            ZStack(alignment: .leading) {
                figure(Self.widestNumber, units: [.kbps, .mbps, .gbps])
                    .hidden()
                figure(rate?.number() ?? "–", units: [rate?.unit ?? .mbps])
            }
            .lineLimit(1)
            .fixedSize()
        }

        /// The figure, with the widest of `units`.
        private func figure(_ number: String, units: [BitRate.Unit]) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: symbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(color)
                Text(number)
                    .font(font.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                ZStack(alignment: .leading) {
                    ForEach(units, id: \.self) { unit in
                        Text(Words.unit(unit))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }

        /// As wide as any speed's number: three significant digits and a decimal separator (`BitRate`), as all digits
        /// have the same width.
        static var widestNumber: String {
            88.8.formatted(.number.precision(.significantDigits(1...3)))
        }
    }
}

/// "↓ 12.3 Mbit/s" over "↑ 1.2 Mbit/s", at the end of a row; nothing without a speed.
struct SpeedLabel: View {
    var speed: Speed?
    var alignment = HorizontalAlignment.trailing

    var body: some View {
        if let speed {
            VStack(alignment: alignment, spacing: 1) {
                Text(verbatim: "↓ \(Words.speed(speed.down))")
                Text(verbatim: "↑ \(Words.speed(speed.up))")
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Words.spokenSpeeds(speed))
        }
    }
}

/// Speeds over time: ↓ and ↑ as two lines, broken where the router doesn't say (04 › *Gaps*).
struct SpeedChart: View {
    static let downloadColor = Color.blue
    static let uploadColor = Color.orange

    var points: [SpeedPoint]
    /// The times to show; by default those of the points.
    var domain: ClosedRange<Date>?
    var height: CGFloat = 160
    /// Small, e.g. on Home: without axes.
    var isCompact = false

    var body: some View {
        Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                LineMark(
                    x: .value("Time", point.date), y: .value("Speed", point.value.down),
                    series: .value("Line", "down \(point.segment)")
                )
                .foregroundStyle(by: .value("Direction", String(localized: "Download")))
                LineMark(
                    x: .value("Time", point.date), y: .value("Speed", point.value.up),
                    series: .value("Line", "up \(point.segment)")
                )
                .foregroundStyle(by: .value("Direction", String(localized: "Upload")))
            }
        }
        .chartForegroundStyleScale([
            String(localized: "Download"): Self.downloadColor, String(localized: "Upload"): Self.uploadColor,
        ])
        .chartXScale(domain: domain ?? Self.domain(of: points))
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                if !isCompact, let speed = value.as(Double.self) {
                    AxisValueLabel { Text(Words.axisSpeed(speed)) }
                }
            }
        }
        .chartXAxis {
            if !isCompact {
                ChartTimes.marks(in: domain ?? Self.domain(of: points))
            }
        }
        .chartLegend(isCompact ? .hidden : .automatic)
        .frame(height: height)
        .chartTextSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed over time")
        .accessibilityValue(Self.summary(of: points))
        .accessibilityChartDescriptor(
            ChartDescription(
                title: String(localized: "Speed over time"), summary: Self.summary(of: points),
                valueTitle: String(localized: "Speed"), format: { Words.speed($0) },
                lines: [
                    .init(name: String(localized: "Download"), points: points.map { ($0.date, $0.value.down) }),
                    .init(name: String(localized: "Upload"), points: points.map { ($0.date, $0.value.up) }),
                ]))
    }

    static func domain(of points: [SpeedPoint]) -> ClosedRange<Date> {
        ChartTimes.domain(of: points.map(\.date))
    }

    /// For VoiceOver: the fastest download and upload in the chart.
    static func summary(of points: [SpeedPoint]) -> String {
        guard let down = points.map(\.value.down).max(), let up = points.map(\.value.up).max() else {
            return String(localized: "No speeds yet")
        }
        return String(localized: "At most \(Words.speed(down)) down and \(Words.speed(up)) up")
    }
}

/// Readings over time, e.g. the load or a signal, as a line broken where the router doesn't say.
struct ReadingChart: View {
    var points: [ChartPoint<Double>]
    var label: LocalizedStringResource
    var format: (Double) -> String
    var domain: ClosedRange<Double>?
    /// The times to show; by default those of the points.
    var times: ClosedRange<Date>?
    /// Shown over the chart before the first reading.
    var empty: LocalizedStringResource = "No readings yet."
    var color = Color.accentColor
    var height: CGFloat = 140

    var body: some View {
        if points.isEmpty {
            Text(empty)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: height)
        } else {
            chart
        }
    }

    private var chart: some View {
        Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                LineMark(
                    x: .value("Time", point.date), y: .value("Value", point.value),
                    series: .value("Line", point.segment)
                )
                .foregroundStyle(color)
                if points.count == 1 {
                    PointMark(x: .value("Time", point.date), y: .value("Value", point.value))
                        .foregroundStyle(color)
                }
            }
        }
        .chartYScale(domain: domain ?? Self.automatic(points))
        .chartXScale(domain: times ?? ChartTimes.domain(of: points.map(\.date)))
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                if let reading = value.as(Double.self) {
                    AxisValueLabel { Text(format(reading)) }
                }
            }
        }
        .chartXAxis {
            ChartTimes.marks(in: times ?? ChartTimes.domain(of: points.map(\.date)))
        }
        .frame(height: height)
        .chartTextSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(points.last.map { format($0.value) } ?? "")
        .accessibilityChartDescriptor(
            ChartDescription(
                title: String(localized: label), summary: nil, valueTitle: String(localized: label), format: format,
                lines: [.init(name: String(localized: label), points: points.map { ($0.date, $0.value) })]))
    }

    /// From 0 to a little above the highest reading, so small changes don't look large.
    private static func automatic(_ points: [ChartPoint<Double>]) -> ClosedRange<Double> {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        guard low >= 0 else { return low == high ? (low - 1)...(high + 1) : low...high }
        return 0...max(high * 1.25, 1)
    }
}

/// A chart for VoiceOver's *Chart details* and audio graph (01 › *Accessibility and languages*): its lines over time,
/// with the times and values in words.
struct ChartDescription: AXChartDescriptorRepresentable {
    struct Line {
        var name: String
        var points: [(date: Date, value: Double)]
    }

    var title: String
    var summary: String?
    var valueTitle: String
    var format: (Double) -> String
    var lines: [Line]

    func makeChartDescriptor() -> AXChartDescriptor {
        let dates = lines.flatMap { $0.points.map(\.date) }
        let start = dates.min() ?? .now
        let length = max((dates.max() ?? start).timeIntervalSince(start), 1)
        let values = lines.flatMap { $0.points.map(\.value) }
        let low = min(values.min() ?? 0, 0)
        let high = max(values.max() ?? 1, low + 1)
        let time = AXNumericDataAxisDescriptor(
            title: String(localized: "Time"), range: 0...length, gridlinePositions: []
        ) { seconds in
            start.addingTimeInterval(seconds).formatted(date: .omitted, time: .standard)
        }
        let value = AXNumericDataAxisDescriptor(
            title: valueTitle, range: low...high, gridlinePositions: [], valueDescriptionProvider: format)
        let series = lines.map { line in
            AXDataSeriesDescriptor(
                name: line.name, isContinuous: true,
                dataPoints: line.points.map { AXDataPoint(x: $0.date.timeIntervalSince(start), y: $0.value) })
        }
        return AXChartDescriptor(
            title: title, summary: summary, xAxis: time, yAxis: value, additionalAxes: [], series: series)
    }
}

/// A device's icon, name and a line under it, with its speed at the end: in *Top devices* and on a band.
struct LiveDeviceRow: View {
    var symbol: String
    var name: String
    var detail: String?
    var speed: Speed?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At the accessibility text sizes, the icon goes above the name and the speed under it: the text has the width,
        // and nothing is cut.
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout =
            isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: isLarge ? nil : 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .lineLimit(isLarge ? nil : 1)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(isLarge ? nil : 2)
                }
                if isLarge {
                    SpeedLabel(speed: speed, alignment: .leading)
                }
            }
            if !isLarge {
                Spacer(minLength: 8)
                SpeedLabel(speed: speed)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// A chart's axis labels and legend grow with the text size up to the largest size before the accessibility ones:
    /// beyond, they'd cover each other in the chart's fixed height. VoiceOver reads the chart's summary instead, and
    /// its audio graph (`ChartDescription`).
    func chartTextSize() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// The time axis of the charts: whole minutes, 1 to 30 apart, at most 5, and none so close to the ends that its label
/// would be cut off.
enum ChartTimes {
    static func ticks(in domain: ClosedRange<Date>, timeZone: TimeZone = .current) -> [Date] {
        let length = domain.upperBound.timeIntervalSince(domain.lowerBound)
        guard length > 0 else { return [] }
        let step = [60.0, 120, 300, 600, 900, 1800].first { length / $0 <= 5 } ?? 3600
        let margin = length * 0.08
        // On the local clock's minutes, e.g. 19:05 and 19:10, also where it's 30 or 45 minutes off UTC.
        let offset = Double(timeZone.secondsFromGMT(for: domain.lowerBound))
        let start = domain.lowerBound.timeIntervalSinceReferenceDate + margin + offset
        let end = domain.upperBound.timeIntervalSinceReferenceDate - margin + offset
        let first = (start / step).rounded(.up) * step
        guard first <= end else { return [] }
        return stride(from: first, through: end, by: step).map { Date(timeIntervalSinceReferenceDate: $0 - offset) }
    }

    @AxisContentBuilder
    static func marks(in domain: ClosedRange<Date>) -> some AxisContent {
        AxisMarks(values: ticks(in: domain)) { _ in
            AxisGridLine()
            AxisTick()
            AxisValueLabel(format: .dateTime.hour().minute())
        }
    }

    /// From the first to the last of `dates`, or the last minute.
    static func domain(of dates: [Date]) -> ClosedRange<Date> {
        guard let first = dates.min(), let last = dates.max(), first < last else {
            let now = dates.last ?? .now
            return now.addingTimeInterval(-60)...now
        }
        return first...last
    }
}

extension LiveStore {
    /// The times of the internet chart: the router's history, ~16 minutes, and what was read since (01 › Live).
    func internetDomain(now: Date) -> ClosedRange<Date> {
        let start = snapshot.internet.points.first?.date ?? now.addingTimeInterval(-16 * 60)
        return min(start, now.addingTimeInterval(-60))...now
    }

    /// The times of a chart that starts when Live opened, e.g. the breakdown's: at least the last 2 minutes, so it
    /// fills from the right rather than showing a sliver.
    static func domain(from start: Date?, now: Date) -> ClosedRange<Date> {
        min(start ?? now, now.addingTimeInterval(-120))...now
    }
}
