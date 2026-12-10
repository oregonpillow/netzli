import Foundation

extension InternetBox {
    /// Information about connected devices, network topology, and hardware (devices.py).
    public struct Devices: Sendable {
        let connection: any RouterConnection

        /// The types the web UI offers, which pick a device's icon (devices.py: DEVICE_TYPES). The router also sends
        /// types of its own, e.g. "iPhone", "Computer" or "Android Phone".
        public static let deviceTypes: [String] = [
            "generic", "computer", "laptop", "tv", "storage", "dect", "smartphone", "tablette", "ipad", "gameconsole",
            "printer", "avplayer", "chromecast", "wlan box", "starwifi5", "starwifi5pro", "imaging", "liveradio",
            "speaker", "sonos-speaker", "generic-speaker", "wireless repeater", "miscellaneous", "tv box",
            "tv box ip1800", "tv box ip2000", "tv box ip2300", "apple-tv", "dect repeater", "ethernet switch",
            "circle-camera", "camera", "video-camera", "homeplug", "swisscom smart switch", "ha-switch", "bulb",
            "lamp-1", "lamp-2", "lamp-3", "lamp-4", "lamp-5", "led-strip", "xmas-tree", "ule", "small-button",
            "netatmo-outdoor", "netatmo-additional", "netatmo-indoor", "coffee-maker", "fan", "gigaset",
            "motion-sensor", "heating", "smart-watch", "remote-control", "white-goods", "irobot", "square", "circle",
            "triangle",
        ]

        /// Device information such as model name, serial number, firmware version and uptime. Works without the
        /// password. (devices.py: info)
        public func info() async throws -> RouterAnswer {
            try await connection.call(Self.infoCall)
        }

        /// `info()`'s call, also discovery's check (02 › Discovery).
        static let infoCall = RouterCall.sysbus("DeviceInfo:get").withoutLogin()

        /// Detailed information about the devices: user agents, DNS records, network interfaces, hardware
        /// identifiers, bandwidth usage and more. 130 KB for 25 devices: use a filtering expression.
        ///
        /// - Parameters:
        ///   - expression: tags to search for, separated by "||", e.g. "lan and not self and not interface". nil
        ///     includes all main device tags.
        ///   - flags: e.g. "no_actions" or "full_links". nil leaves out actions.
        ///
        /// (devices.py: get)
        public func get(expression: String? = nil, flags: String? = nil) async throws -> RouterAnswer {
            try await connection.call(
                .ws("Devices", "get", ["expression": JSONValue(expression), "flags": JSONValue(flags)]))
        }

        /// The devices on the home network: name, addresses, type, and whether and how they're connected. 5 KB
        /// instead of `get()`'s 130 KB for 25 devices. The connection is the current or last one. Connected Wi-Fi
        /// devices also have their signal strength in dBm.
        ///
        /// Built from `get(expression: "lan and not self")`, like pyinternetbox, but typed: the app words the
        /// connection itself. (devices.py: summary)
        public func summary() async throws -> [DeviceSummary] {
            let answer = try await get(expression: "lan and not self")
            guard let devices = answer.status?.arrayValue else {
                throw RouterError.unexpectedAnswer("devices.summary: no device list in the answer.")
            }
            return devices.map(DeviceSummary.init(json:))
        }

        /// The internet traffic history: 100 samples, one every 10 s, with the counters of each internet interface,
        /// e.g. `veip0`. (devices.py: network_xt)
        public func networkXT() async throws -> RouterAnswer {
            try await connection.call(.ws("Devices.Device.HGW", "getEventLog", ["type": "network_xt"]))
        }

        /// The router's memory (RAM): `Total`, `Free`, and `Buffered` and `Cached`, which Linux uses for buffers and
        /// cached files and frees when needed, in KiB (`MemoryStatus`). `Total` is 1001700, about 1 GB, on an Internet
        /// Box 4.
        /// (devices.py: memory_status)
        public func memoryStatus() async throws -> RouterAnswer {
            try await connection.call(.sysbus("DeviceInfo/MemoryStatus:get"))
        }

        /// Renames a device, as shown in the web UI and in `get()`. The new name shows up within a second or so.
        ///
        /// - Parameters:
        ///   - key: the device's key: the MAC address for network devices (`Key` in `get()`).
        ///   - name: the new name.
        ///
        /// (devices.py: rename)
        @discardableResult
        public func rename(key: String, name: String) async throws -> RouterAnswer {
            try await connection.call(
                .ws("Devices.Device.\(Self.deviceKey(key))", "set", ["parameters": ["Name": .string(name)]]))
        }

        /// Sets a device's type, which picks its icon, like the device settings in the web UI. Like the web UI, it sets
        /// `DeviceType` instead of calling `setType`.
        ///
        /// - Parameters:
        ///   - key: the device's key: the MAC address for network devices (`Key` in `get()`).
        ///   - deviceType: one of the types the web UI offers (`deviceTypes`), e.g. "computer", "laptop",
        ///     "smartphone", "tablette" (a tablet), "tv", "printer", "gameconsole", "camera", "ha-switch" (a smart
        ///     plug), "bulb", "speaker" or "miscellaneous". Throws `invalidInput` for another one.
        ///
        /// (devices.py: set_type)
        @discardableResult
        public func setType(key: String, deviceType: String) async throws -> RouterAnswer {
            guard Self.deviceTypes.contains(deviceType) else {
                throw RouterError.invalidInput(
                    "“\(deviceType)” isn't one of the router's device types: \(Self.deviceTypes.joined(separator: ", "))."
                )
            }
            return try await connection.call(
                .ws("Devices.Device.\(Self.deviceKey(key))", "set", ["parameters": ["DeviceType": .string(deviceType)]])
            )
        }

        /// Removes a device that isn't connected from the device list, like the delete button in the web UI.
        ///
        /// As in the web UI, this also deletes the device's fixed IP address, internet access schedule and daily time
        /// limit. Unlike the web UI, which only looks at the home network's fixed IP addresses, it also deletes one on
        /// the guest Wi-Fi. If the device connects again, it shows up as a new device.
        ///
        /// - Parameter mac: the device's MAC address. Throws `invalidInput` if the device is connected: it would come
        ///   back straight away, without its settings.
        ///
        /// (devices.py: remove)
        @discardableResult
        public func remove(mac: String) async throws -> RouterAnswer {
            let mac = try MACAddress.normalized(mac)
            let device = try await connection.call(.ws("Devices.Device.\(mac)", "get"))
            if device.status?["Active"]?.isTruthy == true {
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "\(mac) is connected. Only devices that aren't connected can be removed: a connected one would come back straight away.",
                        bundle: .module)
                )
            }
            // The fixed IP addresses go first: deleting one after the device brings the device back.
            let dhcp = DHCP(connection: connection)
            for pool in DHCP.Pool.allCases {
                if DHCP.reserved(try await dhcp.staticLeases(pool: pool)).contains(mac) {
                    try await dhcp.deleteStaticLease(mac: mac, pool: pool)
                }
            }
            try await Scheduler(connection: connection).removeDeviceSchedule(mac: mac)
            let mst = MST(connection: connection)
            if try await mst.hasTimeLimit(mac: mac) {
                try await mst.delete(mac: mac)
            }
            return try await connection.call(.ws("Devices", "destroyDevice", ["key": .string(mac)]))
        }

        /// Wakes a device up with Wake-on-LAN. The device must support it and have it turned on.
        ///
        /// - Parameter mac: the device's MAC address.
        ///
        /// (devices.py: wake_on_lan)
        @discardableResult
        public func wakeOnLAN(mac: String) async throws -> RouterAnswer {
            try await connection.call(
                .sysbus(
                    "WOL:sendWakeOnLan",
                    [
                        "hostID": .string(MACAddress.normalized(mac)), "broadcast": true, "retries": 3,
                        "interval": 60_000,
                    ]))
        }

        /// Blocks a device's internet access, like the web UI's "Internet block" switch.
        ///
        /// This turns the device's parental controls on. A device without an access schedule gets one that blocks it
        /// all week. A device with a schedule (`Scheduler.setDeviceSchedule`) is only blocked when that schedule says
        /// so, and an override that allows access now (`Scheduler.overrideDeviceSchedule`) ends. Its daily time limit
        /// (`MST.set`) is turned on too, and created without a limit (1440 minutes a day) if it has none.
        ///
        /// - Parameter mac: the device's MAC address.
        /// - Returns: the device's schedule, as from `Scheduler.deviceSchedule(mac:)`. "value" is "Disable" while it's
        ///   blocked.
        ///
        /// (devices.py: block)
        @discardableResult
        public func block(mac: String) async throws -> RouterAnswer {
            try await setParentalControls(mac: mac, enable: true)
        }

        /// Restores a device's internet access, like turning off the web UI's "Internet block" switch.
        ///
        /// This turns off the device's access schedule and daily time limit. Both are kept, so `block(mac:)` brings
        /// them back.
        ///
        /// - Parameter mac: the device's MAC address.
        /// - Returns: the device's schedule, as from `Scheduler.deviceSchedule(mac:)` (`{"status": false}` if it has
        ///   none).
        ///
        /// (devices.py: unblock)
        @discardableResult
        public func unblock(mac: String) async throws -> RouterAnswer {
            try await setParentalControls(mac: mac, enable: false)
        }

        /// (devices.py: _set_parental_controls)
        func setParentalControls(mac: String, enable: Bool) async throws -> RouterAnswer {
            let mac = try MACAddress.normalized(mac)
            let scheduler = Scheduler(connection: connection)
            let mst = MST(connection: connection)
            let schedule = try await scheduler.deviceSchedule(mac: mac)
            if schedule.status?.isTruthy == true {
                let info = Scheduler.scheduleInfo(schedule)
                // An override that allows access (`Scheduler.overrideDeviceSchedule`) would keep the device unblocked.
                let allowedByOverride =
                    info["override"] == "Enable"
                    || (info["temporaryOverride"]?.isTruthy == true && info["value"] == "Enable")
                if enable && allowedByOverride {
                    try await scheduler.setOverride(mac: mac, access: .schedule)
                }
                try await scheduler.enableDeviceSchedule(mac: mac, enable: enable)
            } else if enable {
                try await scheduler.setDeviceSchedule(
                    mac: mac, blockedPeriods: [Schedule.Period(begin: 0, end: WeekTime.week)])
            }
            // Unblocking leaves devices without a time limit alone instead of creating a disabled one.
            if enable {
                try await mst.set(mac: mac, enable: true)
            } else if try await mst.hasTimeLimit(mac: mac) {
                try await mst.set(mac: mac, enable: false)
            }
            return try await scheduler.deviceSchedule(mac: mac)
        }

        /// A device's key: network devices are keyed by their MAC address in upper case; other keys, e.g. "ETH4", stay
        /// as they are. (devices.py: _device_key)
        static func deviceKey(_ key: String) -> String {
            (try? MACAddress.normalized(key)) ?? key
        }
    }
}
