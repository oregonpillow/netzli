import Foundation
import InternetBoxKit

/// A change to make on the router, as a screen gives it to `ChangeCoordinator` (01 › Safety): the router function, what
/// to ask first, and what it cuts off.
struct Change<Result: Sendable> {
    /// The function's name in 05, e.g. "wifi.set_enabled": its question and what to read back come from
    /// `FunctionCatalog`.
    var function: String
    /// Its arguments, with pyinternetbox's names, e.g. `["enable": false]`: they decide whether the catalog's question
    /// applies, and what's read back, e.g. a device's time limit by its `mac`.
    var arguments: [String: JSONValue]
    /// The control it belongs to, which shows progress while the change waits or runs: by default the function, e.g.
    /// with a device's MAC address for a device's switch.
    var key: String
    /// A question of the screen's own, where the catalog has none: e.g. before deleting what can't be undone (01 ›
    /// Safety).
    var question: String?
    /// The confirm button's title, e.g. "Delete". By default it comes from the question: "Turn off", "Turn on",
    /// "Restart", "Save" or "Continue".
    var confirm: String?
    /// What will change, under the question.
    var details: [ChangeDetail]
    /// What it cuts off, for the *This iPhone* warning (01 › Safety).
    var cutsOff: CutOff
    /// Whether the stores show the change once it's read back. The router can answer before it switches, e.g. an
    /// Internet Box 5 Pro turning Wi-Fi off: until they show it, it's read back again, and the control stays busy, so
    /// it isn't switched back before the router has switched (03 › Quirks to keep). nil: reading it back once is enough.
    var shows: (@MainActor @Sendable (RouterStore) -> Bool)?
    /// Makes the change.
    var run: @Sendable (InternetBox) async throws -> Result

    init(
        _ function: String, arguments: [String: JSONValue] = [:], key: String? = nil, question: String? = nil,
        confirm: String? = nil, details: [ChangeDetail] = [], cutsOff: CutOff = .nothing,
        run: @escaping @Sendable (InternetBox) async throws -> Result
    ) {
        self.function = function
        self.arguments = arguments
        self.key = key ?? function
        self.question = question
        self.confirm = confirm
        self.details = details
        self.cutsOff = cutsOff
        self.run = run
    }
}

/// A line of what a change does, under its question, e.g. "Name: Müller".
struct ChangeDetail: Hashable, Sendable, Identifiable {
    var label: String
    var value: String

    var id: String { label }

    /// A secret that changes, e.g. a new password: it doesn't show (01 › Safety).
    static func secret(_ label: String) -> ChangeDetail {
        ChangeDetail(label: label, value: "••••••••")
    }
}

/// What a change cuts off for a while, for the *This iPhone* warning (01 › Safety).
enum CutOff: Hashable, Sendable {
    case nothing
    /// Every Wi-Fi network, the guest Wi-Fi's too: Wi-Fi off.
    case wifi
    /// Every Wi-Fi network during the Wi-Fi schedule's off periods: the schedule turned on. It warns like `.wifi`, but
    /// the connection goes at once only if Wi-Fi is off now (`offNow`).
    case wifiSchedule(offNow: Bool)
    /// The home Wi-Fi on these bands: a new name or password, or band steering. On a router without 6 GHz Wi-Fi of its
    /// own, new settings for 5 GHz also go to 6 GHz, for WLAN-Boxes (03 › Quirks to keep, *Wi-Fi settings*).
    case homeWiFi(bands: Set<WiFiBand>)
    /// Every Wi-Fi network on a band, the guest Wi-Fi's too, as they share the band's radio: a new channel.
    case radio(WiFiBand)
    /// The guest Wi-Fi: off, or new settings.
    case guestWiFi
    /// The VPN: its server turned off. It cuts off a device that isn't connected to the router itself, as it may be
    /// away from home and use the VPN. At home, that's a false alarm that costs the few seconds the check takes.
    case vpn
    /// Everything, for a few minutes: a restart or a restore.
    case restart

    /// The home Wi-Fi on every band.
    static let allHomeWiFi = CutOff.homeWiFi(bands: Set(WiFiBand.allCases))

    /// The home Wi-Fi on a band, or on every band for nil. On a router without 6 GHz Wi-Fi of its own (`copiesTo6GHz`),
    /// 5 GHz settings also go to 6 GHz.
    static func homeWiFi(band: WiFiBand?, copiesTo6GHz: Bool = true) -> CutOff {
        switch band {
        case nil: allHomeWiFi
        case .fiveGHz? where copiesTo6GHz: .homeWiFi(bands: [.fiveGHz, .sixGHz])
        case let band?: .homeWiFi(bands: [band])
        }
    }

    /// Whether it cuts off a device connected this way. nil: the device isn't connected to the router itself, e.g.
    /// it's away from home and uses the VPN; only a restart, or the VPN turned off, cuts it off.
    func cutsOff(_ connection: DeviceConnection?) -> Bool {
        switch self {
        case .nothing:
            return false
        case .restart:
            return true
        case .wifi, .wifiSchedule:
            if case .wifi = connection { return true }
            return false
        case .homeWiFi(let bands):
            guard case .wifi(let band, let guest) = connection, !guest else { return false }
            // A band it doesn't know could be any of them.
            return band.map(bands.contains) ?? !bands.isEmpty
        case .radio(let radioBand):
            guard case .wifi(let band, _) = connection else { return false }
            return band.map { $0 == radioBand } ?? true
        case .guestWiFi:
            guard case .wifi(_, let guest) = connection else { return false }
            return guest
        case .vpn:
            return connection == nil
        }
    }

    /// Whether the connection goes as soon as the change is made: not for a Wi-Fi schedule whose off periods start
    /// later.
    var isImmediate: Bool {
        self != .wifiSchedule(offNow: false)
    }
}

/// How a change ended.
enum ChangeOutcome<Result: Sendable>: Sendable {
    /// The router made it, and the stores show what it says now.
    case done(Result)
    /// This iPhone lost its connection, as the question said it would, so whether the router made the change isn't
    /// known: the stores show what the router says once it answers again.
    case unconfirmed
    /// The user didn't confirm it.
    case cancelled
    /// It didn't work: the failure shows.
    case failed(ChangeFailure)

    var result: Result? {
        if case .done(let result) = self { result } else { nil }
    }
}

/// The question before a change, which the sheet shows (01 › Safety).
struct ChangeQuestion: Identifiable, Hashable {
    let id = UUID()
    var text: String
    /// "This iPhone will lose its connection to the router too.", when it will.
    var warning: String?
    var details: [ChangeDetail]
    var confirm: String
    /// The view that shows it: the sheet on top when it was asked (`changeHost()`).
    var host: UUID?
}

/// Why a change didn't work, in plain words, with the router's own reasons under *Details* (01 › Safety).
struct ChangeFailure: Identifiable, Hashable, Sendable {
    let id = UUID()
    var message: String
    /// What it means, when the message needs it.
    var explanation: String?
    /// The router's reasons.
    var details: String?
    /// The view that shows it (`changeHost()`).
    var host: UUID?

    init(message: String, explanation: String? = nil, details: String? = nil) {
        self.message = message
        self.explanation = explanation
        self.details = details
    }

    /// - Parameter secretResult: whether the change's answer is a secret, e.g. a VPN device's configuration: then an
    ///   answer that can't be read isn't shown.
    init(_ error: any Error, secretResult: Bool = false) {
        switch error as? RouterError {
        case .rejected(let status, let reasons)?:
            self.init(
                message: String(localized: "The router didn't accept this change."),
                details: reasons.isEmpty ? "HTTP \(status)" : reasons.map(\.text).joined(separator: "\n"))
        case .invalidInput(let message)?:
            self.init(message: message)
        case .notAvailable(let reason)?:
            self.init(message: String(localized: "This router can't make this change."), details: reason)
        case .notPermitted(let reason)?:
            self.init(message: String(localized: "The router doesn't allow this change."), details: reason)
        case .unexpectedAnswer(let details)?:
            self.init(
                message: String(localized: "Netzli doesn't understand the router's answer."),
                explanation: String(localized: "The change may have been made."),
                details: secretResult ? nil : details)
        case .unreachable(let underlying)?:
            self.init(
                message: String(localized: "Netzli lost the connection to the router."),
                explanation: String(localized: "The change may not have been made."),
                details: underlying.localizedDescription)
        case .wrongPassword?:
            self.init(message: String(localized: "The router didn't accept the password."))
        case .loginBlocked?:
            self.init(message: String(localized: "Too many wrong passwords. Try again in a moment."))
        case .certificate?:
            self.init(message: String(localized: "This router's certificate can't be checked."))
        case nil:
            self.init(message: String(localized: "Something went wrong."), details: error.localizedDescription)
        }
    }

    /// The connection failed as a whole before the change's turn came, so it wasn't sent.
    static var notSent: ChangeFailure {
        ChangeFailure(
            message: String(localized: "The change wasn't made."),
            explanation: String(localized: "Netzli can't reach your router now."))
    }

    /// The router didn't answer again in time after a change that cut this iPhone off.
    static func notReachedAgain(restart: Bool) -> ChangeFailure {
        restart
            ? ChangeFailure(
                message: String(localized: "The router hasn't answered since it began restarting."),
                explanation: String(localized: "Netzli reads its settings again once it answers."))
            : ChangeFailure(
                message: String(localized: "This iPhone lost its connection to the router, as expected."),
                explanation: String(
                    localized: "Netzli reads the router's settings again once this iPhone is back on your home network."
                ))
    }
}
