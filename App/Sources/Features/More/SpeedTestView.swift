import InternetBoxKit
import SwiftUI

/// More › Speed test (01): *Start test*, the ping, the download and the upload as gauges, live while a test runs, and
/// the results kept on this iPhone, as the router doesn't keep them. A test that runs already, e.g. one started in the
/// web interface, shows instead of starting another.
struct SpeedTestView: View {
    @Environment(SpeedTestStore.self) private var speedTest
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    @State private var deletesAll = false

    var body: some View {
        List {
            Section {
                SpeedGauges(result: speedTest.run?.result ?? speedTest.latest, results: speedTest.results)
                if let run = speedTest.run {
                    RunProgress(status: run.status)
                }
            } footer: {
                if speedTest.run == nil, let latest = speedTest.latest {
                    if latest.hasFinalSpeeds {
                        Text("Last test: \(Words.dayAndTime(latest.date))")
                    } else {
                        Text(
                            "Last test: \(Words.dayAndTime(latest.date)). The speeds are the last ones measured during the test: Netzli didn't see its final averages."
                        )
                    }
                }
            }
            if speedTest.run == nil, let failure = speedTest.failure {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(failure.message)
                            if let details = failure.details {
                                Text(details)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    .accessibilityIdentifier("speedTestFailure")
                }
            }
            Section {
                Button {
                    Task { await speedTest.start() }
                } label: {
                    ChangeLabel("Start test", phase: changes.phase(of: SpeedTestStore.startChange.key))
                }
                .disabled(speedTest.run != nil || isOffline)
                .accessibilityIdentifier("startSpeedTest")
            } footer: {
                Text(
                    "It takes about a minute and uses the whole connection, so everyone's internet slows down meanwhile."
                )
            }
            if !speedTest.results.isEmpty {
                Section {
                    ForEach(speedTest.results) { result in
                        ResultRow(result: result)
                            .swipeActions {
                                Button("Delete", role: .destructive) { speedTest.delete(result) }
                            }
                            .contextMenu {
                                Button("Delete", systemImage: "trash", role: .destructive) { speedTest.delete(result) }
                            }
                    }
                } header: {
                    Text("Results")
                } footer: {
                    Text("Kept on this iPhone: the router doesn't keep them.")
                }
                Section {
                    Button("Delete all results", role: .destructive) { deletesAll = true }
                }
            }
        }
        .navigationTitle("Speed test")
        .confirmationDialog("Delete all results?", isPresented: $deletesAll, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { speedTest.deleteAll() }
        } message: {
            Text("They're kept only on this iPhone.")
        }
        .task { await speedTest.check() }
    }
}

/// The ping, the download and the upload as gauges, side by side: with dashes before the first test.
private struct SpeedGauges: View {
    var result: SpeedTestResult?
    /// The results kept: the gauges' scales go up to the fastest of them.
    var results: [SpeedTestResult]

    var body: some View {
        HStack(alignment: .top) {
            ForEach(SpeedTestStatus.Phase.allCases, id: \.self) { part in
                let value = result?[part]
                SpeedGauge(
                    part: part, value: value, top: SpeedGaugeScale.top(for: part, value: value, results: results))
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("speedGauges")
    }
}

/// A part of the test as a gauge, with its symbol inside, and its figure and name under it.
private struct SpeedGauge: View {
    var part: SpeedTestStatus.Phase
    var value: Double?
    var top: Double

    var body: some View {
        VStack(spacing: 6) {
            // The name is under the figure: none inside the ring.
            Gauge(value: min(value ?? 0, top), in: 0...top) {
                EmptyView()
            } currentValueLabel: {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(color)
            }
            .gaugeStyle(.accessoryCircular)
            .tint(Gradient(colors: [color.opacity(0.35), color]))
            Text(figure)
                .font(.headline.monospacedDigit())
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value == nil ? String(localized: "None yet") : figure)
        .accessibilityIdentifier("\(part.rawValue)Gauge")
    }

    private var name: String {
        switch part {
        case .ping: String(localized: "Ping")
        case .download: String(localized: "Download")
        case .upload: String(localized: "Upload")
        }
    }

    private var symbol: String {
        switch part {
        case .ping: "stopwatch"
        case .download: "arrow.down"
        case .upload: "arrow.up"
        }
    }

    private var color: Color {
        switch part {
        case .ping: .green
        case .download: SpeedChart.downloadColor
        case .upload: SpeedChart.uploadColor
        }
    }

    private var figure: String {
        guard let value else { return "–" }
        return part == .ping ? Words.milliseconds(value) : Words.speed(mbps: value)
    }
}

/// The top of a gauge's scale: the next round figure at or above the figure shown and, for the speeds, the fastest
/// result kept, so that the gauges compare with what this connection usually does. Not the fibre's line rate, which
/// isn't the subscription's (01 › Home).
enum SpeedGaugeScale {
    /// In Mbit/s.
    static let speeds: [Double] = [10, 25, 50, 100, 250, 500, 1_000, 2_500, 5_000, 10_000, 25_000]
    /// In ms.
    static let pings: [Double] = [10, 25, 50, 100, 250, 500, 1_000]

    static func top(for part: SpeedTestStatus.Phase, value: Double?, results: [SpeedTestResult]) -> Double {
        let steps = part == .ping ? pings : speeds
        let kept = part == .ping ? [] : results.compactMap { $0[part] }
        let highest = ([value ?? 0] + kept).max() ?? 0
        return steps.first { $0 >= highest } ?? highest
    }
}

/// What the test is doing, and how far it is.
private struct RunProgress: View {
    var status: SpeedTestStatus?

    var body: some View {
        ProgressView(value: min(max((status?.progress ?? 0) / 100, 0), 1)) {
            Text(text)
                .font(.subheadline)
        } currentValueLabel: {
            if let left = status?.timeRemaining, left > 0, status?.phase != .ping {
                Text("About \(Int(left.rounded())) s left")
            }
        }
        .accessibilityIdentifier("speedTestProgress")
    }

    private var text: String {
        guard let status, status.isRunning else { return String(localized: "Starting…") }
        switch status.phase {
        case .ping: return String(localized: "Measuring the ping…")
        case .download: return String(localized: "Measuring the download…")
        case .upload: return String(localized: "Measuring the upload…")
        case nil: return String(localized: "Testing…")
        }
    }
}

/// A result: when, the speeds and the ping.
private struct ResultRow: View {
    var result: SpeedTestResult

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Words.dayAndTime(result.date))
            Text(Words.speedTest(result))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Words.dayAndTime(result.date))
        .accessibilityValue(Words.spokenSpeedTest(result))
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            SpeedTestView()
        }
    }
}
