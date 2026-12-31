import AppIntents
import Foundation

/// *Check internet*'s result, so a shortcut can use each value (06 › Entities, *Results*).
struct InternetStatus: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Internet status"

    @Property(title: "Working") var isWorking: Bool
    /// "Fibre", "DSL" or "Ethernet".
    @Property(title: "Connection type") var connectionType: String?
    @Property(title: "Public IPv4 address") var publicIPv4Address: String?
    @Property(title: "Download now (Mbit/s)") var download: Double?
    @Property(title: "Upload now (Mbit/s)") var upload: Double?
    @Property(title: "Router uptime") var uptime: Measurement<UnitDuration>?

    init() {
        isWorking = false
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: isWorking ? "Internet is working" : "No internet connection",
            subtitle: connectionType.map(LocalizedStringResource.verbatim))
    }
}

/// *Get guest Wi-Fi*'s result (06 › Actions).
struct GuestWiFiStatus: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Guest Wi-Fi"

    @Property(title: "On") var isOn: Bool
    @Property(title: "Name") var name: String?
    /// When it turns off by itself; nil while it's off, or stays on.
    @Property(title: "Turns off") var turnsOff: Date?
    /// The devices connected to it now.
    @Property(title: "Devices") var devices: [DeviceEntity]

    init() {
        isOn = false
        devices = []
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: name.map(LocalizedStringResource.verbatim) ?? "Guest Wi-Fi", subtitle: isOn ? "On" : "Off")
    }
}
