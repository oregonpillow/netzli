import Foundation

extension InternetBox {
    /// Wi-Fi radios, networks, guest networks and band steering (wifi.py).
    public struct WiFi: Sendable {
        let connection: any RouterConnection

        /// Whether Wi-Fi is on (`Enable`), WPS (`WPSEnable`), and whether the bands share their settings
        /// (`ConfigurationMode`). Works without the password. (wifi.py: status)
        public func status() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/Wifi:get").withoutLogin())
        }

        /// The guest Wi-Fi: on or off (`Enable`), its addresses (10.128.0.1 and its DHCP range) and the hours after
        /// which it turns off (`ActivationTimeout`, 0 if it stays on): `GuestNetwork`. (wifi.py: guest)
        public func guest() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/Guest:get"))
        }

        /// The guest Wi-Fi's timer: the hours after which it turns off once it's on, or 0 if it stays on. It's the
        /// length the timer was set to, not the time left. (wifi.py: activation_timer)
        public func activationTimer() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/WlanTimer:getActivationTimer", ["InterfaceName": "guest"]))
        }

        /// The Wi-Fi networks of the router and its WLAN-Boxes, with each one's band, e.g. a 6 GHz entry.
        /// (wifi.py: ssid)
        public func ssid() async throws -> RouterAnswer {
            try await connection.call(.sysbus("SSW/DataElements/Network/SSID:get"))
        }

        /// The Wi-Fi and guest Wi-Fi networks: name, password, channel and devices of each band, its encryption, and
        /// whether it's up and visible. Also whether Wi-Fi and WPS are on and whether the bands share their settings.
        /// The access points' full settings take about 60 KB; this reads only what it needs. (wifi.py: summary)
        public func summary() async throws -> WiFiSummary {
            let settings = try await self.settings()
            let accessPoints = try await self.accessPoints()
            return WiFiSummary(
                enabled: settings["Enable"]?.boolValue,
                bandsShareSettings: settings["ConfigurationMode"]?.boolValue,
                wps: settings["WPSEnable"]?.boolValue,
                networks: accessPoints.map(WiFiNetwork.init(accessPoint:))
            )
        }

        /// The Wi-Fi and guest Wi-Fi access points, e.g. "wl0" and "wlguest2": their settings, with their radio's band
        /// and channel added as "Band" and "Channel". The main ones come first, each part sorted by name. Never
        /// hard-code these names: they differ between models (02 › Capabilities). (wifi.py: _access_points)
        public func accessPoints() async throws -> [AccessPoint] {
            var found: [[AccessPoint]] = []
            for interface in ["lan", "guest"] {
                let mibs = try await self.mibs(interface)
                let radios = mibs["wlanradio"]?.objectValue ?? [:]
                let vaps = mibs["wlanvap"]?.objectValue ?? [:]
                found.append(
                    vaps.keys.sorted().map { name in
                        let radioName = Self.radioName(mibs, accessPoint: name)
                        let radio = radioName.flatMap { radios[$0] } ?? [:]
                        var settings = vaps[name]?.objectValue ?? [:]
                        settings["Band"] = radio["OperatingFrequencyBand"] ?? .null
                        settings["Channel"] = radio["Channel"] ?? .null
                        return AccessPoint(
                            name: name, isGuest: interface == "guest", radio: radioName, settings: settings)
                    })
            }
            // The guest interface also lists the Wi-Fi's access points.
            let main = found[0]
            let mainNames = Set(main.map(\.name))
            return main + found[1].filter { !mainNames.contains($0.name) }
        }

        /// A Wi-Fi radio: its band, channel and width, and its channel load, interference and noise now
        /// (`RadioStatus`).
        ///
        /// - Parameter id: the radio's number, as in its name "wifi{id}_bcm". Which band a radio serves differs
        ///   between routers: `OperatingFrequencyBand` in the answer shows it.
        ///
        /// (wifi.py: radio)
        public func radio(id: Int) async throws -> RouterAnswer {
            try await connection.call(.sysbus("NeMo/Intf/wifi\(id)_bcm:get"))
        }

        /// Every device connected to an access point now: its traffic counters, link rates, signal and Wi-Fi
        /// standard (`StationStats`). The counters are the access point's: what it sent is the device's download
        /// (04 › Directions). They start again when a device reconnects.
        ///
        /// - Parameter id: the access point's number, as in its name "wl{id}". Which band an access point serves
        ///   differs between routers: in the access points (`accessPoints()`), its radio's band. The guest access
        ///   points, e.g. "wlguest2", can't be named this way (04 › Guest Wi-Fi).
        ///
        /// (wifi.py: station_stats)
        public func stationStats(id: Int) async throws -> RouterAnswer {
            try await connection.call(.sysbus("NeMo/Intf/wl\(id):getStationStats"))
        }

        /// The number in an access point's name, for `stationStats(id:)`: 0 for "wl0"; nil for names it can't take,
        /// e.g. "wlguest2".
        public static func stationStatsID(accessPoint name: String) -> Int? {
            guard name.hasPrefix("wl") else { return nil }
            let digits = name.dropFirst(2)
            guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber) else { return nil }
            return Int(digits)
        }

        /// The number in a radio's name, for `radio(id:)`: 0 for "wifi0_bcm"; nil for names it can't take.
        public static func radioID(radio name: String) -> Int? {
            guard name.hasPrefix("wifi"), name.hasSuffix("_bcm") else { return nil }
            let digits = name.dropFirst(4).dropLast(4)
            guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber) else { return nil }
            return Int(digits)
        }

        /// The settings in `status()`, e.g. ConfigurationMode and WPSEnable. (wifi.py: _settings)
        func settings() async throws -> [String: JSONValue] {
            let answer = try await status()
            if let status = answer.status, status.isTruthy { return status.objectValue ?? [:] }
            if let data = answer.data, data.isTruthy { return data.objectValue ?? [:] }
            return [:]
        }

        /// The access points, radios and base settings below `interface`, e.g. "lan". (wifi.py: _mibs)
        func mibs(_ interface: String) async throws -> JSONValue {
            let answer = try await connection.call(
                .sysbus(
                    "NeMo/Intf/\(interface):getMIBs",
                    ["mibs": "wlanvap || wlanradio || base", "flag": "", "traverse": "down"]))
            guard let status = answer.status else {
                throw RouterError.unexpectedAnswer("NeMo/Intf/\(interface):getMIBs: no status.")
            }
            return status
        }

        /// The radio an access point runs on, e.g. "wifi0_bcm". Its RadioReference is empty, so it comes from "base".
        /// (wifi.py: _radio_name)
        static func radioName(_ mibs: JSONValue, accessPoint: String) -> String? {
            mibs["base"]?[accessPoint]?["LLIntf"]?.objectValue?.keys.sorted().first
        }
    }
}
