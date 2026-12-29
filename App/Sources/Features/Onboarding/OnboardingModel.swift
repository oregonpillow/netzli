import Foundation
import InternetBoxKit

/// Checks a router password by logging in (01 › Onboarding, *Password*): a new connection for each try, as a
/// connection sends a refused password only once (02 › Session). It reads the session's user, then logs out.
enum PasswordCheck {
    enum Outcome: Equatable {
        case accepted
        case wrongPassword
        /// Too many wrong passwords: the router refuses logins until then (03 › Login).
        case blocked(until: Date)
        case unreachable
        case certificate(CertificateDetails?)
        case failed(String)

        /// For problem reports, without the details' text.
        var problem: Problem.Kind? {
            switch self {
            case .accepted: nil
            case .wrongPassword: .wrongPassword
            case .blocked: .loginBlocked
            case .unreachable: .unreachable
            case .certificate: .certificate
            case .failed: .failed
            }
        }

        /// The words for a problem.
        var message: String? {
            switch self {
            case .accepted, .blocked: nil
            case .wrongPassword: String(localized: "The router didn't accept this password.")
            case .unreachable:
                String(localized: "Can't reach the router. Check that this iPhone is on your home Wi-Fi.")
            case .certificate: String(localized: "This router's certificate can't be checked.")
            case .failed(let details): String(localized: "Something went wrong. Details: \(details)")
            }
        }
    }

    static func check(
        address: RouterAddress, username: String, password: String, pin: CertificatePin?, now: Date = .now
    ) async -> Outcome {
        let connection = HTTPRouterConnection(address: address, username: username, password: password, pin: pin)
        do {
            _ = try await InternetBox(connection: connection).httpService.currentUser()
            await connection.logout()
            return .accepted
        } catch let error as RouterError {
            switch error {
            case .wrongPassword: return .wrongPassword
            case .loginBlocked(let seconds): return .blocked(until: now.addingTimeInterval(TimeInterval(seconds)))
            case .unreachable: return .unreachable
            case .certificate: return .certificate(await connection.lastCertificateFailure)
            default: return .failed(error.description)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

/// Onboarding (01 › Onboarding): welcome, the Local Network permission, finding the router, its password, a name.
@MainActor
@Observable
final class OnboardingModel {
    /// Where onboarding starts: Welcome on first launch; finding the router when adding one from Settings; the
    /// password for a router that answered instead of the saved one.
    enum Start: Hashable {
        case welcome
        case find
        case password(FoundRouter)
    }

    enum Step: Hashable {
        case localNetwork, find, password, name
    }

    enum Search: Equatable {
        case idle
        case searching
        case found(FoundRouter)
        case nothing
        /// Something answered with a certificate that can't be checked.
        case untrusted(CertificateDetails)
    }

    let start: Start
    var path: [Step] = []
    /// Where what goes wrong is noted, for problem reports (02 › Problem reports).
    @ObservationIgnored var problems: ProblemLog?

    var localNetwork: LocalNetworkAccess?
    var isCheckingLocalNetwork = false

    var search = Search.idle
    var addressProblem: String?
    var isProbingAddress = false

    var found: FoundRouter?
    var username = "admin"
    var password = ""
    var isCheckingPassword = false
    var problem: String?
    var blockedUntil: Date?
    var certificateQuestion: CertificateQuestion?

    var name = RouterProfile.defaultName

    init(start: Start) {
        self.start = start
        if case .password(let router) = start { found = router }
        #if DEBUG
            if let pipe = LaunchOptions(arguments: ProcessInfo.processInfo.arguments).testPasswordPipe {
                Task { [weak self] in
                    // Opening a pipe waits for its writer, so it's read away from the main actor.
                    let read = Task.detached { try? FileHandle(forReadingFrom: URL(filePath: pipe)).readToEnd() }
                    if let data = await read.value, let password = String(data: data, encoding: .utf8) {
                        self?.password = password
                    }
                }
            }
        #endif
    }

    // MARK: - Local network

    /// Connects to the router's likely addresses, which makes iOS ask for the Local Network permission, and goes on
    /// to finding the router unless it's denied.
    func checkLocalNetwork(isActive: @MainActor () -> Bool) async {
        isCheckingLocalNetwork = true
        defer { isCheckingLocalNetwork = false }
        let access = await LocalNetworkCheck.check(hosts: LocalNetworkCheck.hosts(), isActive: isActive)
        localNetwork = access
        if access != .denied { path.append(.find) }
    }

    // MARK: - Finding the router

    func findRouter() async {
        search = .searching
        let outcome = await Discovery.find()
        if let router = outcome.found {
            search = .found(FoundRouter(address: router.address, info: router.info))
        } else if let untrusted = outcome.untrusted.first {
            search = .untrusted(untrusted)
            problems?.note(.discovery, .certificate)
        } else {
            search = .nothing
            problems?.note(.discovery, .nothingFound)
        }
    }

    /// *Enter address*: a host name or an IP address.
    func connect(to text: String) async -> Bool {
        addressProblem = nil
        let address: RouterAddress
        do {
            address = try RouterAddress(text)
        } catch {
            addressProblem = (error as? RouterError)?.description ?? error.localizedDescription
            return false
        }
        isProbingAddress = true
        defer { isProbingAddress = false }
        let result = await Discovery.probe(address)
        switch result {
        case .internetBox(let info, _):
            search = .found(FoundRouter(address: result.address(asked: address), info: info))
            return true
        case .untrustedCertificate(let details):
            search = .untrusted(details)
            problems?.note(.discovery, .certificate)
            return true
        case .nothing:
            problems?.note(.discovery, .nothingFound)
            addressProblem = String(
                localized:
                    "No Internet-Box answers at this address. Check it, and that this iPhone is on your home Wi-Fi.")
            return false
        }
    }

    /// The user chose to trust a certificate: ask the router again, accepting only that key.
    func trust(_ details: CertificateDetails) async {
        guard let pin = details.pin, let address = try? RouterAddress(details.host) else { return }
        search = .searching
        switch await Discovery.probe(address, pin: pin) {
        case .internetBox(let info, _): search = .found(FoundRouter(address: address, info: info, pin: pin))
        case .untrustedCertificate(let details): search = .untrusted(details)
        case .nothing: search = .nothing
        }
    }

    func choose(_ router: FoundRouter) {
        found = router
        problem = nil
        path.append(.password)
    }

    /// The name suggested for the router: its model, e.g. "Internet-Box 5 Pro", or "Home" when it doesn't say.
    static func suggestedName(for router: FoundRouter?) -> String {
        RouterModelName.display(router?.info.modelName) ?? RouterProfile.defaultName
    }

    // MARK: - Password

    func checkPassword() async {
        guard var found, !password.isEmpty, blockedUntil == nil, !isCheckingPassword else { return }
        isCheckingPassword = true
        defer { isCheckingPassword = false }
        // By its name, an Internet Box 5 Pro may not take the login: at its home address it does (02 › *Home address*).
        if found.homeAddress == nil, IPv4Address(found.address.host)?.isPrivate != true,
            let serial = found.info.serialNumber
        {
            found.homeAddress = await Discovery.homeAddress(of: serial)
            if self.found?.info.serialNumber == serial { self.found?.homeAddress = found.homeAddress }
        }
        let outcome = await PasswordCheck.check(
            address: found.homeAddress ?? found.address, username: username, password: password, pin: found.pin)
        if let problem = outcome.problem { problems?.note(.login, problem) }
        switch outcome {
        case .accepted:
            problem = nil
            name = Self.suggestedName(for: found)
            path.append(.name)
        case .blocked(let until):
            problem = nil
            blockedUntil = until
        case .certificate(let details):
            problem = outcome.message
            certificateQuestion = CertificateQuestion(details: details)
        default:
            problem = outcome.message
        }
    }

    /// After "Trust this router?" on the password step: the same router, with the pin.
    func trustForPassword(_ details: CertificateDetails) {
        guard let pin = details.pin else { return }
        found?.pin = pin
        problem = nil
    }

    // MARK: - Done

    /// The router's profile, remembered by its serial number.
    var profile: RouterProfile? {
        guard let found, let serial = found.info.serialNumber, !serial.isEmpty else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var profile = RouterProfile(
            serialNumber: serial, name: trimmed.isEmpty ? Self.suggestedName(for: found) : trimmed,
            address: found.address, username: username)
        profile.pin = found.pin
        profile.homeAddress = found.homeAddress
        profile.model = found.info.modelName
        profile.firmware = found.info.softwareVersion
        profile.lastSeen = .now
        return profile
    }
}
