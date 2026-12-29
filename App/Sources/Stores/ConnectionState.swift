import Foundation
import InternetBoxKit

/// The connection to the active router, which the banner shows (01 › *Connection states*).
enum ConnectionState: Equatable {
    /// Logging in and reading: "Connecting to Home…".
    case connecting
    case connected
    /// Nothing answers at the router's address: "Can't reach your router…".
    case notAtHome
    /// The router refused the saved password: *Enter password*.
    case wrongPassword
    /// Too many wrong passwords: the router refuses logins until then, and the app tries again by itself.
    case loginBlocked(until: Date)
    /// The router answers `DeviceInfo:get` but not the app's calls: the app tries again, waiting longer each time.
    case busy(retryAt: Date)
    /// Another Internet Box answers at the router's address.
    case differentRouter(DeviceInfo)
    /// The router's certificate fails the check, e.g. it changed since the user chose to trust it (02 › TLS).
    case certificateFailed(CertificateDetails?)
    /// A change cut this iPhone off, as its question said it would: "Reconnecting…" until the router answers again
    /// (01 › Safety).
    case reconnecting
    /// The router restarts, after a restart from the app: until it answers again.
    case restarting
    case demo

    /// Whether to send reads: not while the connection as a whole is known to fail.
    var allowsReads: Bool {
        switch self {
        case .connecting, .connected, .demo: true
        case .notAtHome, .wrongPassword, .loginBlocked, .busy, .differentRouter, .certificateFailed, .reconnecting,
            .restarting:
            false
        }
    }

    /// Whether a change cut the connection on purpose: a lost connection isn't a problem until it's over.
    var expectsDisconnection: Bool {
        self == .reconnecting || self == .restarting
    }

    /// Whether Live reads: once the router has answered, not while the app is still finding it (04 › The engine).
    var allowsLive: Bool {
        self == .connected || self == .demo
    }

    /// The problem it is, for problem reports (02 › Problem reports); nil when it's none.
    var problem: Problem.Kind? {
        switch self {
        case .notAtHome: .notAtHome
        case .wrongPassword: .wrongPassword
        case .loginBlocked: .loginBlocked
        case .busy: .busy
        case .differentRouter: .differentRouter
        case .certificateFailed: .certificate
        case .connecting, .connected, .reconnecting, .restarting, .demo: nil
        }
    }

    /// The state's name in a problem report, in English.
    var reportName: String {
        switch self {
        case .connecting: "connecting"
        case .connected: "connected"
        case .reconnecting: "reconnecting after a change"
        case .restarting: "restarting"
        case .demo: "demo"
        default: problem?.rawValue ?? "?"
        }
    }

    /// Whether the screens show cached data dimmed (01 › *Connection states*).
    var isOffline: Bool {
        switch self {
        case .connecting, .connected, .demo: false
        case .notAtHome, .wrongPassword, .loginBlocked, .busy, .differentRouter, .certificateFailed, .reconnecting,
            .restarting:
            true
        }
    }
}
