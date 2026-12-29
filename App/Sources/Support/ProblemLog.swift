import Foundation
import InternetBoxKit
import os

/// Something that went wrong, for problem reports (02 › Problem reports). Made only of values of a known kind: an
/// enum's case, a function's name from `FunctionCatalog`, numbers and times. Never an error's text, which can repeat
/// what was sent or read, e.g. a name.
struct Problem: Codable, Hashable, Sendable {
    /// Where it went wrong.
    enum Area: String, Codable, Sendable {
        case read
        case change
        case connection
        case live = "Live"
        case speedTest = "speed test"
        case discovery = "finding the router"
        case login = "password"
    }

    enum Kind: String, Codable, Sendable {
        // `RouterError`s (02 › Errors)
        case unreachable
        case certificate = "certificate can't be checked"
        case wrongPassword = "wrong password"
        case loginBlocked = "logins blocked"
        case notPermitted = "not permitted"
        case notAvailable = "not available"
        case refused
        case invalidInput = "invalid input"
        case unexpectedAnswer = "unexpected answer"
        /// Any other error.
        case failed
        // The connection's states (01 › Connection states)
        case notAtHome = "not at home"
        case busy = "router busy"
        case differentRouter = "a different router answers"
        // Finding the router
        case nothingFound = "nothing found"
        // The speed test
        case notStarted = "didn't start"
        case staysIdle = "stays idle"
        case timedOut = "timed out"
        case noResult = "no result"
    }

    var area: Area
    /// The router function's name, as in 05, e.g. "wifi.status".
    var function: String?
    var kind: Kind
    var httpStatus: Int?
    /// The router's error numbers (`RouterReason.code`).
    var codes: [Int64] = []
    /// The system's error number when the router can't be reached, e.g. -1001 for a timeout.
    var errorCode: Int?
    var first: Date
    var last: Date
    /// How often it happened: the same problem within an hour adds to the count.
    var count = 1

    init(
        _ area: Area, function: String? = nil, kind: Kind, httpStatus: Int? = nil, codes: [Int64] = [],
        errorCode: Int? = nil, at date: Date
    ) {
        self.area = area
        self.function = function.flatMap { FunctionCatalog.function(named: $0) == nil ? nil : $0 }
        self.kind = kind
        self.httpStatus = httpStatus
        self.codes = codes
        self.errorCode = errorCode
        first = date
        last = date
    }

    /// The problem an error is, without its text; nil for a cancelled task.
    init?(_ area: Area, function: String? = nil, error: any Error, at date: Date) {
        guard !(error is CancellationError) else { return nil }
        guard let error = error as? RouterError else {
            self.init(area, function: function, kind: .failed, at: date)
            return
        }
        switch error {
        case .unreachable(let underlying):
            self.init(area, function: function, kind: .unreachable, errorCode: (underlying as NSError).code, at: date)
        case .certificate: self.init(area, function: function, kind: .certificate, at: date)
        case .wrongPassword: self.init(area, function: function, kind: .wrongPassword, at: date)
        case .loginBlocked: self.init(area, function: function, kind: .loginBlocked, at: date)
        case .notPermitted: self.init(area, function: function, kind: .notPermitted, httpStatus: 401, at: date)
        case .notAvailable: self.init(area, function: function, kind: .notAvailable, httpStatus: 404, at: date)
        case .rejected(let status, let reasons):
            self.init(
                area, function: function, kind: .refused, httpStatus: status, codes: reasons.compactMap(\.code),
                at: date)
        case .invalidInput: self.init(area, function: function, kind: .invalidInput, at: date)
        case .unexpectedAnswer: self.init(area, function: function, kind: .unexpectedAnswer, at: date)
        }
    }

    /// Whether it's the same problem as another, apart from when and how often.
    func isSame(as other: Problem) -> Bool {
        area == other.area && function == other.function && kind == other.kind && httpStatus == other.httpStatus
            && codes == other.codes && errorCode == other.errorCode
    }
}

/// What went wrong lately, for problem reports (02 › Problem reports): kept for 7 days, at most 100 problems, in a
/// small file, or in memory only for the demo. Nothing in it can hold personal data (`Problem`).
@MainActor
final class ProblemLog {
    private static let logger = Logger(subsystem: "netzli", category: "problems")
    static let keptFor: TimeInterval = 7 * 24 * 3600
    static let limit = 100
    /// The same problem within this time adds to its count.
    static let sameWithin: TimeInterval = 3600

    /// The oldest first.
    private(set) var problems: [Problem]
    private let url: URL?
    var clock: () -> Date = { .now }

    /// - Parameter url: the file it's kept in; nil to keep it in memory only.
    init(url: URL?) {
        self.url = url
        problems =
            url.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder.storage.decode([Problem].self, from: $0) } ?? []
    }

    func note(_ area: Problem.Area, function: String? = nil, error: any Error) {
        guard let problem = Problem(area, function: function, error: error, at: clock()) else { return }
        note(problem)
    }

    func note(_ area: Problem.Area, function: String? = nil, _ kind: Problem.Kind) {
        note(Problem(area, function: function, kind: kind, at: clock()))
    }

    func note(_ problem: Problem) {
        let now = problem.last
        problems.removeAll { now.timeIntervalSince($0.last) > Self.keptFor }
        if let index = problems.lastIndex(where: { $0.isSame(as: problem) }),
            now.timeIntervalSince(problems[index].last) < Self.sameWithin
        {
            var same = problems.remove(at: index)
            same.count += 1
            same.last = now
            problems.append(same)
        } else {
            problems.append(problem)
        }
        if problems.count > Self.limit { problems.removeFirst(problems.count - Self.limit) }
        save()
    }

    /// The problems of the last 7 days, the newest first.
    func recent(now: Date) -> [Problem] {
        problems.filter { now.timeIntervalSince($0.last) <= Self.keptFor }.sorted { $0.last > $1.last }
    }

    private func save() {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder.storage.encode(problems).write(
                to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Self.logger.error("Can't keep the problems: \(error.localizedDescription, privacy: .public)")
        }
    }
}
