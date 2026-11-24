import Foundation
import InternetBoxKit

/// What a section of a screen shows (01 › *When something's missing*): the last value read, when it was read, and
/// what's happening now.
struct Loaded<Value> {
    enum Phase: Equatable {
        case idle
        case loading
        /// The last read failed: the section keeps its value, dimmed, with "Couldn't update".
        case failed
        /// The router doesn't have it (404), or doesn't allow it (a 401 that stays after a new login): the section
        /// hides.
        case hidden
    }

    var value: Value?
    var updated: Date?
    var phase = Phase.idle

    init(value: Value? = nil, updated: Date? = nil) {
        self.value = value
        self.updated = updated
    }

    var isHidden: Bool { phase == .hidden }
    var isLoading: Bool { phase == .loading }
    var didFail: Bool { phase == .failed }
    /// Nothing to show yet: the section shows its shape as a placeholder.
    var isPlaceholder: Bool { value == nil && (phase == .idle || phase == .loading) }

    mutating func start() {
        if phase != .hidden { phase = .loading }
    }

    mutating func apply(_ outcome: ReadOutcome<Value>, at date: Date = .now) {
        switch outcome {
        case .value(let new):
            value = new
            updated = date
            phase = .idle
        case .failed:
            phase = .failed
        case .hidden:
            value = nil
            phase = .hidden
        case .connectionLost, .cancelled:
            // The banner shows what's wrong; the section keeps what it has.
            if phase == .loading { phase = .idle }
        }
    }
}

extension Loaded: Equatable where Value: Equatable {}

extension Loaded where Value: Codable & Sendable {
    init(_ cached: Cached<Value>?) {
        self.init(value: cached?.value, updated: cached?.updated)
    }

    var cached: Cached<Value>? {
        guard let value, let updated else { return nil }
        return Cached(value: value, updated: updated)
    }
}

/// How a read went, for its section.
enum ReadOutcome<Value> {
    case value(Value)
    /// The router refused, or answered something unexpected: "Couldn't update".
    case failed(RouterError?)
    /// Not available (404) or not permitted: the section hides.
    case hidden
    /// The connection as a whole failed: the banner says so (01 › *Connection states*).
    case connectionLost
    case cancelled

    var value: Value? {
        if case .value(let value) = self { value } else { nil }
    }

    func map<New>(_ transform: (Value) -> New) -> ReadOutcome<New> {
        switch self {
        case .value(let value): .value(transform(value))
        case .failed(let error): .failed(error)
        case .hidden: .hidden
        case .connectionLost: .connectionLost
        case .cancelled: .cancelled
        }
    }
}

extension ReadOutcome: Sendable where Value: Sendable {}
