import Foundation
import InternetBoxKit
import LiveMetrics
import UIKit

/// The report for Netzli's developers (01 › *Reporting a problem*, 02 › Problem reports): which iPhone, router and
/// version of Netzli, and what went wrong lately. Every value in it is of a known kind, e.g. a version, a number, an
/// enum's case or a function's name, never text the router or a person wrote. In English, whatever the app's language,
/// for the people who read it on GitHub.
struct ProblemReport: Equatable, Sendable {
    struct Netzli: Equatable, Sendable {
        var version: String
        var build: String
        /// In English, e.g. "German".
        var language: String
        var advancedMode: Bool
        var livePace: LivePace
        var routers: Int
        var isDemo: Bool
    }

    struct Phone: Equatable, Sendable {
        /// e.g. "iPhone15,2"; a Mac's, e.g. "Mac15,7".
        var model: String
        /// e.g. "iOS 27.2"; on a Mac, "macOS 26.7.5".
        var system: String
        var connection: PhoneConnection?
        var localNetwork: LocalNetworkAccess?
        /// The iPad app on a Mac with Apple silicon.
        var isMac = false
    }

    struct Router: Equatable, Sendable {
        /// How Netzli reaches it, as a kind, not the address.
        enum Reach: String, Sendable {
            case name = "by its name"
            case privateAddress = "at a private address"
            case linkLocalAddress = "at a link-local address"
            case publicAddress = "at a public address"
            case hostName = "at another host name"
            case demo = "in the demo"

            init(_ address: RouterAddress, isDemo: Bool) {
                if isDemo {
                    self = .demo
                } else if address.host.lowercased() == RouterAddress.routerName {
                    self = .name
                } else {
                    self = ReportValue.addressKind(address.host) ?? .hostName
                }
            }
        }

        /// `ProductClass`, e.g. "IB5-P-00".
        var model: String?
        var firmware: String?
        var hardware: String?
        var reach: Reach
        var isPlainHTTP = false
        var hasOwnPort = false
        /// A certificate the user chose to trust (02 › TLS).
        var isPinned = false
        /// In English, e.g. "not at home".
        var state: String
    }

    /// The alerts (06 › Alerts), when one is on: which, whether iOS lets Netzli check in the background, and how often
    /// it did.
    struct Alerts: Equatable, Sendable {
        var kinds: [AlertKind]
        var refresh: BackgroundRefresh.Status
        var checks: [BackgroundRefresh.Check]
    }

    var netzli: Netzli
    var phone: Phone
    var router: Router?
    var capabilities: Capabilities?
    /// The newest first.
    var problems: [Problem]
    /// The newest first.
    var crashes: [Crash]
    var now: Date
    var alerts: Alerts?

    /// At most this many problems, the newest.
    static let problemsShown = 20
    /// GitHub refuses longer addresses.
    static let longestAddress = 8000
    static let issues = "https://github.com/oregonpillow/netzli/issues/new"

    /// Whether Netzli has been tested on this model (00 › Supported routers); nil without a router.
    var isTestedModel: Bool? {
        guard let router, router.reach != .demo else { return nil }
        return RouterModelName.isTested(router.model)
    }

    // MARK: - The text

    var text: String { text(keeping: Self.problemsShown) }

    /// The report, with the newest `kept` problems.
    func text(keeping kept: Int) -> String {
        var lines = ["Netzli report", netzliLine]
        if let alerts { lines.append(alertsLine(alerts)) }
        lines += [phoneLine, routerLine]
        if let capabilities {
            lines += capabilityLines(capabilities)
        }
        lines += problemLines(keeping: kept)
        lines += crashLines
        return lines.joined(separator: "\n")
    }

    private var netzliLine: String {
        var parts = [
            "\(netzli.version) (\(netzli.build))", netzli.language,
            "Advanced mode " + (netzli.advancedMode ? "on" : "off"),
            "Live updates " + netzli.livePace.rawValue.capitalized,
            netzli.routers == 1 ? "1 router" : "\(netzli.routers) routers",
        ]
        if netzli.isDemo { parts.append("demo") }
        return "Netzli: " + parts.joined(separator: ", ")
    }

    /// e.g. "Alerts: newDevice, restarted; background refresh on; 12 checks in the last 7 days, 5 reached the router,
    /// last: 2 h ago".
    private func alertsLine(_ alerts: Alerts) -> String {
        let checks = alerts.checks.filter { now.timeIntervalSince($0.date) < BackgroundRefresh.checksKept }
        var parts = [
            alerts.kinds.map(\.rawValue).joined(separator: ", "), "background refresh \(alerts.refresh.rawValue)",
        ]
        if let last = checks.last {
            let count = checks.count == 1 ? "1 check" : "\(checks.count) checks"
            let reached = checks.filter(\.reached).count
            parts.append(
                "\(count) in the last 7 days, \(reached) reached the router, last: \(Self.ago(last.date, now: now))")
        } else {
            parts.append("no checks in the last 7 days")
        }
        return "Alerts: " + parts.joined(separator: "; ")
    }

    private var phoneLine: String {
        var parts = [phone.model, phone.system]
        if let connection = phone.connection { parts.append(connection.rawValue) }
        switch phone.localNetwork {
        case .allowed: parts.append("local network allowed")
        case .denied: parts.append("local network not allowed")
        case .unknown, nil: break
        }
        let device = phone.isMac ? "Mac (iPad app)" : phone.model.hasPrefix("iPad") ? "iPad" : "iPhone"
        return "\(device): " + parts.joined(separator: ", ")
    }

    private var routerLine: String {
        guard let router else { return "Router: none yet" }
        var parts = [router.model ?? "model not known"]
        if let firmware = router.firmware { parts.append("firmware \(firmware)") }
        if let hardware = router.hardware { parts.append("hardware \(hardware)") }
        parts.append(router.reach.rawValue)
        if router.reach != .demo {
            parts.append(router.isPlainHTTP ? "plain HTTP" : "HTTPS")
            if router.hasOwnPort { parts.append("its own port") }
            if router.isPinned { parts.append("a certificate the user trusts") }
        }
        if router.state != "demo" { parts.append(router.state) }
        return "Router: " + parts.joined(separator: ", ")
    }

    private func capabilityLines(_ capabilities: Capabilities) -> [String] {
        let line = capabilities.line
        let details = [line.linkType, line.activeWANInterface].compactMap { $0.flatMap(ReportValue.token) }
        let internet =
            "Internet: " + line.kind.rawValue + (details.isEmpty ? "" : " (\(details.joined(separator: ", ")))")

        var bands = capabilities.networkBands
        if capabilities.hasSixGHz, !bands.contains(.sixGHz) { bands.append(.sixGHz) }
        let guestBands = capabilities.accessPoints.filter(\.isGuest).compactMap(\.band)
        var has: [String] = []
        has.append(bands.isEmpty ? "no Wi-Fi" : Self.list(Self.ordered(bands)) + " GHz")
        has.append(
            guestBands.isEmpty ? "no guest Wi-Fi" : "guest Wi-Fi on " + Self.list(Self.ordered(guestBands)) + " GHz")
        let ports = capabilities.ethernetPorts.count
        has.append(ports == 1 ? "1 Ethernet port" : "\(ports) Ethernet ports")
        has.append(capabilities.hasWireGuard ? "WireGuard" : "no WireGuard")
        let wlanBoxes =
            switch capabilities.wlanBoxes {
            case 0: "no WLAN-Box"
            case 1: "1 WLAN-Box"
            case let count: "\(count) WLAN-Boxes"
            }
        has.append(wlanBoxes)
        let missing = capabilities.missingFunctions.filter { FunctionCatalog.function(named: $0) != nil }.sorted()
        return [
            internet, "Has: " + has.joined(separator: "; "),
            "Doesn't have: " + (missing.isEmpty ? "nothing missing" : missing.joined(separator: ", ")),
        ]
    }

    private func problemLines(keeping kept: Int) -> [String] {
        let shown = problems.prefix(min(kept, Self.problemsShown))
        guard !shown.isEmpty else {
            return problems.isEmpty
                ? ["Went wrong: nothing in the last 7 days"] : ["Went wrong: \(Self.left(problems.count))"]
        }
        var lines = ["Went wrong:"]
        for problem in shown {
            var when = Self.ago(problem.last, now: now)
            if problem.count > 1 { when += ", \(problem.count) times" }
            var what = problem.area.rawValue
            if let function = problem.function { what += " \(function)" }
            var kind = [problem.kind.rawValue]
            if let status = problem.httpStatus { kind.append("HTTP \(status)") }
            if !problem.codes.isEmpty {
                kind.append(
                    (problem.codes.count == 1 ? "router error " : "router errors ")
                        + problem.codes.map(String.init).joined(separator: ", "))
            }
            if let code = problem.errorCode { kind.append("error \(code)") }
            lines.append("- \(when): \(what): \(kind.joined(separator: ", "))")
        }
        if problems.count > shown.count { lines.append("- and \(Self.left(problems.count - shown.count))") }
        return lines
    }

    private var crashLines: [String] {
        guard let crash = crashes.first else { return [] }
        var kind = [crash.exception, crash.signal.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        if kind.isEmpty { kind = "a crash" }
        var lines = ["Crashed: \(Self.ago(crash.date, now: now)), build \(crash.build ?? "?"): \(kind)"]
        lines += crash.frames.map { "  \($0.binary) +0x" + String($0.offset, radix: 16) }
        if crashes.count > 1 {
            lines.append(
                crashes.count == 2
                    ? "  and 1 more crash this week" : "  and \(crashes.count - 1) more crashes this week")
        }
        return lines
    }

    private static func left(_ count: Int) -> String {
        count == 1 ? "1 older problem, left out to fit" : "\(count) older problems, left out to fit"
    }

    /// "2.4, 5 and 6"
    private static func list(_ bands: [WiFiBand]) -> String {
        let numbers = bands.map { $0.rawValue.replacingOccurrences(of: "GHz", with: "") }
        guard numbers.count > 1 else { return numbers.first ?? "" }
        return numbers.dropLast().joined(separator: ", ") + " and " + numbers.last!
    }

    private static func ordered(_ bands: [WiFiBand]) -> [WiFiBand] {
        WiFiBand.allCases.filter(bands.contains)
    }

    /// "just now", "2 min ago", "3 h ago", "yesterday", "4 days ago".
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(seconds / 60)) min ago"
        case ..<(24 * 3600): return "\(Int(seconds / 3600)) h ago"
        case ..<(48 * 3600): return "yesterday"
        default: return "\(Int(seconds / (24 * 3600))) days ago"
        }
    }

    // MARK: - GitHub

    /// GitHub's form for a problem, or for a router Netzli hasn't been tested on, with the report filled in: as many
    /// problems as fit in the address, the oldest left out first.
    func issueURL(howItGoes: Bool = false) -> URL {
        var parameters = [("template", howItGoes ? "router.yml" : "bug.yml")]
        if howItGoes, let model = router?.model {
            parameters.append(("title", "Netzli on \(RouterModelName.display(model) ?? model) (\(model))"))
        }
        var kept = Self.problemsShown
        while true {
            let address = Self.address(parameters + [("report", text(keeping: kept))])
            if address.count <= Self.longestAddress || kept == 0 { return URL(string: address)! }
            kept -= 1
        }
    }

    /// GitHub's form for ideas, without a report.
    static var ideaURL: URL { URL(string: address([("template", "idea.yml")]))! }

    private static func address(_ parameters: [(String, String)]) -> String {
        // Only letters, digits and -._~ as they are: "+" would be a space, "&" would end the value.
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        let query = parameters.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }
        return issues + "?" + query.joined(separator: "&")
    }
}

/// Values from the router or the system that go into a report (02 › Problem reports).
enum ReportValue {
    static let longest = 32
    private static let tokenCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.,_+-")

    /// The value as it is if it's a token, e.g. a version, a model or a binary's name: letters, digits and `.,_+-`, at
    /// most 32 characters. Nil for anything else, which could be text.
    static func token(_ text: String) -> String? {
        guard !text.isEmpty, text.count <= longest, text.unicodeScalars.allSatisfy(tokenCharacters.contains) else {
            return nil
        }
        return text
    }

    /// What kind of address a host is: private, link-local or public; nil for a host name.
    static func addressKind(_ host: String) -> ProblemReport.Router.Reach? {
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            let bytes = withUnsafeBytes(of: &v4) { Array($0) }
            let (a, b) = (bytes[0], bytes[1])
            if a == 169 && b == 254 { return .linkLocalAddress }
            let isPrivate =
                a == 10 || a == 127 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
                || (a == 100 && (64...127).contains(b))
            return isPrivate ? .privateAddress : .publicAddress
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            if bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80 { return .linkLocalAddress }
            if bytes[0] & 0xFE == 0xFC || bytes.dropLast().allSatisfy({ $0 == 0 }) { return .privateAddress }
            return .publicAddress
        }
        return nil
    }

    /// The model's identifier, e.g. "iPhone15,2"; in the simulator, the simulated model's. As the iPad app on a Mac,
    /// the Mac's, e.g. "Mac15,7": `uname` names an iPad there.
    static var phoneModel: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return (token(simulated) ?? "?") + " (simulator)"
        }
        if ProcessInfo.processInfo.isiOSAppOnMac {
            var size = 0
            sysctlbyname("hw.model", nil, &size, nil, 0)
            var model = [UInt8](repeating: 0, count: size)
            guard size > 0, sysctlbyname("hw.model", &model, &size, nil, 0) == 0 else { return "Mac" }
            return token(String(decoding: model.prefix { $0 != 0 }, as: UTF8.self)) ?? "Mac"
        }
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return token(machine) ?? "?"
    }

    /// The system and its version, e.g. "iOS 27.2". As the iPad app on a Mac, macOS's, e.g. "macOS 26.7.5", from
    /// `ProcessInfo`'s "Version 26.7.5 (Build 25G450)": `UIDevice` says iPadOS there.
    @MainActor static var phoneSystem: String {
        guard ProcessInfo.processInfo.isiOSAppOnMac else {
            return [UIDevice.current.systemName, UIDevice.current.systemVersion].compactMap(token)
                .joined(separator: " ")
        }
        let words = ProcessInfo.processInfo.operatingSystemVersionString.split(separator: " ")
        return (["macOS"] + words.dropFirst().prefix(1).compactMap { token(String($0)) }).joined(separator: " ")
    }

    /// The app's language, in English, e.g. "German".
    static func language(_ code: String?) -> String {
        let code = code ?? "en"
        return Locale(identifier: "en").localizedString(forLanguageCode: code).flatMap(token) ?? code
    }
}

extension ProblemReport {
    /// The report as it stands now: the app's settings, the router on show, and what went wrong with it (or, without
    /// one, while finding a router).
    @MainActor
    static func current(_ app: AppModel, localNetwork: LocalNetworkAccess? = nil, now: Date = .now) -> ProblemReport {
        let info = Bundle.main.infoDictionary
        let netzli = Netzli(
            version: (info?["CFBundleShortVersionString"] as? String).flatMap(ReportValue.token) ?? "?",
            build: (info?["CFBundleVersion"] as? String).flatMap(ReportValue.token) ?? "?",
            language: ReportValue.language(Bundle.main.preferredLocalizations.first),
            advancedMode: app.advancedMode, livePace: app.livePace, routers: app.profiles.count, isDemo: app.isDemo)
        let router = app.router
        let reach = router.map { Router.Reach($0.link.address, isDemo: $0.isDemo) }
        let isLocal = reach == .name || reach == .privateAddress || reach == .linkLocalAddress
        let phone = Phone(
            model: ReportValue.phoneModel, system: ReportValue.phoneSystem, connection: app.phoneConnection,
            localNetwork: localNetwork ?? app.localNetwork
                ?? (router?.state == .connected && isLocal ? .allowed : nil),
            isMac: ProcessInfo.processInfo.isiOSAppOnMac)
        let problems = router?.problems ?? app.problems
        return ProblemReport(
            netzli: netzli, phone: phone,
            router: router.map { router in
                let device = router.info.value
                return Router(
                    model: (device?.productClass ?? router.capabilities?.model ?? router.profile.model)
                        .flatMap(ReportValue.token),
                    firmware: (device?.softwareVersion ?? router.capabilities?.firmware ?? router.profile.firmware)
                        .flatMap(ReportValue.token),
                    hardware: device?.hardwareVersion.flatMap(ReportValue.token),
                    reach: reach ?? .hostName, isPlainHTTP: router.link.address.isPlainHTTP,
                    hasOwnPort: router.link.address.port != nil, isPinned: router.profile.pin != nil,
                    state: router.state.reportName)
            },
            capabilities: router?.capabilities, problems: problems.recent(now: now),
            crashes: app.crashes.recent(now: now), now: now,
            alerts: app.alerts.isEmpty
                ? nil
                : Alerts(
                    kinds: AlertKind.allCases.filter(app.alerts.contains), refresh: .current,
                    checks: app.backgroundChecks))
    }
}
