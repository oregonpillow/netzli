import Foundation

/// A Wi-Fi access point, e.g. "wl0" or "wlguest2" (wifi.py: _access_points).
public struct AccessPoint: Sendable, Hashable, Codable {
    public var name: String
    /// Whether it's a guest network's.
    public var isGuest: Bool
    /// The radio it runs on, e.g. "wifi0_bcm".
    public var radio: String?
    /// Its settings as the router gives them (`wlanvap`), with the radio's band and channel added as "Band" and
    /// "Channel", like pyinternetbox. They include the password.
    public var settings: [String: JSONValue]

    public init(name: String, isGuest: Bool, radio: String?, settings: [String: JSONValue]) {
        self.name = name
        self.isGuest = isGuest
        self.radio = radio
        self.settings = settings
    }

    public var band: WiFiBand? { settings["Band"]?.stringValue.flatMap(WiFiBand.init(rawValue:)) }
    public var channel: Int64? { settings["Channel"]?.intValue }
    public var ssid: String? { settings["SSID"]?.stringValue }
}

/// The Wi-Fi networks and their state, from `wifi.summary()`.
public struct WiFiSummary: Sendable, Hashable, Codable {
    /// Whether Wi-Fi is on.
    public var enabled: Bool?
    /// Whether the bands share their settings (`ConfigurationMode`).
    public var bandsShareSettings: Bool?
    public var wps: Bool?
    /// The main networks first, then the guest ones.
    public var networks: [WiFiNetwork]
}

/// One band of the Wi-Fi or the guest Wi-Fi (wifi.py: _network_summary).
public struct WiFiNetwork: Sendable, Hashable, Codable {
    public var accessPoint: String
    public var isGuest: Bool
    public var band: WiFiBand?
    public var ssid: String?
    /// A secret: shown after Face ID only (02 › Security and privacy).
    public var password: String?
    /// e.g. "WPA2-WPA3-Personal", or "None".
    public var encryption: String?
    public var isUp: Bool
    public var isVisible: Bool?
    public var channel: Int64?
    public var connectedDevices: Int64?

    init(accessPoint: AccessPoint) {
        let settings = JSONValue.object(accessPoint.settings)
        let security = settings["Security"] ?? .null
        self.accessPoint = accessPoint.name
        isGuest = accessPoint.isGuest
        band = accessPoint.band
        ssid = settings["SSID"]?.stringValue
        password = security["KeyPassPhrase"]?.stringValue
        encryption = security["ModeEnabled"]?.stringValue
        isUp = settings["VAPStatus"]?.stringValue == "Up"
        isVisible = settings["SSIDAdvertisementEnabled"]?.boolValue
        channel = accessPoint.channel
        connectedDevices = settings["ActiveAssociatedDeviceNumberOfEntries"]?.intValue
    }
}
