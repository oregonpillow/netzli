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

extension RouterError: CustomStringConvertible, LocalizedError {
    public var description: String {
        switch self {
        case .unreachable(let underlying): "Can't reach the router: \(underlying.localizedDescription)"
        case .certificate(let details): "The router's certificate can't be checked. \(details)"
        case .wrongPassword: "The router refused the password."
        case .loginBlocked(let seconds): "Too many wrong passwords. Try again in \(seconds) seconds."
        case .notPermitted(let reason): "The router doesn't allow this: \(reason)"
        case .notAvailable(let reason): "This router doesn't have this: \(reason)"
        case .rejected(let status, let reasons):
            "The router refused (HTTP \(status))"
                + (reasons.isEmpty ? "." : ": " + reasons.map(\.text).joined(separator: "; "))
        case .invalidInput(let message): message
        case .unexpectedAnswer(let details): "Unexpected answer from the router: \(details)"
        }
    }

    public var errorDescription: String? { description }
}
