import Foundation
import InternetBoxKit

/// How the app reaches a router: the real one over HTTPS, or the demo (02 › Demo).
struct RouterLink: Sendable {
    let connection: any RouterConnection
    let isDemo: Bool
    /// Asks the router's address who answers, without the password, for up to 3 s (02 › Discovery).
    let probe: @Sendable () async -> Discovery.ProbeResult
    /// Ends the session, if there is one.
    let logout: @Sendable () async -> Void
    /// The certificate that failed the check last.
    let certificateFailure: @Sendable () async -> CertificateDetails?

    static func http(_ profile: RouterProfile, password: String?) -> RouterLink {
        let connection = HTTPRouterConnection(
            address: profile.address, username: profile.username, password: password, pin: profile.pin)
        let address = profile.address
        let pin = profile.pin
        return RouterLink(
            connection: connection, isDemo: false,
            probe: { await Discovery.probe(address, pin: pin) },
            logout: { await connection.logout() },
            certificateFailure: { await connection.lastCertificateFailure })
    }

    static func demo(_ connection: any RouterConnection) -> RouterLink {
        let box = InternetBox(connection: connection)
        return RouterLink(
            connection: connection, isDemo: true,
            probe: {
                guard let answer = try? await box.devices.info() else { return .nothing }
                return .internetBox(DeviceInfo(json: answer.body))
            },
            logout: {}, certificateFailure: { nil })
    }
}
