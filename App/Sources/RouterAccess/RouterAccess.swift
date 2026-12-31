import Foundation
import InternetBoxKit
import os

/// What `RouterAccess` needs from the app: the saved routers, their passwords, the demo and the snapshot cache. The
/// app's model gives it (`AppModel`); tests give their own.
@MainActor
protocol RouterAccessHost: AnyObject {
    var profiles: [RouterProfile] { get }
    /// The router the app shows.
    var activeSerial: String? { get }
    func password(serialNumber: String) -> String?
    /// The router refused the saved password: it isn't tried again until the user enters it in the app (06 ›
    /// RouterAccess).
    func passwordRefused(serialNumber: String)
    /// The demo's router and its profile while the app is in demo mode, else nil.
    func demo() async -> (profile: RouterProfile, connection: any RouterConnection)?
    /// Keeps what a job read or changed in the router's snapshot cache, so the app and the pickers show it; nil is
    /// the demo's router, which has no cache.
    func updateSnapshot(of serialNumber: String?, _ update: (inout Snapshot) -> Void)
}

/// Connects to a saved router for one short job, then logs out (06 › RouterAccess): the actions in Shortcuts and
/// background refresh, which don't use the screens' stores. Each job has a session of its own, also while the app is
/// open.
@MainActor
struct RouterAccess {
    private static let logger = Logger(subsystem: "netzli", category: "access")
    /// How long a job may take, from finding the router to its last answer: iOS gives an action about 30 seconds.
    static let defaultLimit: Duration = .seconds(20)
    /// How long logging out may take after the job.
    static let logoutLimit: Duration = .seconds(3)

    let host: any RouterAccessHost
    /// How to reach a saved router: at its saved address, with its password. Tests answer from a script.
    var link: @MainActor (RouterProfile, String?) -> RouterLink = { .http($0, password: $1) }

    init(host: any RouterAccessHost) {
        self.host = host
    }

    /// Finds the router, logs in, runs `job`, and logs out, also when the job fails. Errors are `RouterAccessError`s,
    /// which say what to do in the app's words, apart from the job's own and `CancellationError`.
    ///
    /// - Parameters:
    ///   - serialNumber: the router to use. nil: the active one if it answers, or else any saved one that answers.
    ///   - limit: how long finding the router and the job may take together.
    ///   - job: gets the router's profile too, e.g. for the IDs of the devices it lists.
    ///   - cache: puts what the job read or changed into the router's snapshot, after it worked, dated when it was
    ///     read: the screens keep a part that's newer than theirs (`Snapshot.keepingNewer(from:)`).
    func run<T: Sendable>(
        on serialNumber: String? = nil, within limit: Duration = defaultLimit,
        _ job: @escaping @Sendable (InternetBox, RouterProfile) async throws -> T,
        cache: ((T, inout Snapshot) -> Void)? = nil
    ) async throws -> T {
        if let demo = await host.demo() {
            let box = InternetBox(connection: demo.connection)
            let value: T
            do {
                value = try await Self.limited(limit) { try await job(box, demo.profile) }
            } catch {
                throw Self.failure(error)
            }
            if let cache { host.updateSnapshot(of: nil) { cache(value, &$0) } }
            return value
        }
        let start = ContinuousClock.now
        let (profile, link) = try await find(serialNumber)
        try checkPassword(of: profile)
        let box = InternetBox(connection: link.connection)
        let value: T
        do {
            value = try await Self.limited(limit - (ContinuousClock.now - start)) { try await job(box, profile) }
        } catch {
            await Self.logout(link)
            if case .wrongPassword? = error as? RouterError {
                Self.logger.notice("The router refused the password: not trying it again")
                host.passwordRefused(serialNumber: profile.serialNumber)
            }
            throw Self.failure(error)
        }
        await Self.logout(link)
        if let cache { host.updateSnapshot(of: profile.serialNumber) { cache(value, &$0) } }
        return value
    }

    /// `run`, for a job that doesn't need the router's profile.
    func run<T: Sendable>(
        on serialNumber: String? = nil, within limit: Duration = defaultLimit,
        _ job: @escaping @Sendable (InternetBox) async throws -> T,
        cache: ((T, inout Snapshot) -> Void)? = nil
    ) async throws -> T {
        try await run(on: serialNumber, within: limit, { box, _ in try await job(box) }, cache: cache)
    }

    /// The router a job would run on, found as `run` finds it, without logging in: e.g. to ask first with the right
    /// warning, and not when it can't be reached (06 › Asking first). In demo mode, the demo's.
    func router(_ serialNumber: String? = nil) async throws -> RouterProfile {
        if let demo = await host.demo() { return demo.profile }
        let (profile, _) = try await find(serialNumber)
        try checkPassword(of: profile)
        return profile
    }

    /// A refused password isn't tried again until the user enters it in the app (06 › RouterAccess).
    private func checkPassword(of profile: RouterProfile) throws {
        guard !profile.passwordNeeded, host.password(serialNumber: profile.serialNumber) != nil else {
            throw RouterAccessError.wrongPassword
        }
    }

    // MARK: - Finding the router

    /// Where a router answers, without the password (02 › Discovery).
    private enum Reach: Sendable {
        case found(RouterLink)
        case certificate
        case nothing
    }

    /// The router asked for; otherwise the active one, or any other saved one: all are asked at once, and the active
    /// one wins when it answers. A router answers when `DeviceInfo:get` gives its serial number within 3 seconds, at
    /// its home address or its saved address.
    private func find(_ serialNumber: String?) async throws -> (RouterProfile, RouterLink) {
        var candidates = host.profiles
        if let serialNumber {
            candidates = candidates.filter { $0.serialNumber == serialNumber }
        } else if let active = candidates.firstIndex(where: { $0.serialNumber == host.activeSerial }) {
            candidates.insert(candidates.remove(at: active), at: 0)
        }
        guard !candidates.isEmpty else { throw RouterAccessError.noRouter }
        let links = candidates.map { link($0, host.password(serialNumber: $0.serialNumber)) }
        let reaches = await withTaskGroup(of: (Int, Reach).self) { group in
            for (index, profile) in candidates.enumerated() {
                let link = links[index]
                group.addTask { (index, await Self.reach(profile, through: link)) }
            }
            var reaches = [Reach](repeating: .nothing, count: candidates.count)
            for await (index, reach) in group { reaches[index] = reach }
            return reaches
        }
        for (index, reach) in reaches.enumerated() {
            if case .found(let link) = reach { return (candidates[index], link) }
        }
        if reaches.contains(where: { if case .certificate = $0 { true } else { false } }) {
            throw RouterAccessError.certificate
        }
        throw RouterAccessError.unreachable
    }

    /// Asks the router's home address and its saved address at once. The home address wins when the router answers
    /// there, as on the screens (`RouterStore`).
    private nonisolated static func reach(_ profile: RouterProfile, through link: RouterLink) async -> Reach {
        let home = profile.homeAddress.flatMap { $0 == profile.address ? nil : $0 }
        async let atHome = probe(link, at: home)
        async let atAddress = link.probe(profile.address)
        if let home, case .internetBox(let found, _) = await atHome, found.serialNumber == profile.serialNumber {
            return .found(link.moved(home))
        }
        switch await atAddress {
        case .internetBox(let found, _) where found.serialNumber == profile.serialNumber: return .found(link)
        case .untrustedCertificate: return .certificate
        case .internetBox, .nothing: return .nothing
        }
    }

    private nonisolated static func probe(
        _ link: RouterLink, at address: RouterAddress?
    ) async -> Discovery.ProbeResult {
        guard let address else { return .nothing }
        return await link.probe(address)
    }

    // MARK: - Running

    /// `work`, or `notAnswering` when it takes longer than `limit`: it's cancelled then.
    private nonisolated static func limited<T: Sendable>(
        _ limit: Duration, _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                return nil
            }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let value = first else {
                throw RouterAccessError.notAnswering
            }
            return value
        }
    }

    /// Ends the job's session, for at most a few seconds: the router ends it by itself later otherwise.
    private nonisolated static func logout(_ link: RouterLink) async {
        _ = try? await limited(logoutLimit) { await link.logout() }
    }

    /// What a failure means for the user.
    nonisolated static func failure(_ error: any Error) -> any Error {
        guard let error = error as? RouterError else { return error }
        switch error {
        // The router answered who it is a moment ago.
        case .unreachable: return RouterAccessError.notAnswering
        case .certificate: return RouterAccessError.certificate
        case .wrongPassword: return RouterAccessError.wrongPassword
        case .loginBlocked(let seconds): return RouterAccessError.loginBlocked(seconds: seconds)
        case .notAvailable, .notPermitted: return RouterAccessError.notAvailable
        case .rejected(let status, let reasons):
            let reason = reasons.isEmpty ? "HTTP \(status)" : reasons.map(\.text).joined(separator: " ")
            return RouterAccessError.rejected(reason)
        case .invalidInput(let message): return RouterAccessError.invalidInput(message)
        case .unexpectedAnswer: return RouterAccessError.unexpectedAnswer
        }
    }
}

/// Why an action or a background check couldn't do its job, in the app's words (06 › Errors, 01 › *Connection
/// states*). Shortcuts shows the message.
enum RouterAccessError: Error, Hashable, CustomLocalizedStringResourceConvertible {
    /// No router is saved, or not the one asked for.
    case noRouter
    /// No saved router answers: not at home, or the VPN is off.
    case unreachable
    /// The router refused the password, now or before.
    case wrongPassword
    /// Too many wrong passwords: the router refuses logins for this many seconds.
    case loginBlocked(seconds: Int)
    /// The router answered who it is, but not the job, or not in time.
    case notAnswering
    /// The router's certificate fails the check (02 › TLS).
    case certificate
    /// The router doesn't have the function.
    case notAvailable
    /// The router refused, with its reason.
    case rejected(String)
    /// The kit's own check, with its message.
    case invalidInput(String)
    case unexpectedAnswer
    /// A device chosen in a shortcut that the router no longer lists, with its name.
    case deviceGone(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noRouter:
            "Set up your router in the app first."
        case .unreachable:
            "Can't reach your router. Connect to your home Wi-Fi, or turn on your VPN."
        case .wrongPassword:
            "The router didn't accept the password. Open the app to enter it again."
        case .loginBlocked(let seconds):
            "Too many wrong passwords. Try again in \(seconds) seconds."
        case .notAnswering:
            "The router isn't answering. Try again in a moment."
        case .certificate:
            "This router's certificate can't be checked. Open the app to see why."
        case .notAvailable:
            "Your router doesn't have this."
        case .rejected(let reason):
            "The router didn't accept this: \(Self.withoutFullStop(reason))."
        case .invalidInput(let message):
            // Already in the app's language: the kit's own words.
            LocalizedStringResource(stringLiteral: message)
        case .unexpectedAnswer:
            "Netzli doesn't understand the router's answer."
        case .deviceGone(let name):
            "\(name) isn't on your router's list any more."
        }
    }

    private static func withoutFullStop(_ text: String) -> String {
        text.hasSuffix(".") ? String(text.dropLast()) : text
    }
}
