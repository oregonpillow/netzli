import AppIntents
import InternetBoxKit

/// How long the guest Wi-Fi stays on (06 › Entities).
enum GuestDuration: String, AppEnum, CaseIterable {
    case oneHour
    case fourHours
    case oneDay
    case untilTurnedOff

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Guest Wi-Fi duration"
    /// As they read in *Turn guest Wi-Fi on or off*: "Turn on the guest Wi-Fi for 4 hours".
    static let caseDisplayRepresentations: [GuestDuration: DisplayRepresentation] = [
        .oneHour: "for 1 hour",
        .fourHours: "for 4 hours",
        .oneDay: "for 1 day",
        .untilTurnedOff: "until I turn it off",
    ]

    /// For `wifi.set_guest_enabled`: 0 is until it's turned off.
    var hours: Int {
        switch self {
        case .oneHour: 1
        case .fourHours: 4
        case .oneDay: 24
        case .untilTurnedOff: 0
        }
    }
}

/// A network to share, or whose password to give (06 › Actions).
enum WiFiNetworkChoice: String, AppEnum, CaseIterable {
    case home
    case guest

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Wi-Fi network"
    static let caseDisplayRepresentations: [WiFiNetworkChoice: DisplayRepresentation] = [
        .home: "Home network",
        .guest: "Guest network",
    ]
}

/// The router's lights (06 › Entities).
enum RouterLight: String, AppEnum, CaseIterable {
    case status
    case wifi
    case both

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Router light"
    static let caseDisplayRepresentations: [RouterLight: DisplayRepresentation] = [
        .status: "Status light",
        .wifi: "Wi-Fi light",
        .both: "Both lights",
    ]

    var lights: [InternetBox.LED.Light] {
        switch self {
        case .status: [.status]
        case .wifi: [.wireless]
        case .both: [.status, .wireless]
        }
    }
}

/// Which devices *Get devices* lists, as the device list's filter (06 › Entities, 01 › Devices).
enum DeviceFilter: String, AppEnum, CaseIterable {
    case all
    case wifi
    case wired
    case guest

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Which devices"
    static let caseDisplayRepresentations: [DeviceFilter: DisplayRepresentation] = [
        .all: "All",
        .wifi: "Wi-Fi",
        .wired: "Wired",
        .guest: "Guest",
    ]

    var filter: DeviceList.Filter {
        switch self {
        case .all: .all
        case .wifi: .wifi
        case .wired: .wired
        case .guest: .guest
        }
    }
}

/// A device's schedule for now, as on its screen (06 › Entities, 01 › Devices): follow it, or allow or block until it
/// next changes.
enum ScheduleChoice: String, AppEnum, CaseIterable {
    case follow
    case allowUntilNextChange
    case blockUntilNextChange

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Schedule for now"
    static let caseDisplayRepresentations: [ScheduleChoice: DisplayRepresentation] = [
        .follow: "Follow the schedule",
        .allowUntilNextChange: "Allow until the schedule next blocks",
        .blockUntilNextChange: "Block until the schedule next allows",
    ]

    /// For `scheduler.override_device_schedule`.
    var access: InternetBox.Scheduler.Access {
        switch self {
        case .follow: .schedule
        case .allowUntilNextChange: .allow
        case .blockUntilNextChange: .block
        }
    }

    var untilNextChange: Bool { self != .follow }
}
