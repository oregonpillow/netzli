import Foundation
import InternetBoxKit
import UserNotifications
import os

/// The alerts as notifications (06 › Alerts): what each one says, its buttons, and what tapping it or a button does.
@MainActor
final class AlertNotifications: NSObject {
    /// Where a notification leads, and which buttons it has.
    enum Kind: String, Sendable {
        case newDevice, newDevices, restarted, ipConflict, publicAddress
        /// How *Block internet* went.
        case blocked
    }

    /// A notification's buttons: *Block internet* needs an unlocked iPhone; *Show* opens the app.
    enum Button: String {
        case block, show
    }

    /// What a notification says, and what the app needs to act on it.
    struct Message: Equatable, Sendable {
        var kind: Kind
        var title: String
        /// The router's name, when more than one is saved.
        var subtitle: String?
        var body: String
        /// The router's serial number, and the device's MAC address and name or the conflict's address.
        var info: [String: String]
        /// Replaces an earlier notification about the same thing.
        var id: String
    }

    /// More new devices than this at once are one notification.
    static let separateNewDevices = 3
    private static let logger = Logger(subsystem: "netzli", category: "alerts")

    weak var app: AppModel?
    private var center: UNUserNotificationCenter { .current() }

    /// Becomes the notification center's delegate and registers the buttons. Early, at launch, so a tap that started
    /// the app is handled.
    func start(app: AppModel) {
        self.app = app
        center.delegate = self
        let block = UNNotificationAction(
            identifier: Button.block.rawValue, title: String(localized: "Block internet"),
            options: [.authenticationRequired, .destructive])
        let show = UNNotificationAction(
            identifier: Button.show.rawValue, title: String(localized: "Show"), options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Kind.newDevice.rawValue, actions: [block, show], intentIdentifiers: [])
        ])
    }

    // MARK: - Permission

    /// Whether Netzli may send notifications, asking the first time. False when they're off for Netzli in Settings.
    func allow() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            Self.logger.notice("Notifications: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Whether notifications are off for Netzli in the Settings app.
    nonisolated static func areDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    // MARK: - Sending

    /// Sends what background refresh found on `router`.
    func send(_ events: [AlertEvent], router: RouterProfile, naming: Bool, now: Date = .now) async {
        for message in Self.messages(for: events, router: router, naming: naming, now: now) {
            await add(message)
        }
    }

    /// The notifications for what background refresh found: one for each, apart from many new devices at once.
    static func messages(
        for events: [AlertEvent], router: RouterProfile, naming: Bool, now: Date = .now,
        calendar: Calendar = .current
    ) -> [Message] {
        let newDevices = events.filter { if case .newDevice = $0 { true } else { false } }
        var messages: [Message] = []
        if newDevices.count > separateNewDevices {
            messages.append(
                Message(
                    kind: .newDevices, title: String(localized: "New devices"), subtitle: nil,
                    body: String(localized: "\(newDevices.count) new devices on \(router.name)."),
                    info: ["router": router.serialNumber], id: "\(router.serialNumber)-newDevices"))
        }
        for event in events {
            if case .newDevice = event, newDevices.count > separateNewDevices { continue }
            messages.append(message(for: event, router: router, naming: naming, now: now, calendar: calendar))
        }
        return messages
    }

    /// The notification for one thing background refresh found, in 06's words.
    static func message(
        for event: AlertEvent, router: RouterProfile, naming: Bool, now: Date = .now, calendar: Calendar = .current
    ) -> Message {
        let serial = router.serialNumber
        let subtitle = naming ? router.name : nil
        switch event {
        case .newDevice(let mac, let name, let link):
            return Message(
                kind: .newDevice, title: AlertKind.newDevice.title, subtitle: nil,
                body: link.map { String(localized: "New on \(router.name): \(name), on \($0).") }
                    ?? String(localized: "New on \(router.name): \(name)."),
                info: ["router": serial, "mac": mac, "name": name], id: "\(serial)-device-\(mac)")
        case .restarted(let at, let cause, let firmware):
            return Message(
                kind: .restarted, title: AlertKind.restarted.title, subtitle: subtitle,
                body: restart(at: at, cause: cause, firmware: firmware, now: now, calendar: calendar),
                info: ["router": serial], id: "\(serial)-restarted")
        case .ipConflict(let address, let devices):
            return Message(
                kind: .ipConflict, title: AlertKind.ipConflict.title, subtitle: subtitle,
                body: devices.isEmpty
                    ? address : String(localized: "\(devices.formatted(.list(type: .and))) use \(address)."),
                info: ["router": serial, "address": address], id: "\(serial)-conflict-\(address)")
        case .publicAddressChanged(let vpnOn):
            let changed = String(localized: "Your public IP address changed.")
            let vpn = String(
                localized:
                    "VPN devices set up with the old one can't connect until they get a new configuration. DynDNS avoids this."
            )
            return Message(
                kind: .publicAddress, title: AlertKind.publicAddress.title, subtitle: subtitle,
                body: vpnOn ? "\(changed) \(vpn)" : changed, info: ["router": serial], id: "\(serial)-publicAddress")
        }
    }

    /// "Your router restarted at 03:12, after a power cut.", and the others of 06.
    private static func restart(
        at date: Date?, cause: BootRecord.Cause, firmware: String?, now: Date, calendar: Calendar
    ) -> String {
        guard let date else { return String(localized: "Your router restarted.") }
        let time = Words.dayAndTime(date, now: now, calendar: calendar)
        switch cause {
        case .firmwareUpdate:
            guard let firmware else {
                return String(localized: "Your router restarted at \(time) for a firmware update.")
            }
            return String(localized: "Your router restarted at \(time) for a firmware update, to \(firmware).")
        case .powerCut: return String(localized: "Your router restarted at \(time), after a power cut.")
        case .watchdog: return String(localized: "Your router restarted itself at \(time), after a problem.")
        case .restart: return String(localized: "Your router was restarted at \(time).")
        case .unknown: return String(localized: "Your router restarted at \(time).")
        }
    }

    /// Sends `message`, now or `after` so many seconds.
    private func add(_ message: Message, after seconds: TimeInterval? = nil) async {
        let content = UNMutableNotificationContent()
        content.title = message.title
        if let subtitle = message.subtitle { content.subtitle = subtitle }
        content.body = message.body
        content.sound = .default
        content.categoryIdentifier = message.kind.rawValue
        content.threadIdentifier = "\(message.info["router"] ?? "")-\(message.kind.rawValue)"
        content.userInfo = message.info.merging(["kind": message.kind.rawValue]) { first, _ in first }
        do {
            let trigger = seconds.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
            try await center.add(UNNotificationRequest(identifier: message.id, content: content, trigger: trigger))
        } catch {
            Self.logger.notice("Notification not sent: \(error.localizedDescription, privacy: .public)")
        }
    }

    #if DEBUG
        /// `-demoAlert <kind>`, for UI tests (07 › P7.3): the alert that background refresh would send about the demo's
        /// router, which it doesn't check, 8 seconds after iOS allowed notifications. Time for the test to go to the
        /// Home Screen.
        func sendDemo(_ kind: String) async {
            let event: AlertEvent? =
                switch kind {
                case "newDevice": .newDevice(mac: "02:00:00:00:00:09", name: "Anna's MacBook Air", link: "Wi-Fi 5 GHz")
                case "restarted":
                    .restarted(at: .now.addingTimeInterval(-3600), cause: .firmwareUpdate, firmware: "15.21.40")
                case "ipConflict": .ipConflict(address: "192.168.1.10", devices: ["Apple TV", "Anna's MacBook Air"])
                case "publicAddress": .publicAddressChanged(vpnOn: true)
                default: nil
                }
            guard let event, await allow() else { return }
            center.removeAllDeliveredNotifications()
            for message in Self.messages(for: [event], router: AppModel.demoProfile(), naming: false) {
                await add(message, after: 8)
            }
        }
    #endif

    // MARK: - Answering

    /// What tapping a notification, or one of its buttons, does: *Show* opens the screen Home's alert opens, on the
    /// notification's router; *Block internet* blocks the device as its switch does, and says how it went.
    func respond(to button: Button?, kind: Kind, info: [String: String]) async {
        guard let app, let serial = info["router"] else { return }
        switch (button, kind) {
        case (.block, .newDevice):
            guard let mac = info["mac"] else { return }
            await add(await Self.block(mac: mac.uppercased(), name: info["name"] ?? mac, on: serial, host: app))
        case (_, .newDevice), (_, .blocked):
            guard let mac = info["mac"] else { return }
            app.open(.device(mac), on: serial)
        case (_, .newDevices): app.open(nil, on: serial) { $0.showDevices() }
        case (_, .restarted): app.open(.router, on: serial)
        case (_, .ipConflict): app.open(nil, on: serial) { $0.showDevices(search: info["address"] ?? "") }
        case (_, .publicAddress): app.open(.internet, on: serial)
        }
    }

    /// *Block internet* from a notification, as the action of that name does. Its answer is a second notification, as
    /// the app isn't open. Only on the notification's router: in demo mode, actions reach the demo's.
    static func block(mac: String, name: String, on serial: String, host: any ActionHost) async -> Message {
        // A notification can't ask: nothing that needs asking first runs from one.
        let actions = Actions(host: host) { _ in throw CancellationError() }
        let outcome: String
        if let demo = await host.demo(), demo.profile.serialNumber != serial {
            outcome = String(localized: "Leave the demo first: the alert is about your own router.")
        } else {
            do {
                outcome = String(
                    localized: try await actions.block(mac: mac, name: name, isListed: false, on: serial))
            } catch {
                switch RouterAccess.failure(error) {
                // As Shortcuts says it (06 › Errors).
                case let error as any CustomLocalizedStringResourceConvertible:
                    outcome = String(localized: error.localizedStringResource)
                case let error: outcome = error.localizedDescription
                }
            }
        }
        return Message(
            kind: .blocked, title: name, subtitle: nil, body: outcome, info: ["router": serial, "mac": mac],
            id: "\(serial)-blocked-\(mac)")
    }
}

extension AlertNotifications: UNUserNotificationCenterDelegate {
    /// With a completion handler, not `async`: UIKit wants it called on the main thread, and the `async` form calls it
    /// on another, which stops the app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo.reduce(into: [String: String]()) { info, entry in
            if let key = entry.key as? String, let value = entry.value as? String { info[key] = value }
        }
        let button = Button(rawValue: response.actionIdentifier)
        let isTap = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        // Called once, on the main actor; the SDK doesn't mark it Sendable.
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in
            if let kind = info["kind"].flatMap(Kind.init(rawValue:)), button != nil || isTap {
                await respond(to: button, kind: kind, info: info)
            }
            done()
        }
    }

    /// While the app is open, a notification shows as a banner too.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
