import Foundation
import LocalAuthentication
import os

/// Face ID or the passcode (02 › Security and privacy): for secrets on screen, and for App lock.
enum Authenticator {
    private static let logger = Logger(subsystem: "netzli", category: "authentication")

    enum Outcome: Equatable {
        case authenticated
        /// The user cancelled, or Face ID failed.
        case refused
        /// The iPhone has no passcode, so there's nothing to check with.
        case noPasscode
    }

    static func authenticate(reason: String) async -> Outcome {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            if (error as? LAError)?.code == .passcodeNotSet { return .noPasscode }
            logger.notice("Can't authenticate: \(error?.localizedDescription ?? "unknown", privacy: .public)")
            return .refused
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                ? .authenticated : .refused
        } catch {
            return .refused
        }
    }
}

/// Secrets on screen (01 › Secrets): Wi-Fi passwords show after Face ID or the passcode, for 1 minute.
@MainActor
@Observable
final class SecretsGate {
    static let unlockedFor: Duration = .seconds(60)

    private(set) var isUnlocked = false
    /// Screens open that show a secret, e.g. *Share Wi-Fi*: the app switcher mustn't show them.
    private(set) var openScreens = 0
    @ObservationIgnored private var relock: Task<Void, Never>?

    /// Whether a secret may be on screen: the privacy cover hides the app in the app switcher then.
    var mayShowSecrets: Bool { isUnlocked || openScreens > 0 }

    func screenOpened() { openScreens += 1 }
    func screenClosed() { openScreens = max(0, openScreens - 1) }

    /// Asks for Face ID or the passcode, unless secrets are unlocked already. An iPhone without a passcode has
    /// nothing to check with: its secrets show without asking.
    func unlock(reason: String) async -> Bool {
        if isUnlocked { return true }
        switch await Authenticator.authenticate(reason: reason) {
        case .authenticated, .noPasscode:
            isUnlocked = true
            relock?.cancel()
            relock = Task {
                try? await Task.sleep(for: Self.unlockedFor)
                guard !Task.isCancelled else { return }
                isUnlocked = false
            }
            return true
        case .refused:
            return false
        }
    }

    func lock() {
        relock?.cancel()
        isUnlocked = false
    }
}
