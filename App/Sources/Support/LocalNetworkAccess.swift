import Foundation
import InternetBoxKit
import Network
import Synchronization

/// Whether iOS lets the app reach devices on the home network (01 › Onboarding, *Local network*). iOS asks the user
/// the first time the app connects to a local address, and doesn't tell apps the answer: this check connects to the
/// addresses the router may have and watches what happens.
enum LocalNetworkAccess: Equatable, Sendable {
    case allowed
    /// The connections wait because local network access is denied, while the app is in front (so not because the
    /// question is on screen).
    case denied
    /// Nothing to tell from, e.g. not on Wi-Fi, or no answer within a minute.
    case unknown
}

enum LocalNetworkCheck {
    static let deniedFor: Duration = .seconds(2)
    static let giveUpAfter: Duration = .seconds(60)

    /// Connects to `hosts` on port 443:
    ///
    /// - allowed: a connection is ready, or failed or waits on a path that's usable (nothing answered, but iOS let
    ///   it try);
    /// - denied: a connection waits with `localNetworkDenied` for 2 s while `isActive` says the app is in front;
    /// - unknown: after a minute, or without addresses.
    @MainActor
    static func check(hosts: [String], isActive: @MainActor () -> Bool) async -> LocalNetworkAccess {
        guard !hosts.isEmpty else { return .unknown }
        let probes = hosts.map(Probe.init)
        defer {
            for probe in probes { probe.cancel() }
        }
        let clock = ContinuousClock()
        let start = clock.now
        var deniedSince: ContinuousClock.Instant?
        while clock.now - start < giveUpAfter, !Task.isCancelled {
            let states = probes.map(\.state)
            if states.contains(.reached) { return .allowed }
            if states.contains(.denied), isActive() {
                let since = deniedSince ?? clock.now
                deniedSince = since
                if clock.now - since >= deniedFor { return .denied }
            } else {
                deniedSince = nil
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return .unknown
    }

    final class Probe: Sendable {
        enum State: Sendable { case pending, reached, denied }

        let connection: NWConnection
        private let latest = Mutex(State.pending)

        init(host: String) {
            connection = NWConnection(host: NWEndpoint.Host(host), port: 443, using: .tcp)
            connection.stateUpdateHandler = { [weak self] state in self?.update(state) }
            connection.start(queue: .global(qos: .userInitiated))
        }

        private func update(_ state: NWConnection.State) {
            let path = connection.currentPath
            let new: State? =
                switch state {
                case .ready: .reached
                case .waiting, .failed:
                    path?.unsatisfiedReason == .localNetworkDenied
                        ? .denied : path?.status == .satisfied ? .reached : .pending
                default: nil
                }
            if let new { latest.withLock { if $0 != .reached { $0 = new } } }
        }

        var state: State { latest.withLock { $0 } }

        func cancel() {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
    }

    /// The addresses to check: those discovery tries after the router's name (02 › Discovery). Empty when the phone
    /// isn't on Wi-Fi.
    static func hosts() -> [String] {
        guard let network = LocalNetwork.current() else { return [] }
        return Discovery.candidates(network: network, dnsServers: Discovery.dnsServers()).map(\.host)
    }
}

/// Tells the app when the network changes, e.g. from Wi-Fi to mobile data or when the VPN connects (02 ›
/// Discovery), so it checks the router again.
@MainActor
final class NetworkMonitor {
    private let monitor = NWPathMonitor()
    private var last: String?
    private var pending: Task<Void, Never>?
    /// How this iPhone is connected now, for problem reports.
    private(set) var connection: PhoneConnection?

    func start(onChange: @escaping @MainActor () -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            let signature = Self.signature(of: path)
            let connection = PhoneConnection(path)
            Task { @MainActor in
                self?.connection = connection
                self?.changed(signature, onChange: onChange)
            }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    func stop() {
        monitor.cancel()
        pending?.cancel()
    }

    private func changed(_ signature: String, onChange: @escaping @MainActor () -> Void) {
        defer { last = signature }
        guard let last, last != signature else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            onChange()
        }
    }

    nonisolated static func signature(of path: NWPath) -> String {
        let interfaces = path.availableInterfaces.map(\.name).joined(separator: ",")
        return "\(path.status) \(interfaces)"
    }
}

/// How this iPhone is connected, for problem reports (01 › *Reporting a problem*): the kind only.
enum PhoneConnection: String, Sendable {
    case wifi = "Wi-Fi"
    case mobileData = "mobile data"
    case wired
    /// e.g. a VPN that takes all traffic.
    case other = "other, e.g. a VPN"
    case none = "no network"

    nonisolated init(_ path: NWPath) {
        if path.status != .satisfied {
            self = .none
        } else if path.usesInterfaceType(.other) {
            self = .other
        } else if path.usesInterfaceType(.wifi) {
            self = .wifi
        } else if path.usesInterfaceType(.cellular) {
            self = .mobileData
        } else if path.usesInterfaceType(.wiredEthernet) {
            self = .wired
        } else {
            self = .other
        }
    }
}
