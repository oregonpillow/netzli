import DemoRouter
import Foundation
import Testing

@testable import InternetBoxKit

// The input checks of the functions that change something, ported from pyinternetbox's tests. Their requests are
// checked against pyinternetbox's in the golden cases; these check what's refused, the message, and that nothing changed.

@Suite("Schedules")
struct ScheduleChangeTests {
    static let mac = "AA:BB:CC:DD:EE:FF"

    /// The periods `set_device_schedule` sends.
    static func sent(_ periods: JSONValue) async throws -> [Schedule.Period] {
        let router = EndpointRouter()
        _ = try await InternetBox(connection: router).call(
            "scheduler.set_device_schedule", ["mac": .string(mac), "blocked_periods": periods])
        let schedule = await router.calls.last?.parameters["info"]?["schedule"]?.arrayValue ?? []
        #expect(schedule.allSatisfy { $0["state"] == "Disable" })
        return schedule.map {
            Schedule.Period(begin: Int($0["begin"]?.intValue ?? -1), end: Int($0["end"]?.intValue ?? -1))
        }
    }

    @Test(
        "Periods are sorted, merged and kept within the week",
        arguments: [
            ([], []),
            ([["begin": "Mon 00:00", "end": "Sun 24:00"]], [(0, 604_800)]),
            ([["begin": "saturday 9:30", "end": "Sat 12:00"]], [(466_200, 475_200)]),
            // Past Sunday midnight: the router would drop it, so it's split.
            ([["begin": "Sun 22:00", "end": "Mon 07:00"]], [(0, 25_200), (597_600, 604_800)]),
            ([["begin": 3600, "end": 7200], ["begin": "Mon 01:30", "end": "Mon 03:00"]], [(3600, 10_800)]),
            ([["begin": "7200", "end": 10_800], ["begin": 0, "end": 7200]], [(0, 10_800)]),
            ([["begin": 100, "end": 100]], []),
            ([["begin": 3600.9, "end": true]], [(0, 1), (3600, 604_800)]),
        ] as [(JSONValue, [(Int, Int)])]
    )
    func blockedPeriods(_ periods: JSONValue, _ expected: [(Int, Int)]) async throws {
        let sent = try await Self.sent(periods)
        #expect(sent == expected.map { Schedule.Period(begin: $0.0, end: $0.1) })
    }

    @Test(
        "Times that aren't in the week are refused",
        arguments: [
            "Mon", "Funday 10:00", "Mon 24:30", "Mon 10:60", "Mon 7am", "", -1, 604_801, 1e300, .null, ["Mon"],
        ] as [JSONValue])
    func invalidTimes(_ time: JSONValue) async throws {
        let router = EndpointRouter()
        let message = await inputCheck {
            try await InternetBox(connection: router).call(
                "scheduler.set_device_schedule",
                ["mac": .string(Self.mac), "blocked_periods": [["begin": time, "end": 604_800]]])
        }
        #expect(message != nil)
        #expect(await router.calls.isEmpty)
    }

    @Test("Times like the web UI's, or seconds")
    func weekSeconds() throws {
        #expect(try InternetBox.Scheduler.weekSeconds("Tue 07:30") == 113_400)
        #expect(try InternetBox.Scheduler.weekSeconds("  sunday 24:00 ") == 604_800)
        #expect(try InternetBox.Scheduler.weekSeconds(" 3600 ") == 3600)
        #expect(try InternetBox.Scheduler.weekSeconds(3600) == 3600)
        #expect(throws: RouterError.self) { try InternetBox.Scheduler.weekSeconds("Sun 24:01") }
    }

    static let on: JSONValue = [
        "status": true, "data": ["scheduleInfo": ["enable": true, "value": "Disable", "override": ""]],
    ]
    static let off: JSONValue = [
        "status": true, "data": ["scheduleInfo": ["enable": false, "value": "Enable", "override": ""]],
    ]

    @Test(
        "Overrides need a schedule that's on",
        arguments: [
            (["status": false], "allow", false, "AA:BB:CC:DD:EE:FF has no internet access schedule. Set one first."),
            (off, "block", false, "The internet access schedule of AA:BB:CC:DD:EE:FF is off"),
            (on, "schedule", true, "An override until the schedule next changes must allow or block access."),
            (on, "Enable", false, "Access must be “allow”, “block” or “schedule”, not “Enable”."),
        ] as [(JSONValue, String, Bool, String)]
    )
    func overrideRefuses(
        _ schedule: JSONValue, _ access: String, _ untilNextChange: Bool, _ expected: String
    )
        async throws
    {
        let router = EndpointRouter(["Scheduler:getSchedule": schedule])
        let message = await inputCheck {
            try await InternetBox(connection: router).call(
                "scheduler.override_device_schedule",
                ["mac": "aa-bb-cc-dd-ee-ff", "access": .string(access), "until_next_change": .bool(untilNextChange)])
        }
        #expect(message?.hasPrefix(expected) == true, "\(message ?? "no input check")")
        #expect(await router.changes.isEmpty)
    }

    @Test("Ending an override works while the schedule is off")
    func endOverrideWhileOff() async throws {
        let router = EndpointRouter(["Scheduler:getSchedule": Self.off])
        _ = try await InternetBox(connection: router).scheduler.overrideDeviceSchedule(mac: Self.mac, access: .schedule)
        #expect(await router.changes.map(\.endpoint) == ["Scheduler:overrideSchedule"])
    }

    @Test(
        "A Wi-Fi schedule that's off all week is refused",
        arguments: [
            [["begin": "Mon 00:00", "end": "Sun 24:00"]],
            [["begin": "Wed 12:00", "end": "Sun 24:00"], ["begin": 0, "end": "Wed 12:00"]],
        ] as [JSONValue])
    func wifiScheduleAllWeek(_ periods: JSONValue) async throws {
        let router = EndpointRouter()
        let message = await inputCheck {
            try await InternetBox(connection: router).call("scheduler.set_wifi_schedule", ["off_periods": periods])
        }
        #expect(message?.contains("off all week") == true)
        #expect(await router.calls.isEmpty)
    }
}

@Suite("Time limits")
struct TimeLimitChangeTests {
    @Test(
        "Limits outside a day, and unknown days, are refused",
        arguments: [
            (["minutes_per_day": 1441], "1440"), (["minutes_per_day": -1], "1440"),
            (["allowed_time": ["Mon": 1441]], "1440"), (["allowed_time": ["Funday": 10]], "“Fun” isn't a day"),
        ] as [([String: JSONValue], String)]
    )
    func refuses(_ arguments: [String: JSONValue], _ expected: String) async throws {
        let router = EndpointRouter()
        let message = await inputCheck {
            try await InternetBox(connection: router).call(
                "mst.set", arguments.merging(["mac": "aa:bb:cc:dd:ee:ff"]) { $1 })
        }
        #expect(message?.contains(expected) == true, "\(message ?? "no input check")")
        #expect(await router.calls.isEmpty)
    }

    @Test("Days are named by their first three letters, and override the minutes per day")
    func days() async throws {
        let router = EndpointRouter()
        _ = try await InternetBox(connection: router).call(
            "mst.set",
            ["mac": "AA:BB:CC:DD:EE:FF", "minutes_per_day": 60, "allowed_time": ["saturday": 240, "Sun": 240]])
        let allowed = await router.calls.last?.parameters["allowedTime"]
        #expect(
            allowed == ["Mon": 60, "Tue": 60, "Wed": 60, "Thu": 60, "Fri": 60, "Sat": 240, "Sun": 240])
    }
}

@Suite("Devices")
struct DeviceChangeTests {
    @Test("A type the web UI doesn't offer is refused")
    func setTypeRefuses() async throws {
        let router = EndpointRouter()
        let message = await inputCheck {
            try await InternetBox(connection: router).devices.setType(key: "aa:bb:cc:dd:ee:ff", deviceType: "Computer")
        }
        #expect(message?.contains("“Computer” isn't one of the router's device types: generic, computer, ") == true)
        #expect(await router.calls.isEmpty)
    }

    @Test("A connected device isn't removed")
    func removeRefusesConnected() async throws {
        let router = EndpointRouter(["Devices.Device.AA:BB:CC:DD:EE:FF:get": ["status": ["Active": true]]])
        let message = await inputCheck {
            try await InternetBox(connection: router).devices.remove(mac: "aa:bb:cc:dd:ee:ff")
        }
        #expect(message?.hasPrefix("AA:BB:CC:DD:EE:FF is connected.") == true)
        #expect(await router.changes.isEmpty)
    }
}

/// A router with 5 and 2.4 GHz and a 2.4 GHz guest Wi-Fi, as in pyinternetbox's tests.
enum WiFiRouter {
    struct AccessPoint {
        var radio: String
        var band: String
        var ssid: String
        var password: String
    }

    static let wl0 = AccessPoint(radio: "wifi0_bcm", band: "5GHz", ssid: "Home", password: "Old-Password-1")
    static let wl1 = AccessPoint(radio: "wifi1_bcm", band: "2.4GHz", ssid: "Home", password: "Old-Password-1")
    static let wlguest2 = AccessPoint(
        radio: "wifi1_bcm", band: "2.4GHz", ssid: "Visitors", password: "Guest-Password-1")

    /// A `getMIBs` answer. Like the router's, the access points' radios are in "base".
    static func mibs(_ accessPoints: [String: AccessPoint], mode: String = "WPA2-WPA3-Personal") -> JSONValue {
        var vaps: [String: JSONValue] = [:]
        var radios: [String: JSONValue] = [:]
        var base: [String: JSONValue] = [:]
        for (name, accessPoint) in accessPoints {
            let security: JSONValue = [
                "KeyPassPhrase": .string(accessPoint.password), "WEPKey": "", "ModeEnabled": .string(mode),
            ]
            vaps[name] = [
                "SSID": .string(accessPoint.ssid), "SSIDAdvertisementEnabled": true, "RadioReference": "",
                "Security": security, "VAPStatus": "Up", "ActiveAssociatedDeviceNumberOfEntries": 2,
            ]
            let channel: JSONValue = accessPoint.band == "5GHz" ? 36 : 6
            radios[accessPoint.radio] = ["OperatingFrequencyBand": .string(accessPoint.band), "Channel": channel]
            base[name] = ["LLIntf": .object([accessPoint.radio: ["Name": .string(accessPoint.radio)]])]
        }
        return ["status": ["wlanvap": .object(vaps), "wlanradio": .object(radios), "base": .object(base)]]
    }

    static func router(
        lan: JSONValue? = nil, combined: Bool = false, replies: [String: [EndpointRouter.Reply]] = [:]
    ) -> EndpointRouter {
        EndpointRouter(
            [
                "NeMo/Intf/lan:getMIBs": lan ?? mibs(["wl0": wl0, "wl1": wl1]),
                // The guest interface also lists the 5 GHz access point.
                "NeMo/Intf/guest:getMIBs": mibs(["wlguest2": wlguest2, "wl0": wl0]),
                "NMC/Wifi:get": [
                    "status": .null, "data": ["Enable": true, "ConfigurationMode": .bool(combined), "WPSEnable": true],
                ],
                "SSW/DataElements/Network/SSID:get": [
                    "status": [
                        "priv5g": ["Band": "5", "PersistentEnable": true],
                        "priv6g": ["Band": "6", "PersistentEnable": true],
                        "guest6g": ["Band": "6", "PersistentEnable": false],
                    ]
                ],
            ],
            replies: replies)
    }
}

@Suite("Wi-Fi networks")
struct WiFiChangeTests {
    @Test(
        "Changes the web UI would refuse are refused before anything changes",
        arguments: [
            ([:], "Nothing to change"),
            (["visible": false, "band": "6GHz"], "This router has no 6 GHz Wi-Fi network."),
            (["visible": false, "band": "60GHz"], "The band must be “2.4GHz”, “5GHz” or “6GHz”, not “60GHz”."),
            (["ssid": "x"], "must be 2 to 32"),
            (["ssid": .string(String(repeating: "a", count: 33))], "must be 2 to 32"),
            (["ssid": "Café"], "must be 2 to 32"),
            (["ssid": " Home"], "must not start or end with a space"),
            (["ssid": "Visitors"], "The Wi-Fi name must be different from the guest Wi-Fi name."),
            (["password": "Short-1"], "must be 12 to 63"),
            (["password": "Ünicode-Password-1"], "must be 12 to 63"),
            (
                ["password": "no-upper-case-1"],
                "must contain a lower-case letter, an upper-case letter, a digit and a symbol"
            ),
            (["password": "NoSymbolsHere1"], "must contain a lower-case letter"),
            (["password": "Guest-Password-1"], "The Wi-Fi password must be different from the guest Wi-Fi password."),
            (
                ["password": "New-Password-2", "band": "5GHz"],
                "The 5 GHz and 2.4 GHz networks would have the same name but different passwords."
            ),
        ] as [([String: JSONValue], String)]
    )
    func refuses(_ arguments: [String: JSONValue], _ expected: String) async throws {
        let router = WiFiRouter.router()
        let message = await inputCheck { try await InternetBox(connection: router).call("wifi.set_network", arguments) }
        #expect(message?.contains(expected) == true, "\(message ?? "no input check")")
        if let password = arguments["password"]?.stringValue {
            #expect(message?.contains(password) == false, "The message shows the password.")
        }
        #expect(await router.changes.isEmpty)
    }

    @Test("A single band needs bands with their own settings")
    func bandNeedsSeparateSettings() async throws {
        let router = WiFiRouter.router(combined: true)
        let message = await inputCheck {
            try await InternetBox(connection: router).wifi.setNetwork(visible: false, band: .fiveGHz)
        }
        #expect(message?.contains("share their settings") == true)
        #expect(await router.changes.isEmpty)
    }

    @Test("A band the router doesn't have")
    func missingBand() async throws {
        let router = WiFiRouter.router(lan: WiFiRouter.mibs(["wl1": WiFiRouter.wl1]))
        let message = await inputCheck {
            try await InternetBox(connection: router).wifi.setNetwork(visible: false, band: .fiveGHz)
        }
        #expect(message == "This router has no 5 GHz Wi-Fi network.")
        #expect(await router.changes.isEmpty)
    }

    @Test("No password without encryption")
    func noPasswordWithoutEncryption() async throws {
        let router = WiFiRouter.router(
            lan: WiFiRouter.mibs(["wl0": WiFiRouter.wl0, "wl1": WiFiRouter.wl1], mode: "None"))
        let message = await inputCheck {
            try await InternetBox(connection: router).wifi.setNetwork(password: "New-Password-2")
        }
        #expect(message?.contains("has no encryption") == true)
        #expect(await router.changes.isEmpty)
    }

    @Test("Current values are written back without checks")
    func currentValuesSkipChecks() async throws {
        // A password the web UI would refuse today, e.g. set before the rules got stricter.
        var weak = WiFiRouter.wl1
        weak.password = "weak"
        var weak5 = WiFiRouter.wl0
        weak5.password = "weak"
        let router = WiFiRouter.router(lan: WiFiRouter.mibs(["wl0": weak5, "wl1": weak]))
        try await InternetBox(connection: router).wifi.setNetwork(ssid: "Home", password: "weak")
        #expect(
            await router.changes.map(\.endpoint).filter { $0.hasSuffix(":setWLANConfig") }.sorted() == [
                "NeMo/Intf/wl0:setWLANConfig", "NeMo/Intf/wl1:setWLANConfig",
            ])
    }

    @Test("The 6 GHz network's errors are ignored, as in the web UI")
    func sixGHzErrorsIgnored() async throws {
        let router = WiFiRouter.router(replies: [
            "SSW/DataElements/Network/SSID/priv6g:set": [.failure(httpStatus: 500)]
        ])
        try await InternetBox(connection: router).wifi.setNetwork(visible: false, band: .fiveGHz)
        let changes = await router.changes
        #expect(
            changes.map(\.endpoint).sorted() == [
                "NeMo/Intf/wl0:setWLANConfig", "SSW/DataElements/Network/SSID/priv6g:set",
            ])
        let save = changes.first { $0.endpoint == "NeMo/Intf/wl0:setWLANConfig" }
        #expect(save?.parameters["mibs"]?["wlanvap"]?["wl0"]?["SSIDAdvertisementEnabled"] == false)
        #expect(changes.first { $0.endpoint.hasSuffix("priv6g:set") }?.parameters["PassPhrase"] == "Old-Password-1")
    }

    @Test("All bands are saved at once, as in the web UI: a refusal is an error, and the other bands keep the change")
    func routerRefuses() async throws {
        let refused = WiFiRouter.router(replies: ["NeMo/Intf/wl0:setWLANConfig": [.json(["status": false])]])
        let message = await inputCheck { try await InternetBox(connection: refused).wifi.setNetwork(ssid: "Home2") }
        #expect(message == "The router didn't accept the Wi-Fi settings (wl0).")
        #expect(
            await refused.changes.map(\.endpoint).sorted() == [
                "NeMo/Intf/wl0:setWLANConfig", "NeMo/Intf/wl1:setWLANConfig",
                "SSW/DataElements/Network/SSID/priv6g:set",
            ])

        let reasons = WiFiRouter.router(replies: [
            "NeMo/Intf/wl1:setWLANConfig": [.json(["status": .null, "errors": [["description": "Invalid value"]]])]
        ])
        let error = await #expect(throws: RouterError.self) {
            try await InternetBox(connection: reasons).wifi.setNetwork(ssid: "Home2")
        }
        guard case .rejected(_, let found)? = error else {
            Issue.record("Not the router's refusal: \(String(describing: error))")
            return
        }
        #expect(found.map(\.description) == ["Invalid value"])
        #expect(await reasons.changes.count == 3)
    }

    @Test("The bands' saves and the 6 GHz copy are sent at once, not one after the other")
    func savedAtOnce() async throws {
        // Each change waits for the others: sent one after the other, only one would wait at a time.
        let router = GatedRouter(waitingFor: 3, base: WiFiRouter.router())
        try await InternetBox(connection: router).wifi.setNetwork(ssid: "Home2")
        #expect(await router.mostAtOnce == 3)
    }

    @Test(
        "Guest Wi-Fi changes the web UI would refuse are refused",
        arguments: [
            ([:], "Nothing to change"),
            (["ssid": "Home"], "The guest Wi-Fi name must be different from the Wi-Fi name."),
            (["password": "Old-Password-1"], "The guest Wi-Fi password must be different from the Wi-Fi password."),
            (["password": "weak"], "The guest Wi-Fi password must be 12 to 63"),
        ] as [([String: JSONValue], String)]
    )
    func guestRefuses(_ arguments: [String: JSONValue], _ expected: String) async throws {
        let router = WiFiRouter.router()
        let message = await inputCheck {
            try await InternetBox(connection: router).call("wifi.set_guest_network", arguments)
        }
        #expect(message?.hasPrefix(expected) == true, "\(message ?? "no input check")")
        #expect(await router.changes.isEmpty)
    }

    @Test("A router without a guest Wi-Fi")
    func noGuestNetwork() async throws {
        let lan = WiFiRouter.mibs(["wl0": WiFiRouter.wl0, "wl1": WiFiRouter.wl1])
        let router = WiFiRouter.router(lan: lan, replies: ["NeMo/Intf/guest:getMIBs": [.json(lan)]])
        let message = await inputCheck {
            try await InternetBox(connection: router).wifi.setGuestNetwork(ssid: "Friends")
        }
        #expect(message == "This router has no guest Wi-Fi network.")
    }

    @Test("A password given in the wrong shape isn't shown")
    func wrongShapedPassword() async throws {
        let router = WiFiRouter.router()
        let message = await inputCheck {
            try await InternetBox(connection: router).call("wifi.set_network", ["password": 987_654_321_012])
        }
        #expect(message == "wifi.set_network: password must be text or null, got <hidden>.")
        #expect(await router.calls.isEmpty)
    }
}

@Suite("Wi-Fi radios")
struct RadioChangeTests {
    @Test(
        "Channels and widths the web UI doesn't offer are refused before anything changes",
        arguments: [
            ("wifi.set_channel", ["band": "6GHz", "channel": 37], "This router has no 6 GHz Wi-Fi network."),
            (
                "wifi.set_channel", ["band": "6GHz", "channel": "auto", "bandwidth": "320MHz"],
                "The 6 GHz channel width must be “80MHz”, “160MHz” or “Auto”, not “320MHz”."
            ),
            (
                "wifi.set_channel", ["band": "5GHz", "channel": 36, "bandwidth": "40MHz"],
                "The 5 GHz channel width must be “80MHz” or “Auto”, not “40MHz”."
            ),
            (
                "wifi.set_channel", ["band": "2.4GHz", "channel": "auto", "bandwidth": "80MHz"],
                "The 2.4 GHz channel width must be “20MHz” or “40MHz”, not “80MHz”."
            ),
            (
                "wifi.set_channel", ["band": "5GHz", "channel": 140],
                "The 5 GHz channel must be automatic or one of 36, 40, 44, 48, 52, 56, 60, 64, 100, 104, 108, 112, not 140."
            ),
            (
                "wifi.set_channel", ["band": "2.4GHz", "channel": 14],
                "The 2.4 GHz channel must be automatic or one of 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, not 14."
            ),
            (
                "wifi.set_channel", ["band": "2.4GHz", "channel": "6"],
                "wifi.set_channel: channel must be a whole number or “auto”, got \"6\"."
            ),
            (
                "wifi.set_channel", ["band": "2.4GHz", "channel": true],
                "wifi.set_channel: channel must be a whole number or “auto”, got true."
            ),
            (
                "wifi.search_channel", ["band": "2.4GHz"],
                "The 2.4 GHz channel is set by hand (channel 6). Let the router choose it first."
            ),
        ] as [(String, [String: JSONValue], String)]
    )
    func refuses(_ function: String, _ arguments: [String: JSONValue], _ expected: String) async throws {
        let router = WiFiRouter.router()
        let message = await inputCheck { try await InternetBox(connection: router).call(function, arguments) }
        #expect(message == expected)
        #expect(await router.changes.isEmpty)
    }

    @Test("The channels a band takes: on 5 GHz the web UI's, on 2.4 and 6 GHz the radio's, or else 1 to 13 on 2.4 GHz")
    func channels() {
        #expect(InternetBox.WiFi.channels(.fiveGHz, possible: [36, 140]) == InternetBox.WiFi.fiveGHzChannels)
        #expect(InternetBox.WiFi.channels(.twoPointFourGHz, possible: [1, 6, 11]) == [1, 6, 11])
        #expect(InternetBox.WiFi.channels(.twoPointFourGHz, possible: []) == Array(1...13))
        #expect(InternetBox.WiFi.channels(.sixGHz, possible: [5, 37]) == [5, 37])
        #expect(InternetBox.WiFi.channels(.sixGHz, possible: []).isEmpty)
        #expect(InternetBox.WiFi.channelWidths(.sixGHz) == ["80MHz", "160MHz", "Auto"])
    }

    @Test("A radio's channels are the whole numbers in its PossibleChannels, as pyinternetbox reads them")
    func possibleChannels() {
        #expect(InternetBox.WiFi.channels(in: "1,2, 3,,x,-4,+5,13") == [1, 2, 3, 13])
        #expect(InternetBox.WiFi.channels(in: 6) == [6])
        #expect(InternetBox.WiFi.channels(in: "").isEmpty)
        #expect(InternetBox.WiFi.channels(in: 0).isEmpty)
        #expect(InternetBox.WiFi.channels(in: nil).isEmpty)
    }

    @Test("Band steering needs the same name and password on both bands; the guest Wi-Fi's don't count")
    func steering() async throws {
        var wl1 = WiFiRouter.wl1
        wl1.password = "Other-Password-2"
        let lan = WiFiRouter.mibs(["wl0": WiFiRouter.wl0, "wl1": wl1])
        let router = WiFiRouter.router(lan: lan)
        let message = await inputCheck { try await InternetBox(connection: router).wifi.setSteeringEnabled(true) }
        #expect(message?.hasPrefix("Band steering only works if the 2.4 and 5 GHz networks") == true)
        #expect(await router.changes.isEmpty)

        let same = WiFiRouter.router()
        try await InternetBox(connection: same).wifi.setSteeringEnabled(true)
        #expect(await same.changes.map(\.endpoint) == ["SSW/Steering:set"])
    }
}

@Suite("VPN devices")
struct WireGuardChangeTests {
    static let client = "WireGuard/Server/default/Client"
    static let configuration =
        "[Interface]\nPrivateKey = cHJpdmF0ZS1rZXk=\nAddress = 10.0.1.3/32\nDNS = 192.168.1.1\n\n"
        + "[Peer]\nPublicKey = cHVibGljLWtleQ==\nAllowedIPs = 0.0.0.0/0\nEndpoint = 203.0.113.5:51820\n"

    /// A router with WireGuard, its server off and a VPN device "laptop".
    static func router(
        enabled: Bool = true, publicIP: String = "203.0.113.5", replies: [String: [EndpointRouter.Reply]] = [:]
    ) -> EndpointRouter {
        EndpointRouter(
            [
                "WireGuard:_get": ["status": ["WireGuard.": ["Enable": .bool(enabled), "Status": "Enabled"]]],
                "WireGuard/Server:_get": [
                    "status": ["WireGuard.Server.1.": ["Alias": "default", "Enable": false], "WireGuard.Server.": [:]]
                ],
                "\(client):_get": [
                    "status": [
                        "WireGuard.Server.1.Client.1.": ["Alias": "laptop", "Enable": true, "IntranetAccess": true],
                        "WireGuard.Server.1.Client.": [:],
                    ]
                ],
                "NMC:getLANIP": ["status": .null, "data": ["Address": "192.168.1.1"]],
                "NMC:getWANStatus": ["status": true, "data": ["IPAddress": .string(publicIP)]],
                "\(client)/phone:GeneratePrivateKeyAndGetQRConfig": ["status": .string(configuration)],
            ],
            replies: replies)
    }

    @Test(
        "Adding a VPN device is refused before anything changes",
        arguments: [
            (["name": "ph"], [:], "The VPN device's name must be 3 to 16 letters"),
            (["name": .string(String(repeating: "x", count: 17))], [:], "The VPN device's name must be"),
            (["name": "1phone"], [:], "The VPN device's name must be"),
            (["name": "_phone"], [:], "The VPN device's name must be"),
            (["name": "my phone"], [:], "The VPN device's name must be"),
            (["name": "laptop"], [:], "There's already a VPN device named “laptop”."),
            (["endpoint": "my home"], [:], "Where the VPN device finds the router must be an IPv4 address"),
            (["endpoint": "-home.ddns.net"], [:], "Where the VPN device finds the router must be"),
            ([:], ["enabled": false], "WireGuard is turned off on this router"),
            ([:], ["public_ip": "0.0.0.0"], "The router has no public IPv4 address."),
            ([:], ["public_ip": ""], "The router has no public IPv4 address."),
        ] as [([String: JSONValue], [String: JSONValue], String)]
    )
    func addRefuses(_ arguments: [String: JSONValue], _ setup: [String: JSONValue], _ expected: String) async throws {
        let router = Self.router(
            enabled: setup["enabled"]?.boolValue ?? true, publicIP: setup["public_ip"]?.stringValue ?? "203.0.113.5")
        let message = await inputCheck {
            try await InternetBox(connection: router).call(
                "wireguard.add_client", ["name": "phone"].merging(arguments) { $1 })
        }
        #expect(message?.hasPrefix(expected) == true, "\(message ?? "no input check")")
        #expect(await router.changes.isEmpty)
    }

    @Test("A new VPN device's configuration, with the router's public address")
    func addWithPublicAddress() async throws {
        let router = Self.router()
        let answer = try await InternetBox(connection: router).wireguard.addClient(name: "phone")
        #expect(answer.status == .string(Self.configuration))
        let changes = await router.changes
        #expect(changes.map(\.endpoint).first == "\(Self.client):_add")
        #expect(changes.first?.parameters["parameters"]?["ExtraData"] == "203.0.113.5;192.168.1.1")
    }

    @Test("A new VPN device's configuration finds the router by the name given")
    func addWithHostName() async throws {
        let router = Self.router()
        let answer = try await InternetBox(connection: router).wireguard.addClient(
            name: "phone", endpoint: "myhome.ddns.net", intranetAccess: false)
        #expect(
            answer.status?.stringValue
                == Self.configuration.replacingOccurrences(
                    of: "Endpoint = 203.0.113.5:51820", with: "Endpoint = myhome.ddns.net:51820"))
        let changes = await router.changes
        #expect(changes.prefix(2).map(\.endpoint) == ["\(Self.client):_add", "\(Self.client)/phone:_set"])
        #expect(changes.first?.parameters["parameters"]?["ExtraData"] == "myhome.ddns.net;192.168.1.1")
        #expect(changes.dropFirst().first?.parameters["parameters"] == ["Enable": true, "IntranetAccess": false])
        #expect(await !router.endpoints.contains("NMC:getWANStatus"))
    }

    @Test(
        "A VPN device added before an error is deleted again",
        arguments: [
            ("GeneratePrivateKeyAndGetQRConfig", EndpointRouter.Reply.json(["status": .null]), true),
            ("GeneratePrivateKeyAndGetQRConfig", .json(["status": "error"]), true),
            ("_set", .failure(httpStatus: 500), false),
        ] as [(String, EndpointRouter.Reply, Bool)]
    )
    func addDeletesAgain(_ function: String, _ reply: EndpointRouter.Reply, _ isInputCheck: Bool) async throws {
        let router = Self.router(replies: ["\(Self.client)/phone:\(function)": [reply]])
        let error = await #expect(throws: RouterError.self) {
            try await InternetBox(connection: router).wireguard.addClient(name: "phone")
        }
        if case .invalidInput? = error {
            #expect(isInputCheck)
        } else {
            #expect(!isInputCheck)
        }
        #expect(await router.changes.last?.endpoint == "\(Self.client)/phone:_del")
    }

    @Test(
        "Changing a VPN device needs one that exists", arguments: ["wireguard.set_client", "wireguard.delete_client"])
    func unknownClient(_ function: String) async throws {
        let router = Self.router()
        let arguments: [String: JSONValue] = function == "wireguard.set_client" ? ["enabled": false] : [:]
        let message = await inputCheck {
            try await InternetBox(connection: router).call(function, ["name": "tablet"].merging(arguments) { $1 })
        }
        #expect(message == "There's no VPN device named “tablet”. The VPN devices are: “laptop”.")
        #expect(await router.changes.isEmpty)
    }

    @Test("Nothing to change")
    func setClientWithoutChanges() async throws {
        let router = Self.router()
        let message = await inputCheck { try await InternetBox(connection: router).wireguard.setClient(name: "laptop") }
        #expect(message?.hasPrefix("Nothing to change") == true)
        #expect(await router.calls.isEmpty)
    }

    @Test("The server switch needs WireGuard")
    func serverWithoutWireGuard() async throws {
        let router = Self.router(enabled: false)
        let message = await inputCheck { try await InternetBox(connection: router).wireguard.setServerEnabled(true) }
        #expect(message == "WireGuard is turned off on this router, so it has no VPN.")
        #expect(await router.changes.isEmpty)
    }

    @Test("The server isn't turned on while port forwarding sends its port to a device (08 › H23)")
    func serverPortTaken() async throws {
        let rules: JSONValue = [
            "status": [
                "webui_wireguard": [
                    "Id": "webui_wireguard", "Description": "wireguard", "Origin": "webui", "Enable": true,
                    "Protocol": "17", "ExternalPort": "51820", "DestinationIPAddress": "192.168.1.30",
                ],
                "webui_web": [
                    "Id": "webui_web", "Description": "web", "Origin": "webui", "Enable": true, "Protocol": "6",
                    "ExternalPort": "51820", "DestinationIPAddress": "192.168.1.31",
                ],
            ]
        ]
        let router = Self.router(replies: ["Firewall:getPortForwarding": [.json(rules)]])
        let message = await inputCheck { try await InternetBox(connection: router).wireguard.setServerEnabled(true) }
        #expect(
            message
                == "The VPN needs UDP port 51820, but port forwarding sends it to a device: “wireguard” to 192.168.1.30. The router doesn't reliably refuse this: the VPN or the rule may stop working without an error. Turn the rule off first."
        )
        #expect(await router.changes.isEmpty)

        // The server's own port.
        let otherPort = Self.router(replies: [
            "Firewall:getPortForwarding": [.json(rules)],
            "WireGuard/Server:_get": [
                .json(["status": ["WireGuard.Server.1.": ["Alias": "default", "Enable": false, "ListenPort": 51821]]])
            ],
        ])
        try await InternetBox(connection: otherPort).wireguard.setServerEnabled(true)
        #expect(await otherPort.changes.map(\.endpoint) == ["WireGuard/Server/default:_set"])

        // Turning it off doesn't look.
        let off = Self.router(replies: ["Firewall:getPortForwarding": [.json(rules)]])
        try await InternetBox(connection: off).wireguard.setServerEnabled(false)
        #expect(await off.endpoints == ["WireGuard:_get", "WireGuard/Server/default:_set"])
    }
}

@Suite("Port forwarding")
struct PortForwardingChangeTests {
    static func router(vpnOn: Bool) -> EndpointRouter {
        func rule(
            _ id: String, _ description: String, origin: String = "webui", _ protocols: String, _ port: String
        )
            -> JSONValue
        {
            [
                "Id": .string(id), "Description": .string(description), "Origin": .string(origin), "Enable": false,
                "Protocol": .string(protocols), "ExternalPort": .string(port), "InternalPort": .string(port),
                "DestinationIPAddress": "192.168.1.30", "SourceInterface": "data", "SourcePrefix": "",
            ]
        }
        return EndpointRouter([
            "Firewall:getPortForwarding": [
                "status": [
                    "internal_toolkit": rule("internal_toolkit", "internal_toolkit", origin: "internal", "6", "29351"),
                    "webui_wireguard": rule("webui_wireguard", "wireguard", "17", "51820"),
                    "webui_xbox": rule("webui_xbox", "console", "6,17", "3074"),
                    "webui_playstation": rule("webui_playstation", "console", "6", "9308"),
                ]
            ],
            "WireGuard:_get": ["status": ["WireGuard.": ["Enable": true, "Status": "Enabled"]]],
            "WireGuard/Server:_get": [
                "status": ["WireGuard.Server.1.": ["Alias": "default", "Enable": .bool(vpnOn), "ListenPort": 51820]]
            ],
        ])
    }

    @Test("A rule that would send the VPN's port to a device isn't turned on while the VPN is on (08 › H23)")
    func vpnPort() async throws {
        let router = Self.router(vpnOn: true)
        let message = await inputCheck {
            try await InternetBox(connection: router).firewall.enablePortForwarding(name: "wireguard")
        }
        #expect(
            message
                == "The VPN is on and needs UDP port 51820, so port forwarding can't send it to a device. Forward only TCP, or another port, or turn off the VPN first."
        )
        #expect(await router.changes.isEmpty)

        let vpnOff = Self.router(vpnOn: false)
        try await InternetBox(connection: vpnOff).firewall.enablePortForwarding(name: "wireguard")
        let changes = await vpnOff.changes
        #expect(changes.map(\.endpoint) == ["Firewall:setPortForwarding", "Firewall:commit"])
        #expect(changes.first?.parameters["id"] == "webui_wireguard")
        #expect(changes.first?.parameters["enable"] == true)
    }

    @Test(
        "Rules the web page doesn't show, several with the same name, and none",
        arguments: [
            (
                "internal_toolkit",
                "The router's web page doesn't show the port forwarding rule “internal_toolkit”: it wasn't made there or by a device itself (its origin is “internal”)."
            ),
            (
                "console",
                "Several port forwarding rules are called “console”. Give the ID of one of them: “webui_playstation”, “webui_xbox”."
            ),
            (
                "printer",
                "There's no port forwarding rule called “printer”. The rules are: “console”, “wireguard”, “console”."
            ),
        ]
    )
    func refuses(_ name: String, _ expected: String) async throws {
        let router = Self.router(vpnOn: true)
        let message = await inputCheck {
            try await InternetBox(connection: router).firewall.enablePortForwarding(name: name, enable: false)
        }
        #expect(message == expected)
        #expect(await router.changes.isEmpty)
    }

    @Test("A new rule may not send the VPN's port to a device while the VPN is on, unless it's TCP only or off")
    func newRuleForTheVPNsPort() async throws {
        let router = Self.router(vpnOn: true)
        let firewall = InternetBox(connection: router).firewall
        let message = await inputCheck {
            try await firewall.setPortForwarding(
                name: "wg", destinationIP: "192.168.1.30", externalPort: "51800-51900", protocol: .udp)
        }
        #expect(
            message
                == "The VPN is on and needs UDP port 51820, so port forwarding can't send it to a device. Forward only TCP, or another port, or turn off the VPN first."
        )
        #expect(await router.changes.isEmpty)

        try await firewall.setPortForwarding(
            name: "wg", destinationIP: "192.168.1.30", externalPort: "51820", protocol: .tcp)
        try await firewall.setPortForwarding(
            name: "wg", destinationIP: "192.168.1.30", externalPort: "51820", protocol: .both, enabled: false)
        let changes = await router.changes
        #expect(
            changes.map(\.endpoint) == [
                "Firewall:setPortForwarding", "Firewall:commit", "Firewall:setPortForwarding", "Firewall:commit",
            ])
        #expect(changes.first?.parameters["internalPort"] == "51820", "the external port")
    }

    @Test("A range of ports goes to one port on the device, or to the same range")
    func internalPort() async throws {
        let router = Self.router(vpnOn: false)
        let firewall = InternetBox(connection: router).firewall
        let message = await inputCheck {
            try await firewall.setPortForwarding(
                name: "games", destinationIP: "192.168.1.40", externalPort: "27015-27030", internalPort: "28000-28015")
        }
        #expect(
            message == "Forward a range of ports to one port on the device, or to the same range, not to “28000-28015”."
        )
        #expect(await router.calls.isEmpty)

        for port in ["27015", "27015-27030", ""] {
            try await firewall.setPortForwarding(
                name: "games", destinationIP: "192.168.1.40", externalPort: "27015-27030", internalPort: port,
                protocol: .tcp)
        }
        let sent = await router.changes.filter { $0.endpoint == "Firewall:setPortForwarding" }
        #expect(sent.map { $0.parameters["internalPort"] } == ["27015", "27015-27030", "27015-27030"])
    }

    @Test(
        "Levels and protocols by Python's names",
        arguments: [
            ("firewall.set_level", ["level": "Off"]), ("firewall.set_ipv6_level", ["level": "Low"]),
            ("firewall.set_level", ["level": "high"]),
            (
                "firewall.set_port_forwarding",
                ["name": "ping", "destination_ip": "192.168.1.40", "external_port": "7", "protocol": "icmp"]
            ),
            (
                "firewall.set_port_forwarding",
                ["name": "ping", "destination_ip": "192.168.1.40", "external_port": true]
            ),
        ] as [(String, JSONValue)]
    )
    func names(_ function: String, _ arguments: JSONValue) async throws {
        let router = EndpointRouter()
        let message = await inputCheck {
            try await InternetBox(connection: router).call(function, arguments.objectValue ?? [:])
        }
        #expect(message != nil)
        #expect(await router.calls.isEmpty)
    }

    @Test("Ports given as numbers, as Python takes them")
    func portNumbers() async throws {
        let router = Self.router(vpnOn: false)
        _ = try await InternetBox(connection: router).call(
            "firewall.set_port_forwarding",
            [
                "name": "web", "destination_ip": "192.168.1.30", "external_port": 8080, "internal_port": 80,
                "protocol": "tcp",
            ])
        let sent = try #require(await router.changes.first)
        #expect(sent.parameters["externalPort"] == "8080")
        #expect(sent.parameters["internalPort"] == "80")
    }
}

@Suite("DNS servers for devices")
struct DNSChangeTests {
    @Test(
        "Addresses as the router keeps them",
        arguments: [
            ([], .ipv4, ""),
            (["1.1.1.1", " 9.9.9.9 "], .ipv4, "1.1.1.1,9.9.9.9"),
            (["192.168.1.53"], .ipv4, "192.168.1.53"),
            (["2606:4700:4700:0:0:0:0:1111", "2620:FE::FE"], .ipv6, "2606:4700:4700::1111,2620:fe::fe"),
            (["2001:db8:0:0:1:0:0:1"], .ipv6, "2001:db8::1:0:0:1"),
            (["2001:0db8:0000:0000:0000:0000:0000:0001"], .ipv6, "2001:db8::1"),
            (["2001:db8:1:2:3:4:0:5"], .ipv6, "2001:db8:1:2:3:4:0:5"),
            (["::"], .ipv6, "::"),
            (["fd00::"], .ipv6, "fd00::"),
        ] as [([String], InternetBox.DNS.Version, String)]
    )
    func joined(_ servers: [String], _ version: InternetBox.DNS.Version, _ expected: String) throws {
        #expect(try InternetBox.DNS.checkedServers(servers, version: version) == expected)
    }

    @Test(
        "What the web page's fields refuse",
        arguments: [
            (["1.1.1.1", "9.9.9.9", "8.8.8.8"], .ipv4, "Give at most 2 DNS servers, not 3."),
            (["2606:4700:4700::1111"], .ipv4, "“2606:4700:4700::1111” isn't an IPv4 address."),
            (["dns.google"], .ipv4, "“dns.google” isn't an IPv4 address."),
            (["01.1.1.1"], .ipv4, "“01.1.1.1” isn't an IPv4 address."),
            (["1.1.1"], .ipv4, "“1.1.1” isn't an IPv4 address."),
            ([""], .ipv4, "“” isn't an IPv4 address."),
            (["1.1.1.1"], .ipv6, "“1.1.1.1” isn't an IPv6 address."),
            (["fe80::1%en0"], .ipv6, "“fe80::1%en0” isn't an IPv6 address."),
            (["2001:db8::1::2"], .ipv6, "“2001:db8::1::2” isn't an IPv6 address."),
        ] as [([String], InternetBox.DNS.Version, String)]
    )
    func refused(_ servers: [String], _ version: InternetBox.DNS.Version, _ expected: String) async throws {
        let router = EndpointRouter()
        let function = version == .ipv4 ? "dns.set_device_servers" : "dns.set_device_servers_ipv6"
        let message = await inputCheck {
            try await InternetBox(connection: router).call(function, ["servers": .array(servers.map(JSONValue.string))])
        }
        #expect(message == expected)
        #expect(await router.calls.isEmpty)
    }

    @Test("The servers in an answer, in order")
    func list() {
        #expect(DeviceDNSServers.list(in: ["DNSServers": "", "Source": "User"]) == [])
        #expect(DeviceDNSServers.list(in: ["DNSServers": "1.1.1.1,9.9.9.9"]) == ["1.1.1.1", "9.9.9.9"])
        #expect(DeviceDNSServers.list(in: ["DNSServers": "2620:fe::fe, 2606:4700:4700::1111,"]).count == 2)
        #expect(DeviceDNSServers.list(in: [:]) == [])
    }
}

@Suite("Backups")
struct BackupTests {
    static let backup = Data("TmV0emxpIGdvbGRlbiB0ZXN0\nOiBub3QgYSBiYWNrdXAu\n".utf8)

    @Test("A backup is base 64 text; Windows' line endings become the router's")
    func checked() async throws {
        #expect(try InternetBox.NMC.checkedBackup(Self.backup) == Self.backup)
        let windows = Data("TmV0emxpIGdvbGRlbiB0ZXN0\r\nOiBub3QgYSBiYWNrdXAu\r\n".utf8)
        #expect(try InternetBox.NMC.checkedBackup(windows) == Self.backup)
        #expect(try InternetBox.NMC.checkedBackup(DemoRouter.backup) == DemoRouter.backup)
        let message =
            "This file isn't a backup of the router's settings. Use a file saved with Netzli or the router's web page."
        for file in [
            "Not a backup!\n", "", "  \n", "TmV0emxp=", "TmV0emxp==", "TQ=", "TQ", "=", "TQ==TQ==", "TQ==\nTWE=",
            "T===",
            "{\"status\": true}",
        ] {
            let refused = await inputCheck { try InternetBox.NMC.checkedBackup(Data(file.utf8)) }
            #expect(refused == message, "\(file)")
        }
    }

    @Test("A restore: sent as the router's file; only a page that says it worked confirms it")
    func restore() async throws {
        let success = "<script>parent.fire('sah:models:System:state', 'restore-success');</script>"
        let connection = ScriptedConnection(texts: [success])
        try await InternetBox(connection: connection).nmc.restore(Self.backup)
        let requests = await connection.requests
        #expect(
            requests == [.upload(path: "/restore", field: "restore", filename: "internetbox.cfg", data: Self.backup)])

        let unknown = await routerError {
            try await InternetBox(connection: ScriptedConnection(texts: ["<html>Login</html>"])).nmc.restore(
                Self.backup)
        }
        #expect(unknown?.kind == "unexpectedAnswer")

        let nothing = ScriptedConnection(texts: [])
        #expect(await inputCheck { try await InternetBox(connection: nothing).nmc.restore(Data("x".utf8)) } != nil)
        #expect(await nothing.requests.isEmpty, "a file that isn't a backup isn't sent")
    }
}

@Suite("Speed test")
struct SpeedTestTests {
    @Test("JSON in strings is decoded, at any depth")
    func nestedJSON() {
        let decode = InternetBox.SpeedTest.decodingNestedJSON
        #expect(decode(["status": "{\n\t\"event\":\t\"IDLE\"\n}"]) == ["status": ["event": "IDLE"]])
        #expect(decode([" [1, \"{\\\"a\\\": \\\"[2]\\\"}\"]"]) == [[1, ["a": [2]]]])
        // Other strings stay: not an object or a list, or not JSON.
        #expect(decode(["42", "\"text\"", "{not JSON", "", "null"]) == ["42", "\"text\"", "{not JSON", "", "null"])
    }

    @Test("The status, decoded")
    func status() async throws {
        let router = EndpointRouter([
            "\(InternetBox.SpeedTest.service):TestStatus": ["status": "{\n\t\"event\":\t\"IDLE\"\n}"]
        ])
        #expect(try await InternetBox(connection: router).call("speedtest.status") == ["status": ["event": "IDLE"]])
    }

    /// As the router reported them during a test, every 2 seconds (pyinternetbox's tests/test_mcp_server.py).
    static let statuses: [JSONValue] = [
        ["event": "PROGRESS_PING", "origin": "webui", "progress": 1, "time_remaining": 20, "current_value": 1.541],
        [
            "event": "PROGRESS_DOWNLOAD", "origin": "webui", "progress": 7, "time_remaining": 18.9,
            "current_value": 7809.79,
        ],
        [
            "event": "DOWNLOAD_DONE", "origin": "webui", "progress": 51, "time_remaining": 10, "average": 8005.82,
            "max": 8005.82,
        ],
        [
            "event": "PROGRESS_UPLOAD", "origin": "webui", "progress": 57, "time_remaining": 8.7,
            "current_value": 7977.57,
        ],
        [
            "event": "UPLOAD_DONE", "origin": "webui", "progress": 100, "time_remaining": 0, "average": 7662.22,
            "max": 7662.22,
        ],
        ["event": "IDLE"],
    ]

    @Test("A status: its part, whether the part is done, whether a test runs")
    func statusParts() {
        let statuses = Self.statuses.map(SpeedTestStatus.init(json:))
        #expect(statuses.map(\.phase) == [.ping, .download, .download, .upload, .upload, nil])
        #expect(statuses.map(\.isPhaseDone) == [false, false, true, false, true, false])
        #expect(statuses.map(\.isRunning) == [true, true, true, true, true, false])

        let download = statuses[1]
        #expect(download.event == "PROGRESS_DOWNLOAD")
        #expect(download.origin == "webui")
        #expect(download.progress == 7)
        #expect(download.timeRemaining == 18.9)
        #expect(download.currentValue == 7809.79)
        #expect(download.average == nil)
        #expect(statuses[2].average == 8005.82)
        #expect(statuses[2].maximum == 8005.82)

        // Without an event, no test runs; numbers in strings aren't numbers, as in server.py.
        let empty = SpeedTestStatus(json: [:])
        #expect(!empty.isRunning)
        #expect(empty.phase == nil)
        #expect(SpeedTestStatus(json: ["event": "PROGRESS_PING", "current_value": "1.5"]).currentValue == nil)
        #expect(SpeedTestStatus(json: ["event": "SOMETHING_ELSE"]).isRunning)
    }

    @Test("A whole test: the final averages, rounded to 0.1 (server.py: _note_speed)")
    func wholeTest() {
        var result = SpeedTestResult()
        for status in Self.statuses { result.note(SpeedTestStatus(json: status)) }
        #expect(result.pingMs == 1.5)
        #expect(result.downloadMbps == 8005.8)
        #expect(result.uploadMbps == 7662.2)
        #expect(result.finished == [.download, .upload])
        #expect(result.hasFinalSpeeds)
        #expect(!result.isEmpty)
    }

    @Test("A test followed from its middle: the last speeds measured, without the final averages")
    func followedTest() {
        var result = SpeedTestResult()
        for index in [0, 1, 3, 5] { result.note(SpeedTestStatus(json: Self.statuses[index])) }
        #expect(result.pingMs == 1.5)
        #expect(result.downloadMbps == 7809.8)
        #expect(result.uploadMbps == 7977.6)
        #expect(result.finished.isEmpty)
        #expect(!result.hasFinalSpeeds)
    }

    @Test("A part that's done doesn't change any more; statuses without a part change nothing")
    func donePartStays() {
        var result = SpeedTestResult()
        result.note(SpeedTestStatus(json: Self.statuses[2]))
        result.note(SpeedTestStatus(json: Self.statuses[1]))
        #expect(result.downloadMbps == 8005.8)
        #expect(SpeedTestResult().isEmpty)
        var nothing = SpeedTestResult()
        nothing.note(SpeedTestStatus(json: ["event": "SOMETHING_ELSE"]))
        nothing.note(SpeedTestStatus(json: ["event": "IDLE"]))
        #expect(nothing.isEmpty)
    }

    @Test("Results are kept as JSON")
    func resultCoding() throws {
        let result = SpeedTestResult(
            date: Date(timeIntervalSince1970: 1_800_000_000), pingMs: 1.5, downloadMbps: 8005.8, uploadMbps: 7662.2,
            finished: [.download, .upload])
        let decoded = try JSONDecoder().decode(SpeedTestResult.self, from: JSONEncoder().encode(result))
        #expect(decoded == result)
    }
}
