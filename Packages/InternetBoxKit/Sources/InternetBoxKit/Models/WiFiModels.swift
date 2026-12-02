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

    /// The networks and their state, as `WiFi.summary()` gives them; e.g. for tests and previews.
    public init(enabled: Bool?, bandsShareSettings: Bool?, wps: Bool?, networks: [WiFiNetwork]) {
        self.enabled = enabled
        self.bandsShareSettings = bandsShareSettings
        self.wps = wps
        self.networks = networks
    }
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

    /// The network of an access point, as `WiFi.summary()` gives it; e.g. for tests and previews.
    public init(accessPoint: AccessPoint) {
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

/// What's wrong with a new name for a Wi-Fi network, by the web UI's rules (wifi.py: _check_ssid). `WiFi.setNetwork`
/// and `setGuestNetwork` refuse such a name; the app checks it as it's typed (01 › Wi-Fi, *Edit network*).
public enum WiFiNameProblem: Sendable, Hashable {
    /// Not 2 to 32 letters, digits, spaces or symbols, or with accents or emoji: the web UI takes printable ASCII only.
    case characters
    /// It starts or ends with a space.
    case spaceAtEnd

    /// The problem with `ssid` as a network's name; nil if the web UI would take it.
    public static func check(_ ssid: String) -> WiFiNameProblem? {
        let scalars = ssid.unicodeScalars
        guard (2...32).contains(scalars.count), scalars.allSatisfy(WiFiPasswordRule.isPrintableASCII) else {
            return .characters
        }
        return ssid.hasPrefix(" ") || ssid.hasSuffix(" ") ? .spaceAtEnd : nil
    }
}

/// A rule for a new Wi-Fi password, by the web UI's rules (wifi.py: _check_password): the app's live checklist (01 ›
/// Wi-Fi, *Edit network*). `WiFi.setNetwork` and `setGuestNetwork` refuse a password that breaks one.
public enum WiFiPasswordRule: Sendable, Hashable, CaseIterable {
    /// 12 to 63 characters.
    case length
    case lowercase
    case uppercase
    case digit
    /// A symbol such as - or !: anything but a letter or a digit, a space too.
    case symbol
    /// Only letters, digits, spaces and symbols, without accents or emoji: printable ASCII.
    case plainCharacters

    public func isMet(by password: String) -> Bool {
        let scalars = password.unicodeScalars
        switch self {
        case .length: return (12...63).contains(scalars.count)
        case .lowercase: return scalars.contains(where: Self.isLowercase)
        case .uppercase: return scalars.contains(where: Self.isUppercase)
        case .digit: return scalars.contains(where: Self.isDigit)
        case .symbol: return scalars.contains { !(Self.isLowercase($0) || Self.isUppercase($0) || Self.isDigit($0)) }
        case .plainCharacters: return scalars.allSatisfy(Self.isPrintableASCII)
        }
    }

    /// Whether the web UI would take `password`.
    public static func allMet(by password: String) -> Bool {
        allCases.allSatisfy { $0.isMet(by: password) }
    }

    static func isPrintableASCII(_ scalar: Unicode.Scalar) -> Bool { (0x20...0x7E).contains(scalar.value) }
    static func isLowercase(_ scalar: Unicode.Scalar) -> Bool { ("a"..."z").contains(scalar) }
    static func isUppercase(_ scalar: Unicode.Scalar) -> Bool { ("A"..."Z").contains(scalar) }
    static func isDigit(_ scalar: Unicode.Scalar) -> Bool { ("0"..."9").contains(scalar) }
}

/// The text of a QR code that joins a Wi-Fi network (01 › Wi-Fi, *Share Wi-Fi*): `WIFI:T:WPA;S:<name>;P:<password>;;`,
/// which phone cameras recognise. In the name and password, `\`, `;`, `,`, `:` and `"` are escaped with a backslash.
public enum WiFiQRCode {
    /// - Parameters:
    ///   - encryption: the network's `encryption`, e.g. "WPA2-WPA3-Personal"; "None" or no password is an open
    ///     network.
    ///   - hidden: whether the network hides its name: phones then look for it by name.
    public static func text(ssid: String, password: String?, encryption: String?, hidden: Bool = false) -> String {
        let mode = encryption?.uppercased() ?? "WPA"
        let open = mode == "NONE" || (password ?? "").isEmpty
        var text = "WIFI:T:\(open ? "nopass" : mode.hasPrefix("WEP") ? "WEP" : "WPA");S:\(escaped(ssid));"
        if !open, let password { text += "P:\(escaped(password));" }
        if hidden { text += "H:true;" }
        return text + ";"
    }

    static func escaped(_ text: String) -> String {
        var result = ""
        for character in text {
            if "\\;,:\"".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }
}

/// A band's channel, for `WiFi.setChannel(band:channel:width:)`.
public enum WiFiChannel: Sendable, Hashable {
    /// The router chooses it, and may move to another one by itself.
    case automatic
    /// Set by hand.
    case number(Int)
}

/// A Wi-Fi network near the router, from a radio's scan (`WiFi.scan(id:)`, 01 › Wi-Fi). A router with several access
/// points, e.g. a mesh, shows as several networks with the same name.
public struct NeighbourNetwork: Sendable, Hashable, Codable, Identifiable {
    /// Empty for a hidden network.
    public var ssid: String
    /// The access point's MAC address.
    public var bssid: String
    public var channel: Int64?
    /// The channel in the middle of those it uses, e.g. 42 for channel 36 at 80 MHz (`CentreChannel`).
    public var centreChannel: Int64?
    /// e.g. 80 (`Bandwidth`, in MHz).
    public var widthMHz: Int64?
    /// e.g. −71 (`RSSI`).
    public var signalDBm: Int64?
    /// e.g. "WPA2-Personal" (`SecurityModeEnabled`); "None" for an open network.
    public var security: String?
    /// e.g. "a,n,ac,ax" (`OperatingStandards`).
    public var standards: String?

    public init(json: JSONValue) {
        ssid = json["SSID"]?.stringValue ?? ""
        bssid = json["BSSID"]?.stringValue ?? ""
        channel = json["Channel"]?.intValue
        centreChannel = json["CentreChannel"]?.intValue
        widthMHz = json["Bandwidth"]?.intValue
        signalDBm = (json["RSSI"] ?? json["SignalStrength"])?.intValue
        security = json["SecurityModeEnabled"]?.stringValue
        standards = json["OperatingStandards"]?.stringValue
    }

    /// The networks in a scan's answer (its `status`), the strongest first.
    public static func list(in json: JSONValue) -> [NeighbourNetwork] {
        (json.arrayValue ?? []).map(NeighbourNetwork.init(json:)).sorted { first, second in
            let (a, b) = (first.signalDBm ?? .min, second.signalDBm ?? .min)
            return a != b ? a > b : first.bssid < second.bssid
        }
    }

    public var id: String { bssid }
    public var isHidden: Bool { ssid.isEmpty }
    public var signalQuality: SignalQuality? { signalDBm.map(SignalQuality.init(dBm:)) }

    /// The newest Wi-Fi generation it supports: 6 for "a,n,ac,ax", 7 with "be"; nil for older ones.
    public var wifiGeneration: Int? {
        let names = Set(
            (standards ?? "").lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        return [("be", 7), ("ax", 6), ("ac", 5), ("n", 4)].first { names.contains($0.0) }?.1
    }
}

/// Band steering, from `WiFi.steering()`: whether the router moves wireless devices between 2.4 and 5 GHz.
public struct BandSteering: Sendable, Hashable, Codable {
    /// `Enable`: the web UI's switch.
    public var isEnabled: Bool?

    public init(json: JSONValue) {
        isEnabled = json["Enable"]?.boolValue
    }
}
