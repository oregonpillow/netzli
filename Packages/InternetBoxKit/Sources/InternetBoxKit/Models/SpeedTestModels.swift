import Foundation

/// The speed test's state, from `speedtest.status()` (03): what it measures, how far it is, and the last measure.
/// `{"event": "IDLE"}` when no test runs. The router keeps no results once a test ends.
public struct SpeedTestStatus: Sendable, Hashable {
    /// What a test measures, in this order.
    public enum Phase: String, Sendable, Hashable, Codable, CaseIterable {
        /// The time to the test's server and back, in ms.
        case ping
        /// The speeds, in Mbit/s.
        case download
        case upload
    }

    /// e.g. "PROGRESS_DOWNLOAD", "DOWNLOAD_DONE" or "IDLE"; nil if the answer has none.
    public var event: String?
    /// Who started the test, e.g. "webui".
    public var origin: String?
    /// 0 to 100: how much of the download and upload is done.
    public var progress: Double?
    /// The seconds left of the download and upload.
    public var timeRemaining: Double?
    /// The last measure while a part runs: the ping in ms, or a speed in Mbit/s.
    public var currentValue: Double?
    /// A part's result once it's done (`isPhaseDone`): its average speed, in Mbit/s.
    public var average: Double?
    /// Its highest speed, in Mbit/s.
    public var maximum: Double?

    public init(json: JSONValue) {
        // Numbers only, as server.py's _note_speed takes them.
        func number(_ key: String) -> Double? {
            switch json[key] {
            case .int(let value): Double(value)
            case .double(let value) where value.isFinite: value
            default: nil
            }
        }
        event = json["event"]?.stringValue
        origin = json["origin"]?.stringValue
        progress = number("progress")
        timeRemaining = number("time_remaining")
        currentValue = number("current_value")
        average = number("average")
        maximum = number("max")
    }

    /// The part it measures, from the event's name: e.g. `.download` for "PROGRESS_DOWNLOAD" and "DOWNLOAD_DONE".
    public var phase: Phase? {
        let name = (event ?? "").lowercased()
        return Phase.allCases.first { name.contains($0.rawValue) }
    }

    /// Whether its part is done: the event ends in "_DONE", and `average` is the part's result.
    public var isPhaseDone: Bool {
        (event ?? "").lowercased().hasSuffix("_done")
    }

    /// Whether a test runs: the status has an event, and it isn't "IDLE". (server.py: run_speed_test)
    public var isRunning: Bool {
        event != nil && event != "IDLE"
    }
}

/// A speed test's result, which the app keeps as the router doesn't (01 › More, *Speed test*): noted from the test's
/// statuses as they come.
public struct SpeedTestResult: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    /// When the test ended.
    public var date: Date
    public var pingMs: Double?
    public var downloadMbps: Double?
    public var uploadMbps: Double?
    /// The parts whose result was seen (`SpeedTestStatus.isPhaseDone`): later statuses don't change them.
    public var finished: Set<SpeedTestStatus.Phase>

    public init(
        id: UUID = UUID(), date: Date = .now, pingMs: Double? = nil, downloadMbps: Double? = nil,
        uploadMbps: Double? = nil, finished: Set<SpeedTestStatus.Phase> = []
    ) {
        self.id = id
        self.date = date
        self.pingMs = pingMs
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.finished = finished
    }

    /// A part's figure: the ping in ms, a speed in Mbit/s.
    public subscript(phase: SpeedTestStatus.Phase) -> Double? {
        get {
            switch phase {
            case .ping: pingMs
            case .download: downloadMbps
            case .upload: uploadMbps
            }
        }
        set {
            switch phase {
            case .ping: pingMs = newValue
            case .download: downloadMbps = newValue
            case .upload: uploadMbps = newValue
            }
        }
    }

    /// Notes a status: a part's last measure while it runs, then its result once it's done, rounded to 0.1. A part
    /// that's done doesn't change any more. (server.py: _note_speed)
    public mutating func note(_ status: SpeedTestStatus) {
        guard let phase = status.phase, !finished.contains(phase) else { return }
        if let value = status.isPhaseDone ? status.average : status.currentValue {
            self[phase] = (value * 10).rounded(.toNearestOrEven) / 10
        }
        if status.isPhaseDone { finished.insert(phase) }
    }

    /// Whether nothing was measured.
    public var isEmpty: Bool {
        pingMs == nil && downloadMbps == nil && uploadMbps == nil
    }

    /// Whether the download's and the upload's results were seen. Otherwise the speeds are the last ones measured
    /// during the test.
    public var hasFinalSpeeds: Bool {
        finished.isSuperset(of: [.download, .upload])
    }
}
