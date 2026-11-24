import Foundation
import InternetBoxKit

// ibox-probe: calls an Internet Box from a Mac on its network, the way the app does (02 › Testing). For checking things
// on a router quickly, for the open questions in 08, and for recording answers.

let usage = """
    Usage:
      ibox-probe info [--host HOST]
          The router's model, firmware and serial number, and its certificate. Needs no password.
      ibox-probe call GROUP.FUNCTION [--arg NAME=VALUE]... [--host HOST] [--record FILE] [--without-password]
          Calls a function of the app and prints its answer, with secrets hidden. VALUE is JSON if it reads as JSON,
          otherwise text, e.g. --arg port=3 --arg flag='eth && lan'. --record saves the router's answers as a fixture
          file (07 › P0.5), with personal data replaced. --without-password sends the function's requests without
          logging in. Functions that change something also need --allow-writes; agents never use it.
      ibox-probe capabilities [--host HOST]
          What the router can do, as the app probes it after login (02 › Capabilities).
      ibox-probe functions
          The functions it can call.
      ibox-probe discover [--interface NAME]
          Looks for the router the way the app does (02 › Discovery), from the network of an interface: by default
          the first of en0, en1, … with an IPv4 address.
      ibox-probe sessions [--host HOST] [--count N]
          Logs in N times (default 20) without logging out, and checks after each login which sessions still work.
          Then logs out of the last one only, checks the others, and logs out of all of them (08 › H1).
      ibox-probe wrong-password [--host HOST]
          Logs in once with a wrong password and prints the router's answer (08 › H2). Run it once only.
      ibox-probe events [--host HOST] [--seconds N] [--subscribe JSON]... [--idle SECONDS] [--raw]
          Opens an event channel and prints its events as they come, for N seconds (default 60), with how long each
          poll waited (03 › Event channels, 08 › H6 and H7). By default it subscribes to the router's health, sysinfo
          and cpu; --subscribe replaces them, e.g. '{"service": "Devices.Device", "event": "wifi_device_updated"}'.
          --idle stops polling for that long after the first answer, to see whether the channel stays open. --raw
          prints each event's JSON, with secrets hidden.

    Environment: IB_PASSWORD; IB_HOSTNAME (default https://internetbox.swisscom.ch); IB_USERNAME (default admin).
    """

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// The command line, read by hand: a command, then options and their values.
struct CommandLineArguments {
    var command: String?
    var positional: [String] = []
    var options: [String: [String]] = [:]
    var flags: Set<String> = []

    static let flagNames: Set<String> = ["--allow-writes", "--without-password", "--help", "--raw"]

    init(_ arguments: [String]) throws {
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            if Self.flagNames.contains(argument) {
                flags.insert(argument)
            } else if argument.hasPrefix("--") {
                guard let value = rest.popFirst() else { throw Failure("\(argument) needs a value.") }
                options[argument, default: []].append(value)
            } else if command == nil {
                command = argument
            } else {
                positional.append(argument)
            }
        }
    }

    func option(_ name: String) -> String? { options[name]?.last }
}

let environment = ProcessInfo.processInfo.environment

func routerAddress(_ arguments: CommandLineArguments) throws -> RouterAddress {
    try RouterAddress(arguments.option("--host") ?? environment["IB_HOSTNAME"] ?? RouterAddress.standard.url)
}

func connection(
    _ arguments: CommandLineArguments, password: String?, applicationName: String? = nil, renewsSession: Bool = true
) throws -> HTTPRouterConnection {
    HTTPRouterConnection(
        address: try routerAddress(arguments), username: environment["IB_USERNAME"] ?? "admin", password: password,
        applicationName: applicationName ?? HTTPRouterConnection.defaultApplicationName, renewsSession: renewsSession)
}

func password() throws -> String {
    guard let password = environment["IB_PASSWORD"], !password.isEmpty else {
        throw Failure("Set IB_PASSWORD to the router's password.")
    }
    return password
}

/// A value from the command line: JSON if it reads as JSON, otherwise text.
func argumentValue(_ text: String) -> JSONValue {
    (try? JSONValue(json: text)) ?? .string(text)
}

func printJSON(_ value: JSONValue) {
    print(Secrets.hide(value).jsonString(pretty: true))
}

func explain(_ error: any Error) -> String {
    if case RouterError.certificate = error { return "\(error)" }
    return (error as? RouterError)?.description ?? "\(error)"
}

// MARK: - info

func info(_ arguments: CommandLineArguments) async throws {
    let connection = try connection(arguments, password: nil)
    do {
        let info = DeviceInfo(json: try await InternetBox(connection: connection).devices.info().body)
        print("Address:       \(connection.address.url)")
        print(
            "Model:         \(info.modelName ?? "?") (\(info.manufacturer ?? "?"), hardware \(info.hardwareVersion ?? "?"))"
        )
        print("Firmware:      \(info.softwareVersion ?? "?")")
        print("Serial number: \(info.serialNumber ?? "?")")
        if let certificate = connection.certificate {
            print("Certificate:   \(certificate.subject ?? "?"), issued by \(certificate.issuer ?? "?")")
            print("               \(certificate.reason)")
        }
        guard info.isInternetBox else { throw Failure("That doesn't look like an Internet Box's answer.") }
    } catch RouterError.certificate {
        if let details = await connection.lastCertificateFailure {
            throw Failure("The certificate can't be checked: \(details.summary)")
        }
        throw Failure("The certificate can't be checked.")
    }
}

// MARK: - call

/// Sends every call without logging in, for checking which functions answer without the password (08 › H3).
struct WithoutLogin: RouterConnection {
    let base: any RouterConnection

    func call(_ call: RouterCall) async throws -> RouterAnswer {
        try await base.call(call.withoutLogin())
    }

    func download(path: String) async throws -> Data {
        throw Failure("Files need a login.")
    }

    func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        throw Failure("Files need a login.")
    }
}

func call(_ arguments: CommandLineArguments) async throws {
    guard let name = arguments.positional.first else {
        throw Failure("Which function? E.g. ibox-probe call nmc.status")
    }
    guard let function = FunctionCatalog.function(named: name) else {
        throw Failure("\(name) isn't a function of the app (05). ibox-probe functions lists them.")
    }
    guard FunctionRegistry.functions[name] != nil else {
        throw Failure("\(name) isn't ported yet. ibox-probe functions lists those that are.")
    }
    if function.secretResult {
        throw Failure("\(name)'s answer is a secret, e.g. a backup: ibox-probe doesn't show it.")
    }
    var values: [String: JSONValue] = [:]
    for argument in arguments.options["--arg"] ?? [] {
        guard let equals = argument.firstIndex(of: "=") else {
            throw Failure("Write arguments as NAME=VALUE: \(argument)")
        }
        values[String(argument[..<equals])] = argumentValue(String(argument[argument.index(after: equals)...]))
    }
    if function.changesSomething {
        guard arguments.flags.contains("--allow-writes") else {
            throw Failure("\(name) changes something on the router. That needs --allow-writes, which agents never use.")
        }
        if let question = function.question(for: values) {
            print("\(question) [y/N] ", terminator: "")
            guard readLine()?.lowercased() == "y" else { throw Failure("Nothing changed.") }
        }
    }

    let withoutPassword = arguments.flags.contains("--without-password")
    let http = try connection(arguments, password: withoutPassword ? nil : try password())
    let recording = RecordingConnection(withoutPassword ? WithoutLogin(base: http) : http)
    var failure: (any Error)?
    do {
        let result = try await FunctionRegistry.call(name, arguments: values, on: InternetBox(connection: recording))
        printJSON(result)
    } catch {
        failure = error
    }
    await http.logout()

    if let file = arguments.option("--record") {
        let info = DeviceInfo(json: try await InternetBox(connection: http).devices.info().body)
        let fixture = Fixture(
            model: info.modelName ?? "unknown", firmware: info.softwareVersion ?? "",
            date: Date.now.formatted(.iso8601.year().month().day()),
            entries: Fixture.entries(from: await recording.entries, function: name, arguments: values)
        ).anonymized()
        try fixture.json.jsonData(pretty: true).write(to: URL(filePath: file))
        print(
            "Recorded \(fixture.entries.count) answers in \(file), with personal data replaced. Check it before sharing."
        )
    }
    if let failure { throw failure }
}

// MARK: - capabilities

func capabilities(_ arguments: CommandLineArguments) async throws {
    let http = try connection(arguments, password: try password())
    do {
        let found = try await Capabilities.probe(InternetBox(connection: http))
        await http.logout()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        print(String(decoding: try encoder.encode(found), as: UTF8.self))
    } catch {
        await http.logout()
        throw error
    }
}

// MARK: - functions

func functions() {
    for function in FunctionCatalog.functions where FunctionRegistry.functions[function.name] != nil {
        let parameters = function.parameters.map { parameter in
            parameter.name + (parameter.defaultValue.map { "=\($0.jsonString())" } ?? "")
        }
        let password = function.requiresPassword ? "" : ", no password"
        print("\(function.name)(\(parameters.joined(separator: ", "))): \(function.action.rawValue)\(password)")
    }
}

// MARK: - discover

func discover(_ arguments: CommandLineArguments) async {
    let interface =
        arguments.option("--interface")
        ?? (0..<32).lazy.map { "en\($0)" }.first { LocalNetwork.current(interface: $0) != nil } ?? "en0"
    let network = LocalNetwork.current(interface: interface)
    let dns = Discovery.dnsServers()
    print("This Mac: \(network.map { "\($0.address)/\($0.prefixLength) on \(interface)" } ?? "no IPv4 address")")
    print("DNS servers: \(dns.isEmpty ? "none" : dns.joined(separator: ", "))")
    let candidates = Discovery.candidates(network: network, dnsServers: dns).map(\.host)
    print("Tries \(RouterAddress.standard.host), then \(candidates.joined(separator: ", "))")
    let outcome = await Discovery.find(network: network, dnsServers: dns)
    if let found = outcome.found {
        print("Found \(found.info.modelName ?? "an Internet Box") at \(found.address.url)")
    } else {
        print("No router found.")
    }
    for details in outcome.untrusted {
        print("A certificate that can't be checked: \(details.summary)")
    }
}

// MARK: - sessions (08 › H1)

func sessions(_ arguments: CommandLineArguments) async throws {
    let password = try password()
    let count = Int(arguments.option("--count") ?? "20") ?? 20
    var open: [HTTPRouterConnection] = []

    /// Whether a session still works: a read that needs the password, without logging in again after a 401.
    func isValid(_ connection: HTTPRouterConnection) async -> Bool {
        do {
            _ = try await InternetBox(connection: connection).wireguard.appStatus()
            return true
        } catch {
            return false
        }
    }

    func states(_ sessions: some Sequence<HTTPRouterConnection>) async -> String {
        var states: [String] = []
        for (index, session) in sessions.enumerated() {
            states.append("\(index + 1) \(await isValid(session) ? "valid" : "ended")")
        }
        return states.joined(separator: ", ")
    }

    for number in 1...max(count, 1) {
        let connection = try connection(arguments, password: password, renewsSession: false)
        do {
            _ = try await InternetBox(connection: connection).wireguard.appStatus()
        } catch {
            print("Login \(number) failed: \(explain(error))")
            break
        }
        open.append(connection)
        let groups = number == 1 ? " (groups \(await connection.groups ?? "?"))" : ""
        print("After login \(number)\(groups): \(await states(open))")
    }

    if open.count >= 2 {
        print("Logging out of session \(open.count) only…")
        await open[open.count - 1].logout()
        print("The others: \(await states(open.dropLast()))")
    }
    for session in open { await session.logout() }
    print("Logged out of every session.")
}

// MARK: - wrong-password (08 › H2)

func wrongPassword(_ arguments: CommandLineArguments) async throws {
    let connection = try connection(arguments, password: nil)
    let wrong = "netzli-wrong-password-check"
    let answer = try await connection.loginAnswer(password: wrong)
    print("HTTP \(answer.status)")
    for (name, value) in answer.headers.sorted(by: { $0.key < $1.key }) {
        print("\(name): \(name.lowercased() == "set-cookie" ? "<\(value.count) characters>" : value)")
    }
    let body = String(decoding: answer.body, as: UTF8.self)
    if let json = try? JSONValue(json: body) {
        printJSON(json)
    } else {
        print(body.prefix(2000))
    }
}

// MARK: - events (08 › H6, H7)

func events(_ arguments: CommandLineArguments) async throws {
    let seconds = Double(arguments.option("--seconds") ?? "60") ?? 60
    let idle = arguments.option("--idle").flatMap(Double.init)
    let raw = arguments.flags.contains("--raw")
    var subscriptions: [JSONValue] = try (arguments.options["--subscribe"] ?? []).map { text in
        guard let json = try? JSONValue(json: text), json.objectValue != nil else {
            throw Failure("--subscribe takes a JSON object: \(text)")
        }
        return json
    }
    if subscriptions.isEmpty {
        subscriptions = [
            ["service": "Devices.Device.HGW", "event": "sysinfo", "data": ["types": "sysinfo"]],
            ["service": "Devices.Device.HGW", "event": "cpu"],
        ]
    }
    let http = try connection(arguments, password: try password())
    let events = InternetBox(connection: http).events
    let start = ContinuousClock.now
    func elapsed() -> String { (ContinuousClock.now - start).formatted(.units(fractionalPart: .show(length: 1))) }

    do {
        let opened = try await events.openChannel(events: subscriptions)
        guard let id = opened.status?["channelid"]?.intValue.flatMap({ Int(exactly: $0) }) else {
            throw Failure("No channel ID in the answer: \(opened.json.jsonString())")
        }
        print("\(elapsed()): channel \(id) open, \(opened.status?["events"]?.arrayValue?.count ?? 0) events waiting")
        var polls = 0
        while ContinuousClock.now - start < .seconds(seconds) {
            if polls == 1, let idle {
                print("\(elapsed()): not polling for \(idle) s")
                try await Task.sleep(for: .seconds(idle))
            }
            let sent = ContinuousClock.now
            let answer: RouterAnswer
            do {
                answer = try await events.poll(id: id)
            } catch {
                print("\(elapsed()): the poll failed after \(ContinuousClock.now - sent): \(explain(error))")
                break
            }
            polls += 1
            let found = answer.status?["events"]?.arrayValue ?? []
            let waited = (ContinuousClock.now - sent).formatted(.units(fractionalPart: .show(length: 1)))
            print("\(elapsed()): poll \(polls) answered after \(waited) with \(found.count) events")
            if answer.status?["channelid"] == nil || !answer.errors.isEmpty {
                print("    \(answer.json.jsonString())")
            }
            for event in found {
                let data = event["data"]
                let handler = data?["handler"]?.stringValue ?? "?"
                let reason = data?["object"]?["reason"]?.stringValue ?? "?"
                let attributes = data?["object"]?["attributes"]?.objectValue ?? [:]
                print("    \(handler) \(reason): \(attributes.keys.sorted().joined(separator: ", "))")
                if raw { print(Secrets.hide(event).jsonString()) }
            }
        }
    } catch {
        await http.logout()
        throw error
    }
    await http.logout()
}

// MARK: - Main

do {
    let arguments = try CommandLineArguments(Array(CommandLine.arguments.dropFirst()))
    switch arguments.command {
    case "info": try await info(arguments)
    case "call": try await call(arguments)
    case "capabilities": try await capabilities(arguments)
    case "functions": functions()
    case "discover": await discover(arguments)
    case "sessions": try await sessions(arguments)
    case "wrong-password": try await wrongPassword(arguments)
    case "events": try await events(arguments)
    case "help": print(usage)
    default:
        print(usage)
        if arguments.command != nil, !arguments.flags.contains("--help") { exit(2) }
    }
} catch {
    FileHandle.standardError.write(Data("ibox-probe: \(explain(error))\n".utf8))
    exit(1)
}
