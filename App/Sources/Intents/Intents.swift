import AppIntents
import Foundation

// The actions in Shortcuts (06 › Actions). Each passes its parameters to `Actions`, which does the work.

extension AppIntent {
    /// The app's question before a change (06 › Asking first), with its button, e.g. "Turn off".
    @MainActor
    func ask(_ question: ActionQuestion) async throws {
        try await requestConfirmation(
            actionName: .custom(
                acceptLabel: .verbatim(question.confirm), acceptAlternatives: [], denyLabel: "Cancel",
                denyAlternatives: [], destructive: true),
            dialog: IntentDialog(.verbatim(question.dialog)))
    }
}

// MARK: - Internet

struct CheckInternetIntent: AppIntent {
    static let title: LocalizedStringResource = "Check internet"
    static let description = IntentDescription(
        "Whether your internet works, how your router is connected, and how much it's using now.")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Check internet") { \.$router }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<InternetStatus> & ProvidesDialog {
        let (status, sentence) = try await Actions(host: app) { try await ask($0) }.checkInternet(
            on: router?.id)
        return .result(value: status, dialog: IntentDialog(sentence))
    }
}

// MARK: - Devices

struct GetDevicesIntent: AppIntent {
    static let title: LocalizedStringResource = "Get devices"
    static let description = IntentDescription(
        "The devices on your router's list now: all of them, or those on Wi-Fi, wired or on the guest Wi-Fi.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Which devices", default: .all) var filter: DeviceFilter
    @Parameter(title: "Connected only", default: true) var connectedOnly: Bool
    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Get devices: \(\.$filter)") {
            \.$connectedOnly
            \.$router
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[DeviceEntity]> & ProvidesDialog {
        let (devices, sentence) = try await Actions(host: app) { try await ask($0) }.devices(
            filter, connectedOnly: connectedOnly, on: router?.id)
        return .result(value: devices, dialog: IntentDialog(sentence))
    }
}

struct IsDeviceConnectedIntent: AppIntent {
    static let title: LocalizedStringResource = "Is device connected"
    static let description = IntentDescription("Whether a device is connected to your router now, and how.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Device") var device: DeviceEntity
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Is \(\.$device) connected")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let (connected, sentence) = try await Actions(host: app) { try await ask($0) }.isConnected(device)
        return .result(value: connected, dialog: IntentDialog(sentence))
    }
}

struct BlockInternetIntent: AppIntent {
    static let title: LocalizedStringResource = "Block internet"
    static let description = IntentDescription(
        "Like the switch on the device's screen: a device without a schedule can't use the internet until you allow it again; one with a schedule follows it again. For every night, a schedule in the app works better: your router keeps it, even while this iPhone is away."
    )
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Device") var device: DeviceEntity
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Block internet for \(\.$device)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let sentence = try await Actions(host: app) { try await ask($0) }.block(device)
        return .result(dialog: IntentDialog(sentence))
    }
}

struct AllowInternetIntent: AppIntent {
    static let title: LocalizedStringResource = "Allow internet"
    static let description = IntentDescription(
        "Turns the device's schedule and daily time limit off, and keeps them for when you block it again.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Device") var device: DeviceEntity
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Allow internet for \(\.$device)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let sentence = try await Actions(host: app) { try await ask($0) }.allow(device)
        return .result(dialog: IntentDialog(sentence))
    }
}

struct ChangeScheduleIntent: AppIntent {
    static let title: LocalizedStringResource = "Change schedule for now"
    static let description = IntentDescription(
        "Allows or blocks a device with a schedule until the schedule next changes, or follows the schedule again.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Device") var device: DeviceEntity
    @Parameter(title: "Schedule for now", default: .follow) var choice: ScheduleChoice
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("For \(\.$device): \(\.$choice)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let sentence = try await Actions(host: app) { try await ask($0) }.changeSchedule(device, to: choice)
        return .result(dialog: IntentDialog(sentence))
    }
}

struct WakeDeviceIntent: AppIntent {
    static let title: LocalizedStringResource = "Wake device"
    static let description = IntentDescription("Wake up works for devices that have Wake-on-LAN turned on.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Device") var device: DeviceEntity
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Wake \(\.$device)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let sentence = try await Actions(host: app) { try await ask($0) }.wake(device)
        return .result(dialog: IntentDialog(sentence))
    }
}

/// Opens the app, the only action that does (06 › Where the code goes).
struct OpenDeviceIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open device"
    static let description = IntentDescription("Opens the device's screen in the app.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Device") var target: DeviceEntity
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await app.open(EntityID(serialNumber: target.serialNumber, key: target.macAddress))
        return .result()
    }
}

// MARK: - Wi-Fi

struct SetGuestWiFiIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn guest Wi-Fi on or off"
    static let description = IntentDescription(
        "Turns the guest Wi-Fi on for a while, or off. It can only be on while Wi-Fi is on.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "On", default: true, displayName: Bool.IntentDisplayName(true: "on", false: "off"))
    var on: Bool
    @Parameter(title: "For how long", default: .fourHours) var duration: GuestDuration
    @Parameter(
        title: "Ask first",
        description:
            "Asks first, as the app does, when this cuts devices off. Turn it off for an automation that runs on its own.",
        default: true)
    var askFirst: Bool
    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        When(\.$on, .equalTo, true) {
            Summary("Turn \(\.$on) the guest Wi-Fi \(\.$duration)") { \.$router }
        } otherwise: {
            Summary("Turn \(\.$on) the guest Wi-Fi") {
                \.$askFirst
                \.$router
            }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let sentence = try await Actions(host: app) { try await ask($0) }.setGuestWiFi(
            on, for: duration, askFirst: askFirst, on: router?.id)
        return .result(dialog: IntentDialog(sentence))
    }
}

struct GetGuestWiFiIntent: AppIntent {
    static let title: LocalizedStringResource = "Get guest Wi-Fi"
    static let description = IntentDescription(
        "Whether the guest Wi-Fi is on, when it turns off, its name and the devices on it.")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Get guest Wi-Fi") { \.$router }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<GuestWiFiStatus> & ProvidesDialog {
        let (status, sentence) = try await Actions(host: app) { try await ask($0) }.guestWiFi(on: router?.id)
        return .result(value: status, dialog: IntentDialog(sentence))
    }
}

struct ShareWiFiIntent: AppIntent {
    static let title: LocalizedStringResource = "Share Wi-Fi"
    static let description = IntentDescription(
        "Shows the QR code that joins the Wi-Fi, with its name and password, and gives it as an image. By default the guest Wi-Fi while it's on, otherwise your home network."
    )
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresLocalDeviceAuthentication

    @Parameter(title: "Network") var network: WiFiNetworkChoice?
    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Share Wi-Fi") {
            \.$network
            \.$router
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ShowsSnippetView {
        let shared = try await Actions(host: app) { try await ask($0) }.sharedNetwork(network, on: router?.id)
        let image = ShareWiFiView.render(shared) ?? QRCode.image(for: shared.qrText)
        let name = shared.ssid.replacingOccurrences(of: "/", with: "-")
        let file = IntentFile(data: image?.pngData() ?? Data(), filename: "\(name).png", type: .png)
        return .result(value: file, view: WiFiCard(network: shared).padding())
    }
}

struct GetWiFiPasswordIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Wi-Fi password"
    static let description = IntentDescription("The password of your home network or of the guest Wi-Fi.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresLocalDeviceAuthentication

    @Parameter(title: "Network", default: .home) var network: WiFiNetworkChoice
    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Get the password of \(\.$network)") { \.$router }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let shared = try await Actions(host: app) { try await ask($0) }.sharedNetwork(network, on: router?.id)
        return .result(value: shared.password ?? "")
    }
}

struct SetWiFiIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn Wi-Fi on or off"
    static let description = IntentDescription(
        "Turns every Wi-Fi network on or off, the guest Wi-Fi's too. For every night, the Wi-Fi schedule in the app works better: your router keeps it, even while this iPhone is away."
    )
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "On", default: true, displayName: Bool.IntentDisplayName(true: "on", false: "off"))
    var on: Bool
    @Parameter(
        title: "Ask first",
        description:
            "Asks first, as the app does, when this cuts devices off. Turn it off for an automation that runs on its own.",
        default: true)
    var askFirst: Bool
    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Turn \(\.$on) Wi-Fi") {
            \.$askFirst
            \.$router
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await Actions(host: app) { try await ask($0) }.setWiFi(on, askFirst: askFirst, on: router?.id)
        return .result()
    }
}

// MARK: - Router

struct SetRouterLightsIntent: AppIntent {
    static let title: LocalizedStringResource = "Set router lights"
    static let description = IntentDescription(
        "Dims the router's lights, or turns them off: below 30 percent, they're off.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Light", default: .both) var light: RouterLight
    @Parameter(title: "Brightness", default: 100, inclusiveRange: (0, 100)) var brightness: Int
    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$light) to \(\.$brightness) percent") { \.$router }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await Actions(host: app) { try await ask($0) }.setLights(
            light, brightness: brightness, on: router?.id)
        return .result()
    }
}

struct SetVPNClientIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn VPN device on or off"
    static let description = IntentDescription("Whether a VPN device can connect to your router.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "VPN device") var client: VPNClientEntity
    @Parameter(title: "On", default: true, displayName: Bool.IntentDisplayName(true: "on", false: "off"))
    var on: Bool
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Turn \(\.$on) VPN device \(\.$client)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await Actions(host: app) { try await ask($0) }.setVPNClient(client, on: on)
        return .result()
    }
}

struct RestartRouterIntent: AppIntent {
    static let title: LocalizedStringResource = "Restart router"
    static let description = IntentDescription(
        "Restarts your router. Internet and Wi-Fi are down for a few minutes.")
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(
        title: "Ask first",
        description:
            "Asks first, as the app does, when this cuts devices off. Turn it off for an automation that runs on its own.",
        default: true)
    var askFirst: Bool
    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Restart router") {
            \.$askFirst
            \.$router
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let sentence = try await Actions(host: app) { try await ask($0) }.restart(
            askFirst: askFirst, on: router?.id)
        return .result(dialog: IntentDialog(sentence))
    }
}

// MARK: - Advanced

struct SetPortForwardingIntent: AppIntent {
    static let title: LocalizedStringResource = "Turn port forwarding on or off"
    static let description = IntentDescription(
        "Turns a port forwarding rule on or off, and keeps the rest of it. Works only while Advanced mode is on in the app."
    )
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Rule") var rule: PortForwardEntity
    @Parameter(title: "On", default: true, displayName: Bool.IntentDisplayName(true: "on", false: "off"))
    var on: Bool
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Turn \(\.$on) port forwarding rule \(\.$rule)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await Actions(host: app) { try await ask($0) }.setPortForwarding(rule, on: on)
        return .result()
    }
}

struct SetDNSServersIntent: AppIntent {
    static let title: LocalizedStringResource = "Set DNS servers for devices"
    static let description = IntentDescription(
        "The DNS servers your router gives devices, e.g. a Pi-hole: up to 2 IPv4 addresses. Leave them empty to use the router again, as at first. Works only while Advanced mode is on in the app."
    )
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "First server") var first: String?
    @Parameter(title: "Second server") var second: String?
    @Parameter(title: "Router") var router: RouterEntity?
    @Dependency private var app: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Set DNS servers for devices to \(\.$first)") {
            \.$second
            \.$router
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let sentence = try await Actions(host: app) { try await ask($0) }.setDNSServers(
            [first, second].compactMap(\.self), on: router?.id)
        return .result(dialog: IntentDialog(sentence))
    }
}
