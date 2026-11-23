import Foundation

/// One router function in the app, as `FunctionCatalog` lists it: generated from pyinternetbox and the map of
/// `tools/gen_feature_catalog.py`, like 05 (02 › The API groups). Confirmations, read-back and Advanced mode use it.
public struct CatalogFunction: Sendable, Hashable {
    /// What a function does to the router: pyinternetbox's label.
    public enum Action: String, Sendable, Hashable {
        /// Changes nothing.
        case read
        /// Changes a setting.
        case write
        /// Also cuts the internet or Wi-Fi for others.
        case disruptive
    }

    /// Where it shows (05 › Columns).
    public enum Tier: String, Sendable, Hashable {
        /// Always visible.
        case everyday
        /// Only with Advanced mode on.
        case advanced
        /// No screen of its own: other features use it.
        case `internal`
    }

    /// A parameter of the Python method: its name, its type as Python writes it, and its default.
    public struct Parameter: Sendable, Hashable {
        public let name: String
        public let type: String
        /// nil when the parameter has no default and must be given.
        public let defaultValue: JSONValue?

        public init(_ name: String, _ type: String, default defaultValue: JSONValue? = nil) {
            self.name = name
            self.type = type
            self.defaultValue = defaultValue
        }
    }

    /// When the question is asked.
    public enum AskWhen: Sendable, Hashable {
        case always
        /// When a Boolean argument has this value, e.g. `enable` false for "turning off".
        case whenArgument(String, is: Bool)
        /// A rule written by hand, below.
        case rule(Rule)
    }

    public enum Rule: String, Sendable, Hashable {
        /// `scheduler.set_wifi_schedule`: when turning the schedule on with off periods.
        case onWithOffPeriods
    }

    /// What to read again after the change, to show what the router says (01 › Safety).
    public struct ReadBack: Sendable, Hashable {
        public let text: String
        /// The read functions it names, e.g. "wifi.status".
        public let functions: [String]

        public init(_ text: String, functions: [String]) {
            self.text = text
            self.functions = functions
        }
    }

    /// e.g. "wifi.set_guest_enabled".
    public let name: String
    public let parameters: [Parameter]
    public let action: Action
    /// The whole result is a secret, e.g. a backup.
    public let secretResult: Bool
    /// False for functions that work without the password.
    public let requiresPassword: Bool
    public let tier: Tier
    /// The screens it's used on, as 01 names them, or "—".
    public let screen: String
    /// The question to ask before running it, in the app's wording.
    public let question: String?
    public let askWhen: AskWhen?
    public let readBack: ReadBack?

    public init(
        name: String, parameters: [Parameter], action: Action, secretResult: Bool, requiresPassword: Bool, tier: Tier,
        screen: String, question: String? = nil, askWhen: AskWhen? = nil, readBack: ReadBack? = nil
    ) {
        self.name = name
        self.parameters = parameters
        self.action = action
        self.secretResult = secretResult
        self.requiresPassword = requiresPassword
        self.tier = tier
        self.screen = screen
        self.question = question
        self.askWhen = askWhen
        self.readBack = readBack
    }

    /// The resource group, e.g. "wifi".
    public var group: String { String(name.split(separator: ".")[0]) }
    /// The Python method, e.g. "set_guest_enabled".
    public var method: String { String(name.split(separator: ".")[1]) }

    /// Whether it changes something on the router.
    public var changesSomething: Bool { action != .read }

    /// The question to ask before running it with these arguments (Python's names), or nil if it runs straight away.
    public func question(for arguments: [String: JSONValue]) -> String? {
        guard let question, let askWhen else { return nil }
        let value = { (name: String) -> JSONValue in
            arguments[name] ?? self.parameters.first { $0.name == name }?.defaultValue ?? .null
        }
        switch askWhen {
        case .always:
            return question
        case .whenArgument(let name, let expected):
            return value(name).isTruthy == expected ? question : nil
        case .rule(.onWithOffPeriods):
            return value("enable").isTruthy && value("off_periods").isTruthy ? question : nil
        }
    }
}

/// The router functions in the app: 05's Everyday, Advanced and Internal ones, not the left-out ones. The list is in
/// `Generated/FunctionCatalog.swift`.
public enum FunctionCatalog {
    private static let byName = Dictionary(uniqueKeysWithValues: functions.map { ($0.name, $0) })

    public static func function(named name: String) -> CatalogFunction? {
        byName[name]
    }
}
