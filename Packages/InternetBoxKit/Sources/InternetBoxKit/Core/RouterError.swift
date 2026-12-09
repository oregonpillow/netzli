import Foundation

/// Everything that can go wrong when talking to the router. The app turns each into the plain messages of 01 ›
/// *Connection states* and *Safety*.
public enum RouterError: Error, Sendable {
    /// No connection, or a timeout.
    case unreachable(underlying: any Error)
    /// The TLS check failed (02 › TLS).
    case certificate(String)
    /// The router refused the login.
    case wrongPassword
    /// Too many wrong passwords: the router refuses logins for this many seconds (03 › Login). Not a wrong password:
    /// wait, then log in again with the same one.
    case loginBlocked(seconds: Int)
    /// HTTP 401 again after a new login, e.g. "Permission denied": some functions refuse every session.
    case notPermitted(String)
    /// HTTP 404 "Object or parameter not found": this router doesn't have the function, or the item doesn't exist.
    case notAvailable(String)
    /// The router refused, with its reasons.
    case rejected(httpStatus: Int, reasons: [RouterReason])
    /// Our own checks, like pyinternetbox's `ValueError`.
    case invalidInput(String)
    case unexpectedAnswer(String)
}

/// In the app's language, as people may see it. The details from the router, or about its answers, stay as they are.
extension RouterError: CustomStringConvertible, LocalizedError {
    public var description: String {
        switch self {
        case .unreachable(let underlying):
            String(localized: "Can't reach the router: \(underlying.localizedDescription)", bundle: .module)
        case .certificate(let details):
            String(localized: "The router's certificate can't be checked. \(details)", bundle: .module)
        case .wrongPassword: String(localized: "The router refused the password.", bundle: .module)
        case .loginBlocked(let seconds):
            String(localized: "Too many wrong passwords. Try again in \(seconds) seconds.", bundle: .module)
        case .notPermitted(let reason): String(localized: "The router doesn't allow this: \(reason)", bundle: .module)
        case .notAvailable(let reason): String(localized: "This router doesn't have this: \(reason)", bundle: .module)
        case .rejected(let status, let reasons) where reasons.isEmpty:
            String(localized: "The router refused (HTTP \(status)).", bundle: .module)
        case .rejected(let status, let reasons):
            String(
                localized: "The router refused (HTTP \(status)): \(reasons.map(\.text).joined(separator: "; "))",
                bundle: .module)
        case .invalidInput(let message): message
        case .unexpectedAnswer(let details):
            String(localized: "Unexpected answer from the router: \(details)", bundle: .module)
        }
    }

    public var errorDescription: String? { description }
}
