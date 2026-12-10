import Foundation

extension InternetBox {
    /// Wi-Fi radios, networks, guest networks and band steering (wifi.py).
    public struct WiFi: Sendable {
        let connection: any RouterConnection

        /// Whether Wi-Fi is on (`Enable`), WPS (`WPSEnable`), and whether the bands share their settings
        /// (`ConfigurationMode`).
        ///
        /// An Internet Box 4 answers in `data`, an Internet Box 5 Pro in `status`, with `TempEnable` too. Without
        /// logging in, the Internet Box 5 Pro only answers `Status`, so this logs in. (wifi.py: status)
        public func status() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/Wifi:get"))
        }

        /// The guest Wi-Fi: on or off (`Enable`), its addresses (10.128.0.1 and its DHCP range) and when it turns off
        /// (`ActivationTimeout`, a Unix time, 0 if it stays on): `GuestNetwork`. (wifi.py: guest)
        public func guest() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/Guest:get"))
        }

        /// The guest Wi-Fi's timer: the seconds left until it turns off, 0 if it stays on. It counts down, also after
        /// the guest Wi-Fi goes off: 3600 right after it's set for 1 hour, 3595 five seconds later (08 › H25):
        /// `GuestNetwork.secondsLeft(in:)`. (wifi.py: activation_timer)
        public func activationTimer() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/WlanTimer:getActivationTimer", ["InterfaceName": "guest"]))
        }

        /// The seconds left until the guest Wi-Fi turns off by itself, 0 if it stays on: `activationTimer()`, decoded.
        /// Once the timer has run out, the router refuses to read it, with HTTP 500 and "Time left is not valid (<0)"
        /// (error 1245187). The web UI reads any answer without a `status` as no timer, and so does this, for that
        /// refusal (08 › H25).
        public func guestSecondsLeft() async throws -> Int {
            do {
                return GuestNetwork.secondsLeft(in: try await activationTimer().body)
            } catch RouterError.rejected(_, let reasons) where reasons.map(\.code).contains(Self.timerRanOut) {
                return 0
            }
        }

        /// The router's error when the guest Wi-Fi's timer has run out (`guestSecondsLeft()`).
        public static let timerRanOut: Int64 = 1_245_187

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
        /// - Parameter name: the radio's name, e.g. "wifi0_bcm" on an Internet Box 4 or "rad5g0" on an Internet Box 5
        ///   Pro, as in `AccessPoint.radio`. Which band a radio serves differs between routers:
        ///   `OperatingFrequencyBand` in the answer shows it.
        ///
        /// Throws `invalidInput` for a name that isn't one, e.g. with a colon or slash. (wifi.py: radio)
        public func radio(_ name: String) async throws -> RouterAnswer {
            try await connection.call(.sysbus("NeMo/Intf/\(try Self.checkedRadio(name)):get"))
        }

        /// `radio(_:)` for the radio "wifi{id}_bcm", e.g. "wifi0_bcm" for 0, an Internet Box 4's. (wifi.py: radio)
        public func radio(id: Int) async throws -> RouterAnswer {
            try await radio("wifi\(id)_bcm")
        }

        /// Scans for nearby networks with a radio. It changes no setting.
        ///
        /// A scan takes a while: an Internet Box 5 Pro took about 20 seconds on 2.4 GHz and 38 on 6 GHz, so this waits
        /// up to 2 minutes for the answer (`scanTimeout`). Other requests to the radio may fail meanwhile.
        ///
        /// - Parameter name: the radio's name: see `radio(_:)`.
        ///
        /// Throws `invalidInput` for a name that isn't one. (wifi.py: scan)
        public func scan(_ name: String) async throws -> RouterAnswer {
            var call = RouterCall.sysbus("NeMo/Intf/\(try Self.checkedRadio(name)):scan")
            call.timeout = Self.scanTimeout
            return try await connection.call(call)
        }

        /// `scan(_:)` with the radio "wifi{id}_bcm", an Internet Box 4's. (wifi.py: scan)
        public func scan(id: Int) async throws -> RouterAnswer {
            try await scan("wifi\(id)_bcm")
        }

        /// How long `scan(_:)` waits for the router's answer. (wifi.py: SCAN_TIMEOUT)
        public static let scanTimeout = Duration.seconds(120)

        /// Whether band steering is on (`Enable`): `BandSteering`. (wifi.py: steering)
        public func steering() async throws -> RouterAnswer {
            try await connection.call(.sysbus("SSW/Steering:get"))
        }

        /// Every device connected to an access point now: its traffic counters, link rates, signal and Wi-Fi
        /// standard (`StationStats`). The counters are the access point's: what it sent is the device's download
        /// (04 › Directions). They start again when a device reconnects.
        ///
        /// - Parameter name: the access point's name, e.g. "wl0", or "wlguest2" for a guest Wi-Fi's, on an Internet Box
        ///   4, "vap5g0priv" on an Internet Box 5 Pro, as in `accessPoints()`. Which band an access point serves
        ///   differs between routers: in `accessPoints()`, its radio's band.
        ///
        /// Throws `invalidInput` for a name that isn't one, e.g. with a colon or slash. (wifi.py: station_stats)
        public func stationStats(accessPoint name: String) async throws -> RouterAnswer {
            guard Self.isInterfaceName(name) else {
                throw RouterError.invalidInput(
                    "An access point is a number or a name such as “wlguest2”, not “\(name)”.")
            }
            return try await connection.call(.sysbus("NeMo/Intf/\(name):getStationStats"))
        }

        /// `stationStats(accessPoint:)` for the access point "wl{id}", e.g. "wl0" for 0. (wifi.py: station_stats)
        public func stationStats(id: Int) async throws -> RouterAnswer {
            try await stationStats(accessPoint: "wl\(id)")
        }

        /// Whether `name` can name an access point for `stationStats(accessPoint:)`, or a radio for `radio(_:)`: ASCII
        /// letters, digits and _, so it can't reach another of the router's functions.
        public static func isInterfaceName(_ name: String) -> Bool {
            !name.isEmpty
                && name.unicodeScalars.allSatisfy {
                    $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_")
                }
        }

        /// `name`, if it can name a radio (`isInterfaceName(_:)`). (wifi.py: _radio_interface)
        static func checkedRadio(_ name: String) throws -> String {
            guard isInterfaceName(name) else {
                throw RouterError.invalidInput("A radio is a number or a name such as “rad5g0”, not “\(name)”.")
            }
            return name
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

        /// The Wi-Fi access point on a band, e.g. "wl0", its radio, e.g. "wifi0_bcm", and the radio's settings.
        ///
        /// Throws `invalidInput` for a band the router has no Wi-Fi network on. (wifi.py: _radio)
        func radio(band: WiFiBand) async throws -> (accessPoint: String, name: String, settings: JSONValue) {
            let mibs = try await self.mibs("lan")
            let radios = mibs["wlanradio"]?.objectValue ?? [:]
            for accessPoint in (mibs["wlanvap"]?.objectValue ?? [:]).keys.sorted() {
                guard let name = Self.radioName(mibs, accessPoint: accessPoint), let radio = radios[name],
                    radio["OperatingFrequencyBand"] == .string(band.rawValue)
                else { continue }
                return (accessPoint, name, radio)
            }
            throw RouterError.invalidInput(
                String(localized: "This router has no \(Self.words(band.rawValue)) Wi-Fi network.", bundle: .module))
        }

        /// The 5 GHz channels the web UI offers, though the radio supports more. 52 to 112 are DFS channels: the
        /// router first listens for radar there. (wifi.py: _5GHZ_CHANNELS)
        public static let fiveGHzChannels = [36, 40, 44, 48, 52, 56, 60, 64, 100, 104, 108, 112]

        /// The channels `setChannel(band:channel:width:)` takes on a band: on 5 GHz those the web UI offers
        /// (`fiveGHzChannels`); on 2.4 and 6 GHz the radio's (`RadioStatus.possibleChannels`), usually 1 to 13 on 2.4
        /// GHz and 1 to 93, every fourth, on 6 GHz. If the radio lists none: 1 to 13 on 2.4 GHz, none on 6 GHz.
        /// (wifi.py: set_channel)
        public static func channels(_ band: WiFiBand, possible: [Int]) -> [Int] {
            switch band {
            case .fiveGHz: fiveGHzChannels
            case .twoPointFourGHz: possible.isEmpty ? Array(1...13) : possible
            case .sixGHz: possible
            }
        }

        /// The whole numbers in a radio's `PossibleChannels`, e.g. "1,2,3". (wifi.py: set_channel)
        public static func channels(in possible: JSONValue?) -> [Int] {
            guard let possible, possible.isTruthy else { return [] }
            let text = possible.stringValue ?? possible.jsonString()
            return text.split(separator: ",", omittingEmptySubsequences: false).compactMap { part in
                let digits = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !digits.isEmpty, digits.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else {
                    return nil
                }
                return Int(digits)
            }
        }

        /// The channel widths the web UI offers on a band, as the router writes them: 2.4 GHz "20MHz" or "40MHz";
        /// 5 GHz "80MHz", or "Auto" for 80 or 160 MHz; 6 GHz "80MHz", "160MHz", or "Auto" for 160 or 320 MHz.
        /// (wifi.py: _BANDWIDTHS)
        public static func channelWidths(_ band: WiFiBand) -> [String] {
            switch band {
            case .twoPointFourGHz: ["20MHz", "40MHz"]
            case .fiveGHz: ["80MHz", "Auto"]
            case .sixGHz: ["80MHz", "160MHz", "Auto"]
            }
        }

        // MARK: - Changes

        /// Turns all Wi-Fi networks on or off, like the Wi-Fi switch in the web UI.
        ///
        /// Turning Wi-Fi off disconnects every wireless device, including this iPhone if it's on Wi-Fi. Turn it back on
        /// from a wired connection or with the button on the router. The guest Wi-Fi stays off when Wi-Fi comes back
        /// on (the web UI's switch doesn't turn it on again either): `setGuestEnabled(_:hours:)` turns it on.
        ///
        /// The router answers before it switches, and an Internet Box 5 Pro (firmware 15.21.34) turns Wi-Fi off a few
        /// seconds later: turning it back on before that once left it off. Wait until `summary()` shows the networks
        /// down.
        ///
        /// (wifi.py: set_enabled)
        @discardableResult
        public func setEnabled(_ enable: Bool) async throws -> RouterAnswer {
            let current = try await settings()
            // Like the web UI: an Internet Box 5 Pro refuses Status as read-only and takes TempEnable (seen on
            // firmware 15.21.34).
            let toggle = current["TempEnable"] != nil ? "TempEnable" : "Status"
            var parameters: [String: JSONValue] = ["Enable": .bool(enable), toggle: .bool(enable)]
            if let mode = current["ConfigurationMode"] {
                parameters["ConfigurationMode"] = mode
            }
            return try await connection.call(.sysbus("NMC/Wifi:set", parameters))
        }

        /// Turns the guest Wi-Fi on or off.
        ///
        /// Turning it on needs Wi-Fi to be on: the web UI only offers the guest Wi-Fi then. While Wi-Fi is off, the
        /// router accepts the guest Wi-Fi's switch, but turns all of Wi-Fi back on with it, which takes about 20
        /// seconds (seen on an Internet Box 4). So this refuses: `setEnabled(_:)` turns Wi-Fi on first.
        ///
        /// Turning it on sets its timer in a second call, `NMC/WlanTimer:setActivationTimer`. Setting the timer turns
        /// the guest Wi-Fi on, also with 0, so turning it off never sends it (08 › H25). An Internet Box 5 Pro
        /// (firmware 15.21.34) does that a moment after answering: turning the guest Wi-Fi off right after turning it on
        /// can leave it on. Wait until `summary()` shows it up first.
        ///
        /// - Parameters:
        ///   - enable: true to turn the guest Wi-Fi on, false to turn it off.
        ///   - hours: when turning it on, turn it off again by itself after this many hours. 0: it stays on until
        ///     it's turned off.
        ///
        /// Throws `invalidInput` when turning it on while Wi-Fi is off. (wifi.py: set_guest_enabled)
        @discardableResult
        public func setGuestEnabled(_ enable: Bool, hours: Int = 0) async throws -> RouterAnswer {
            if enable, try await settings()["Enable"]?.isTruthy != true {
                throw RouterError.invalidInput(
                    String(
                        localized: "Wi-Fi is off, and the guest Wi-Fi can only be on with it. Turn on Wi-Fi first.",
                        bundle: .module))
            }
            let result = try await connection.call(.sysbus("NMC/Guest:set", ["Enable": .bool(enable)]))
            if enable {
                _ = try await connection.call(
                    .sysbus(
                        "NMC/WlanTimer:setActivationTimer", ["InterfaceName": "guest", "Timeout": JSONValue(hours)]))
            }
            return result
        }

        /// Changes the Wi-Fi's name, password or visibility, like the Wi-Fi settings in the web UI.
        ///
        /// Settings left out stay as they are, and so does the encryption. Wireless devices lose their connection while
        /// the router applies the change, and must then reconnect with the new name and password. The guest Wi-Fi has
        /// its own settings: `setGuestNetwork(ssid:password:)`.
        ///
        /// A router without 6 GHz Wi-Fi of its own, e.g. an Internet Box 4, keeps a 6 GHz network for WLAN-Box 3
        /// extenders: a change of the 5 GHz network gives it the same name, password and visibility, as the web UI
        /// does. A router with 6 GHz Wi-Fi of its own, e.g. an Internet Box 5 Pro, has it among its access points,
        /// and its web UI leaves it out when the 5 GHz settings change: so does this.
        ///
        /// Like the web UI, this saves all bands at once. A device on the Wi-Fi, e.g. this iPhone, may lose its
        /// connection then, so the router's answer may not arrive although the change was made: `summary()` shows it
        /// once the device is back.
        ///
        /// - Parameters:
        ///   - ssid: the name, 2 to 32 letters, digits, spaces or symbols, e.g. "MyHome".
        ///   - password: 12 to 63 characters, with a lower-case letter, an upper-case letter, a digit and a symbol
        ///     such as - or !.
        ///   - visible: false hides the name: devices then have to enter it to join.
        ///   - band: one band only, e.g. 6 GHz on an Internet Box 5 Pro, when the bands have their own settings
        ///     (`ConfigurationMode` false in `status()`). nil: all bands.
        ///
        /// Throws `invalidInput` if the web UI would refuse a value, or the router doesn't accept the change. Bands
        /// the router accepted keep their new settings. (wifi.py: set_network)
        @discardableResult
        public func setNetwork(
            ssid: String? = nil, password: String? = nil, visible: Bool? = nil, band: WiFiBand? = nil
        ) async throws -> RouterAnswer {
            if ssid == nil && password == nil && visible == nil {
                throw RouterError.invalidInput("Nothing to change: give a name, a password or the visibility.")
            }
            let accessPoints = try await accessPoints()
            let main = accessPoints.filter { !$0.isGuest }
            let guest = accessPoints.filter(\.isGuest)
            var changed = main
            if let band {
                if try await settings()["ConfigurationMode"]?.isTruthy == true {
                    throw RouterError.invalidInput(
                        String(
                            localized: "The Wi-Fi bands share their settings, so a single band can't be changed.",
                            bundle: .module))
                }
                changed = main.filter { $0.settings["Band"] == .string(band.rawValue) }
                guard !changed.isEmpty else {
                    throw RouterError.invalidInput(
                        String(
                            localized: "This router has no \(Self.words(band.rawValue)) Wi-Fi network.", bundle: .module
                        ))
                }
            }
            guard !changed.isEmpty else {
                throw RouterError.invalidInput(
                    String(localized: "This router has no Wi-Fi network to change.", bundle: .module))
            }
            try Self.checkChanges(
                changed, others: guest, ssid: ssid, password: password, guest: false)
            var newSettings: [(name: String, settings: JSONValue)] = []
            for accessPoint in changed {
                var settings = Self.settings(of: accessPoint, ssid: ssid, password: password)
                let visibility: JSONValue? = visible.map(JSONValue.bool)
                settings["SSIDAdvertisementEnabled"] =
                    visibility ?? accessPoint.settings["SSIDAdvertisementEnabled"] ?? .null
                newSettings.append((accessPoint.name, .object(settings)))
            }
            if ssid != nil || password != nil {
                // Devices treat bands with the same name as one network, so they need the same password.
                let after = main.map { accessPoint -> (ssid: JSONValue, password: JSONValue) in
                    if let new = newSettings.first(where: { $0.name == accessPoint.name })?.settings {
                        return (new["SSID"] ?? .null, new["Security"]?["KeyPassPhrase"] ?? .null)
                    }
                    return (accessPoint.settings["SSID"] ?? .null, Self.passphrase(accessPoint))
                }
                for first in after.indices {
                    for second in after.indices where second > first {
                        if after[first].ssid == after[second].ssid && after[first].password != after[second].password {
                            let bands = [first, second].map { Self.words(main[$0].settings["Band"]?.stringValue) }
                            throw RouterError.invalidInput(
                                String(
                                    localized:
                                        "The \(bands[0]) and \(bands[1]) networks would have the same name but different passwords. Give them the same password, or different names.",
                                    bundle: .module)
                            )
                        }
                    }
                }
            }
            var response = RouterAnswer(json: .null)
            // Like the web UI, all bands are saved at once: a device on one band may lose its connection as soon as
            // that band has its new settings, and couldn't send the others after it. As in pyinternetbox, every save
            // runs to its end, and the first save that failed is thrown, then the first copy.
            var saves: [Int: Result<RouterAnswer, any Error>] = [:]
            var copies: [Int: Result<Void, any Error>] = [:]
            let copiesTo6GHz = !main.contains { $0.settings["Band"] == "6GHz" }
            await withTaskGroup(of: Saved.self) { group in
                for (index, new) in newSettings.enumerated() {
                    group.addTask {
                        .save(index, await Self.result { try await setWLANConfig(new.name, new.settings) })
                    }
                    if copiesTo6GHz, main.first(where: { $0.name == new.name })?.settings["Band"] == "5GHz" {
                        group.addTask { .copy(index, await Self.result { try await copyTo6GHz(new.settings) }) }
                    }
                }
                for await saved in group {
                    switch saved {
                    case .save(let index, let result): saves[index] = result
                    case .copy(let index, let result): copies[index] = result
                    }
                }
            }
            for index in saves.keys.sorted() {
                response = try saves[index]?.get() ?? response
            }
            for index in copies.keys.sorted() {
                try copies[index]?.get()
            }
            return response
        }

        /// What a task of `setNetwork` did: a band's save, or its copy to the 6 GHz network, by the band's place.
        private enum Saved: Sendable {
            case save(Int, Result<RouterAnswer, any Error>)
            case copy(Int, Result<Void, any Error>)
        }

        private static func result<Value>(_ body: () async throws -> Value) async -> Result<Value, any Error> {
            do {
                return .success(try await body())
            } catch {
                return .failure(error)
            }
        }

        /// Changes the guest Wi-Fi's name or password, like the guest Wi-Fi settings in the web UI.
        ///
        /// Settings left out stay as they are, and so do the encryption and whether the guest Wi-Fi is on
        /// (`setGuestEnabled(_:hours:)`). Devices on the guest Wi-Fi must reconnect with the new name and password.
        ///
        /// - Parameters:
        ///   - ssid: the name, 2 to 32 letters, digits, spaces or symbols, different from the Wi-Fi's.
        ///   - password: 12 to 63 characters, with a lower-case letter, an upper-case letter, a digit and a symbol
        ///     such as - or !, different from the Wi-Fi's.
        ///
        /// Throws `invalidInput` if the web UI would refuse a value, or the router doesn't accept the change.
        /// (wifi.py: set_guest_network)
        @discardableResult
        public func setGuestNetwork(ssid: String? = nil, password: String? = nil) async throws -> RouterAnswer {
            if ssid == nil && password == nil {
                throw RouterError.invalidInput("Nothing to change: give a name or a password.")
            }
            let accessPoints = try await accessPoints()
            let main = accessPoints.filter { !$0.isGuest }
            let guest = accessPoints.filter(\.isGuest)
            guard !guest.isEmpty else {
                throw RouterError.invalidInput(
                    String(localized: "This router has no guest Wi-Fi network.", bundle: .module))
            }
            try Self.checkChanges(
                guest, others: main, ssid: ssid, password: password, guest: true)
            var response = RouterAnswer(json: .null)
            for accessPoint in guest {
                let settings = Self.settings(of: accessPoint, ssid: ssid, password: password)
                response = try await setWLANConfig(accessPoint.name, .object(settings))
            }
            return response
        }

        /// Sets a band's Wi-Fi channel, or lets the router choose it, like the channel settings in the web UI.
        ///
        /// Devices on the band lose their connection for a moment while the radio changes channel. On 5 GHz channels 52
        /// to 112 (DFS), the router first listens for radar for about a minute, and moves to another channel by itself
        /// when it hears one. The guest Wi-Fi uses the same radios, so it changes too.
        ///
        /// - Parameters:
        ///   - band: 2.4 or 5 GHz, or 6 GHz on a router with 6 GHz Wi-Fi, e.g. an Internet Box 5 Pro.
        ///   - channel: a channel, or `.automatic` to let the router choose: `channels(_:possible:)`. 2.4 and 6 GHz:
        ///     one of the radio's `PossibleChannels`, usually 1 to 13 on 2.4 GHz and 1 to 93 (every fourth) on 6 GHz.
        ///     5 GHz: 36 to 64 or 100 to 112, like the web UI.
        ///   - width: the channel width: `channelWidths(_:)`. 2.4 GHz: "20MHz" or "40MHz". 5 GHz: "80MHz", or "Auto"
        ///     for 80 or 160 MHz. 6 GHz: "80MHz", "160MHz", or "Auto" for 160 or 320 MHz. nil: it stays as it is.
        ///
        /// Throws `invalidInput` if the router has no such band, the channel or width isn't one the web UI offers, or
        /// the router doesn't accept the change. (wifi.py: set_channel)
        @discardableResult
        public func setChannel(band: WiFiBand, channel: WiFiChannel, width: String? = nil) async throws -> RouterAnswer
        {
            let widths = Self.channelWidths(band)
            if let width, !widths.contains(width) {
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "The \(Self.words(band.rawValue)) channel width must be \(Self.either(widths)), not “\(width)”.",
                        bundle: .module))
            }
            let radio = try await self.radio(band: band)
            var settings: [String: JSONValue]
            switch channel {
            case .automatic:
                settings = ["AutoChannelEnable": true]
            case .number(let number):
                let allowed = Self.channels(band, possible: Self.channels(in: radio.settings["PossibleChannels"]))
                guard allowed.contains(number) else {
                    let list = allowed.map(String.init).joined(separator: ", ")
                    throw RouterError.invalidInput(
                        String(
                            localized:
                                "The \(Self.words(band.rawValue)) channel must be automatic or one of \(list), not \(number).",
                            bundle: .module))
                }
                settings = ["Channel": JSONValue(number), "AutoChannelEnable": false]
            }
            if let width { settings["OperatingChannelBandwidth"] = .string(width) }
            return try await setWLANMIBs(radio.accessPoint, ["wlanradio": .object([radio.name: .object(settings)])])
        }

        /// Lets the router choose a band's channel again now, like "Search again" in the web UI's Wi-Fi settings.
        ///
        /// Only when the band's channel is automatic (`setChannel(band:channel:width:)`). Finding a channel may take a
        /// minute; if the router moves to another one, devices on the band lose their connection for a moment.
        ///
        /// Throws `invalidInput` if the router has no such band, or its channel is set by hand.
        /// (wifi.py: search_channel)
        @discardableResult
        public func searchChannel(band: WiFiBand) async throws -> RouterAnswer {
            let radio = try await self.radio(band: band)
            guard radio.settings["AutoChannelEnable"]?.isTruthy == true else {
                let channel = radio.settings["Channel"]?.intValue.map(String.init) ?? "unknown"
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "The \(Self.words(band.rawValue)) channel is set by hand (channel \(channel)). Let the router choose it first.",
                        bundle: .module)
                )
            }
            return try await connection.call(.sysbus("NeMo/Intf/\(radio.name):startAutoChannelSelection"))
        }

        /// Turns one band's Wi-Fi on or off, like each band's switch in the web UI's Wi-Fi settings.
        ///
        /// Devices on the band move to another band, or lose their connection if they can't. The guest Wi-Fi uses the
        /// same radios, so it stops on that band too. Turning Wi-Fi as a whole off and on (`setEnabled(_:)`) keeps each
        /// band's setting. `summary()` shows which bands are up: a band takes about 20 seconds to come back on.
        ///
        /// Seen on an Internet Box 5 Pro (firmware 15.21.34): a band that's off turns off Wi-Fi 7 multi-link (MLO) for
        /// the others too (`MLDStatus` "BSSDisabled" in `mibs("lan")`). With 6 GHz off, after the router restarted,
        /// 5 GHz showed as up but no device could join it until Wi-Fi was turned off and on again with `setEnabled(_:)`.
        /// With all bands on, it restarted normally.
        ///
        /// - Parameters:
        ///   - band: 2.4 or 5 GHz, or 6 GHz on a router that has it, e.g. an Internet Box 5 Pro.
        ///   - enable: true to turn the band on, false to turn it off.
        ///
        /// Throws `invalidInput` if the router has no such band, or doesn't accept the change.
        /// (wifi.py: set_band_enabled)
        @discardableResult
        public func setBandEnabled(_ band: WiFiBand, _ enable: Bool) async throws -> RouterAnswer {
            let radio = try await self.radio(band: band)
            return try await setWLANMIBs(
                radio.accessPoint, ["wlanradio": .object([radio.name: .object(["PersistentEnable": .bool(enable)])])])
        }

        /// Turns band steering on or off, like the WLAN steering switch in the web UI.
        ///
        /// With band steering on, the router moves wireless devices to the band, or WLAN-Box, that suits them best,
        /// e.g. by signal strength and load. Devices may lose their connection for a moment when they're moved. It only
        /// works if the 2.4 and 5 GHz networks have the same name and password.
        ///
        /// Throws `invalidInput` when turning it on while the 2.4 and 5 GHz networks have different names or
        /// passwords, like the web UI: `setNetwork(ssid:password:visible:band:)` gives them the same.
        /// (wifi.py: set_steering_enabled)
        @discardableResult
        public func setSteeringEnabled(_ enable: Bool) async throws -> RouterAnswer {
            if enable {
                let main = try await accessPoints().filter { !$0.isGuest }
                // As in pyinternetbox, the last access point on a band stands for it.
                let bands = Dictionary(main.map { ($0.settings["Band"] ?? .null, $0) }, uniquingKeysWith: { $1 })
                if let low = bands["2.4GHz"], let high = bands["5GHz"],
                    low.settings["SSID"] != high.settings["SSID"] || Self.passphrase(low) != Self.passphrase(high)
                {
                    throw RouterError.invalidInput(
                        String(
                            localized:
                                "Band steering only works if the 2.4 and 5 GHz networks have the same name and password. Give them the same first.",
                            bundle: .module)
                    )
                }
            }
            return try await connection.call(.sysbus("SSW/Steering:set", ["Enable": .bool(enable)]))
        }

        /// An access point's settings to save: the new name and password, or its own, and its encryption.
        private static func settings(
            of accessPoint: AccessPoint, ssid: String?, password: String?
        ) -> [String: JSONValue] {
            let security = security(accessPoint)
            let newSSID: JSONValue? = ssid.map(JSONValue.string)
            let newPassword: JSONValue? = password.map(JSONValue.string)
            let securitySettings: [String: JSONValue] = [
                "KeyPassPhrase": newPassword ?? security["KeyPassPhrase"] ?? .null,
                "WEPKey": security["WEPKey"] ?? .null,
                "ModeEnabled": security["ModeEnabled"] ?? .null,
            ]
            return ["SSID": newSSID ?? accessPoint.settings["SSID"] ?? .null, "Security": .object(securitySettings)]
        }

        /// Saves an access point's settings. Throws unless the router answers with a null status, like the web UI.
        /// (wifi.py: _set_wlan_config)
        func setWLANConfig(_ accessPoint: String, _ settings: JSONValue) async throws -> RouterAnswer {
            try await setWLANMIBs(accessPoint, ["wlanvap": .object([accessPoint: settings])])
        }

        /// Saves access point or radio settings through an access point, e.g. `{"wlanradio": {"wifi0_bcm": {…}}}`.
        /// Throws unless the router answers with a null status, like the web UI. (wifi.py: _set_wlan_mibs)
        func setWLANMIBs(_ accessPoint: String, _ mibs: JSONValue) async throws -> RouterAnswer {
            let answer = try await connection.call(.sysbus("NeMo/Intf/\(accessPoint):setWLANConfig", ["mibs": mibs]))
            let refused = answer.status.map { !$0.isNull } ?? false
            if refused || answer.json["errors"]?.isTruthy == true {
                let reasons = answer.errors.map(\.description).joined(separator: "; ")
                throw RouterError.invalidInput(
                    reasons.isEmpty
                        ? String(
                            localized: "The router didn't accept the Wi-Fi settings (\(accessPoint)).", bundle: .module)
                        : String(
                            localized: "The router didn't accept the Wi-Fi settings (\(accessPoint)): \(reasons)",
                            bundle: .module))
            }
            return answer
        }

        /// Gives the 6 GHz network of a router without 6 GHz Wi-Fi of its own the 5 GHz network's name, password and
        /// visibility, as the web UI does: Wi-Fi extenders use it. Like the web UI, it ignores the router's errors here.
        /// (wifi.py: _copy_to_6ghz)
        func copyTo6GHz(_ settings: JSONValue) async throws {
            let entries = try await ssid().status.flatMap { $0.isTruthy ? $0.objectValue : nil } ?? [:]
            let name = entries.keys.sorted().first { name in
                Self.isSixGHz(entries[name]?["Band"]) && !name.lowercased().contains("guest")
            }
            guard let name else { return }
            let enable = entries[name]?["PersistentEnable"] ?? .null
            let parameters: [String: JSONValue] = [
                "Enable": enable,
                "PersistentEnable": enable,
                "SSID": settings["SSID"] ?? .null,
                "SSIDAdvertisementEnabled": settings["SSIDAdvertisementEnabled"] ?? .null,
                "PassPhrase": settings["Security"]?["KeyPassPhrase"] ?? .null,
            ]
            do {
                _ = try await connection.call(.sysbus("SSW/DataElements/Network/SSID/\(name):set", parameters))
            } catch let error as RouterError {
                switch error {
                case .rejected, .notAvailable, .notPermitted, .unexpectedAnswer: break
                default: throw error
                }
            }
        }

        /// Whether an SSID entry's band, e.g. "6", is 6 GHz: as Python's `str(Band) == "6"`.
        private static func isSixGHz(_ band: JSONValue?) -> Bool {
            switch band {
            case .int(6), .string("6"): true
            default: false
            }
        }

        /// Throws `invalidInput` if the web UI would refuse the new name or password for the changed access points. A
        /// value they all have already isn't checked, so current settings can always be written back. `guest`: whether
        /// they're the guest Wi-Fi's, and the others the Wi-Fi's. (wifi.py: _check_changes)
        static func checkChanges(
            _ changed: [AccessPoint], others: [AccessPoint], ssid: String?, password: String?, guest: Bool
        ) throws {
            if let ssid, changed.contains(where: { $0.settings["SSID"] != .string(ssid) }) {
                try checkSSID(ssid, guest: guest)
                if others.contains(where: { $0.settings["SSID"] == .string(ssid) }) {
                    throw RouterError.invalidInput(
                        guest
                            ? String(
                                localized: "The guest Wi-Fi name must be different from the Wi-Fi name.",
                                bundle: .module)
                            : String(
                                localized: "The Wi-Fi name must be different from the guest Wi-Fi name.",
                                bundle: .module))
                }
            }
            guard let password else { return }
            if changed.contains(where: { security($0)["ModeEnabled"] == "None" }) {
                throw RouterError.invalidInput(
                    guest
                        ? String(
                            localized:
                                "The guest Wi-Fi has no encryption, so it has no password. Choose an encryption on the router's web page first.",
                            bundle: .module)
                        : String(
                            localized:
                                "The Wi-Fi has no encryption, so it has no password. Choose an encryption on the router's web page first.",
                            bundle: .module))
            }
            if changed.contains(where: { passphrase($0) != .string(password) }) {
                try checkPassword(password, guest: guest)
                if others.contains(where: { passphrase($0) == .string(password) }) {
                    throw RouterError.invalidInput(
                        guest
                            ? String(
                                localized: "The guest Wi-Fi password must be different from the Wi-Fi password.",
                                bundle: .module)
                            : String(
                                localized: "The Wi-Fi password must be different from the guest Wi-Fi password.",
                                bundle: .module))
                }
            }
        }

        /// Throws `invalidInput` unless the web UI would accept `ssid` as a network's name. (wifi.py: _check_ssid)
        static func checkSSID(_ ssid: String, guest: Bool) throws {
            switch WiFiNameProblem.check(ssid) {
            case .characters?:
                throw RouterError.invalidInput(
                    guest
                        ? String(
                            localized:
                                "The guest Wi-Fi name must be 2 to 32 letters, digits, spaces or symbols, without accents or emoji, not “\(ssid)”.",
                            bundle: .module)
                        : String(
                            localized:
                                "The Wi-Fi name must be 2 to 32 letters, digits, spaces or symbols, without accents or emoji, not “\(ssid)”.",
                            bundle: .module))
            case .spaceAtEnd?:
                throw RouterError.invalidInput(
                    guest
                        ? String(localized: "The guest Wi-Fi name must not start or end with a space.", bundle: .module)
                        : String(localized: "The Wi-Fi name must not start or end with a space.", bundle: .module))
            case nil:
                break
            }
        }

        /// Throws `invalidInput` unless the web UI would accept `password`. The message never contains it.
        /// (wifi.py: _check_password)
        static func checkPassword(_ password: String, guest: Bool) throws {
            guard WiFiPasswordRule.length.isMet(by: password), WiFiPasswordRule.plainCharacters.isMet(by: password)
            else {
                throw RouterError.invalidInput(
                    guest
                        ? String(
                            localized:
                                "The guest Wi-Fi password must be 12 to 63 letters, digits, spaces or symbols, without accents or emoji.",
                            bundle: .module)
                        : String(
                            localized:
                                "The Wi-Fi password must be 12 to 63 letters, digits, spaces or symbols, without accents or emoji.",
                            bundle: .module))
            }
            guard WiFiPasswordRule.allMet(by: password) else {
                throw RouterError.invalidInput(
                    guest
                        ? String(
                            localized:
                                "The guest Wi-Fi password must contain a lower-case letter, an upper-case letter, a digit and a symbol such as - or !.",
                            bundle: .module)
                        : String(
                            localized:
                                "The Wi-Fi password must contain a lower-case letter, an upper-case letter, a digit and a symbol such as - or !.",
                            bundle: .module))
            }
        }

        /// An access point's security settings, or `{}`.
        private static func security(_ accessPoint: AccessPoint) -> JSONValue {
            accessPoint.settings["Security"].flatMap { $0.isTruthy ? $0 : nil } ?? [:]
        }

        /// An access point's password, or null. (wifi.py: _password)
        private static func passphrase(_ accessPoint: AccessPoint) -> JSONValue {
            security(accessPoint)["KeyPassPhrase"] ?? .null
        }

        /// A band as the app writes it, e.g. "2.4 GHz" for "2.4GHz".
        private static func words(_ band: String?) -> String {
            (band ?? "?").replacingOccurrences(of: "GHz", with: " GHz")
        }

        /// Choices as the app writes them, e.g. "“20MHz” or “40MHz”".
        private static func either(_ choices: [String]) -> String {
            choices.map { "“\($0)”" }.formatted(.list(type: .or))
        }
    }
}
