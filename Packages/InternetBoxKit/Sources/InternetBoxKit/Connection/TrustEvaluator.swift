import CryptoKit
import Foundation
import Security
import Synchronization

/// A router's certificate that the user chose to trust although it can't be checked: the SHA-256 of its public key
/// (02 › TLS). From then on, only that key is accepted from that router.
public struct CertificatePin: Sendable, Hashable, Codable {
    /// Base64 of the SHA-256 of the public key's external representation (`SecKeyCopyExternalRepresentation`).
    public var publicKeySHA256: String

    public init(publicKeySHA256: String) {
        self.publicKeySHA256 = publicKeySHA256
    }
}

/// A certificate that didn't pass the check: what to show before asking "Trust this router?".
public struct CertificateDetails: Sendable, Hashable, Codable {
    public var host: String
    /// The certificate's name, e.g. "internetbox.swisscom.ch".
    public var subject: String?
    /// The name of the certificate that signed it, e.g. "SwissSign RSA TLS OV ICA 2022 - 1".
    public var issuer: String?
    /// What the system said, e.g. that the certificate has expired.
    public var reason: String
    /// What a pin for this certificate would be.
    public var pin: CertificatePin?

    public var summary: String {
        var parts = ["\(host): \(reason)"]
        if let subject { parts.append("Certificate for \(subject)") }
        if let issuer { parts.append("issued by \(issuer)") }
        if let pin { parts.append("key SHA-256 \(pin.publicKeySHA256)") }
        return parts.joined(separator: ", ")
    }
}

/// Checks the router's certificate (02 › TLS):
///
/// 1. For a host name, the system's check for that name.
/// 2. Otherwise, e.g. for 192.168.1.1, the same chain checked for the name `internetbox.swisscom.ch`, which the
///    router's certificate is for.
/// 3. If that fails too, the pinned key, if there is one. Checking is never turned off.
final class TrustEvaluator: NSObject, URLSessionDelegate, Sendable {
    let pin: CertificatePin?
    private let failures = Mutex<[String: CertificateDetails]>([:])
    private let passed = Mutex<[String: CertificateDetails]>([:])

    init(pin: CertificatePin?) {
        self.pin = pin
    }

    /// The failed check for a host, once: the connection turns it into `RouterError.certificate`.
    func takeFailure(for host: String) -> CertificateDetails? {
        failures.withLock { $0.removeValue(forKey: host) }
    }

    /// The last certificate of a host that passed, with how it passed as its `reason`.
    func accepted(for host: String) -> CertificateDetails? {
        passed.withLock { $0[host] }
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
            let trust = challenge.protectionSpace.serverTrust
        else {
            return (.performDefaultHandling, nil)
        }
        let host = challenge.protectionSpace.host
        switch Self.evaluate(trust, host: host, pin: pin) {
        case .passed(let details):
            failures.withLock { _ = $0.removeValue(forKey: host) }
            passed.withLock { $0[host] = details }
            return (.useCredential, URLCredential(trust: trust))
        case .failed(let details):
            failures.withLock { $0[host] = details }
            return (.cancelAuthenticationChallenge, nil)
        }
    }

    enum Verdict {
        /// The reason says how: checked for a name, or pinned.
        case passed(CertificateDetails)
        case failed(CertificateDetails)
    }

    static func evaluate(_ trust: SecTrust, host: String, pin: CertificatePin?) -> Verdict {
        let address = RouterAddress(host: host, port: nil)
        var names = [RouterAddress.routerName]
        if !address.isIPAddress, host != RouterAddress.routerName { names.insert(host, at: 0) }
        var reason = "The certificate can't be checked."
        for name in names {
            SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, name as CFString))
            var error: CFError?
            if SecTrustEvaluateWithError(trust, &error) {
                return .passed(details(of: trust, host: host, reason: "Checked for \(name)"))
            }
            if let error { reason = CFErrorCopyDescription(error) as String? ?? reason }
        }
        var found = details(of: trust, host: host, reason: reason)
        if let pin, found.pin == pin {
            found.reason = "Pinned: the key the user chose to trust"
            return .passed(found)
        }
        return .failed(found)
    }

    /// Nil if the certificate passes, otherwise what's wrong with it.
    static func check(_ trust: SecTrust, host: String, pin: CertificatePin?) -> CertificateDetails? {
        if case .failed(let details) = evaluate(trust, host: host, pin: pin) { return details }
        return nil
    }

    static func details(of trust: SecTrust, host: String, reason: String) -> CertificateDetails {
        let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
        let subject = chain.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        let issuer = chain.dropFirst().first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        var pin: CertificatePin?
        if let key = SecTrustCopyKey(trust), let data = SecKeyCopyExternalRepresentation(key, nil) as Data? {
            pin = CertificatePin(publicKeySHA256: Data(SHA256.hash(data: data)).base64EncodedString())
        }
        return CertificateDetails(host: host, subject: subject, issuer: issuer, reason: reason, pin: pin)
    }
}
