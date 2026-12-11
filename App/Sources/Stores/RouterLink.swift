import Foundation
import InternetBoxKit

/// How the app reaches a router: the real one over HTTPS (plain HTTP for one that refuses HTTPS), or the demo (02 ›
/// Demo).
struct RouterLink: Sendable {
    let connection: any RouterConnection
    let isDemo: Bool
    /// Where the connection reaches the router: its saved address, or its home address (02 › Discovery).
    let address: RouterAddress
    /// Asks an address who answers, without the password, for up to 3 s (02 › Discovery).
    let probe: @Sendable (RouterAddress) async -> Discovery.ProbeResult
    /// The same router, with the same password, at another address.
    let moved: @Sendable (RouterAddress) -> RouterLink
    /// Ends the session, if there is one.
    let logout: @Sendable () async -> Void
    /// The certificate that failed the check last.
    let certificateFailure: @Sendable () async -> CertificateDetails?

    /// - Parameter address: where to reach it; by default the profile's address.
    static func http(_ profile: RouterProfile, at address: RouterAddress? = nil, password: String?) -> RouterLink {
        let address = address ?? profile.address
        let connection = HTTPRouterConnection(
            address: address, username: profile.username, password: password, pin: profile.pin)
        let pin = profile.pin
        return RouterLink(
            connection: connection, isDemo: false, address: address,
            // A router keeps the scheme it was saved with: no plain HTTP for one saved with HTTPS.
            probe: { await Discovery.probe($0, pin: pin, allowsPlainHTTP: false) },
            moved: { .http(profile, at: $0, password: password) },
            logout: { await connection.logout() },
            certificateFailure: { await connection.lastCertificateFailure })
    }

    static func demo(_ connection: any RouterConnection) -> RouterLink {
        let box = InternetBox(connection: connection)
        return RouterLink(
            connection: connection, isDemo: true, address: .standard,
            probe: { _ in
                guard let answer = try? await box.devices.info() else { return .nothing }
                return .internetBox(DeviceInfo(json: answer.body))
            },
            moved: { _ in .demo(connection) },
            logout: {}, certificateFailure: { nil })
    }
}
