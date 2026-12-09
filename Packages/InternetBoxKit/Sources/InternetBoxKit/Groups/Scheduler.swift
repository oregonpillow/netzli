import Foundation

extension InternetBox {
    /// Schedules: when devices' internet access is blocked (parental controls), and when the Wi-Fi is off
    /// (scheduler.py). Times are seconds since Monday 00:00 (03 › Quirks to keep).
    public struct Scheduler: Sendable {
        let connection: any RouterConnection

        /// The Wi-Fi schedule's ID, of the web UI's power settings: one schedule, "wl0", for all Wi-Fi networks.
        static let wifiSchedule: [String: JSONValue] = ["type": "WLAN", "ID": "wl0"]

        /// What `overrideDeviceSchedule` does to a device's internet access, whatever its schedule says.
        public enum Access: String, Sendable, Hashable, Codable, CaseIterable {
            case allow
            case block
            /// Follow the schedule again.
            case schedule

            /// The router's override for it. (scheduler.py: _OVERRIDES)
            var routerValue: String {
                switch self {
                case .allow: "Enable"
                case .block: "Disable"
                case .schedule: ""
                }
            }

            /// The access of Python's name, e.g. "allow". Throws `invalidInput` for another name.
            public init(checking name: String) throws {
                guard let access = Access(rawValue: name) else {
                    throw RouterError.invalidInput("Access must be “allow”, “block” or “schedule”, not “\(name)”.")
                }
                self = access
            }
        }

        /// Every schedule of a type, in one call (`Schedule.list(in:)`).
        ///
        /// - Parameter type: "ToD" for devices' internet access (parental controls), "WLAN" for the Wi-Fi's.
        ///
        /// (scheduler.py: complete_schedules)
        public func completeSchedules(type: String = "WLAN") async throws -> RouterAnswer {
            try await connection.call(.sysbus("Scheduler:getCompleteSchedules", ["type": .string(type)]))
        }

        /// A device's internet access schedule (parental controls), as a `Schedule`.
        ///
        /// In the answer, "value" is the current state: "Disable" while internet access is blocked. "override" is a
        /// lasting override and "temporaryOverride" whether one lasts until the schedule next changes. A device
        /// without a schedule answers `{"status": false}`.
        ///
        /// - Parameter mac: the device's MAC address. Throws `invalidInput` if it isn't one.
        ///
        /// (scheduler.py: device_schedule)
        public func deviceSchedule(mac: String) async throws -> RouterAnswer {
            let id = try MACAddress.normalized(mac)
            return try await connection.call(.sysbus("Scheduler:getSchedule", ["type": "ToD", "ID": .string(id)]))
        }

        /// Creates or replaces a device's internet access schedule (parental controls). It ends an override
        /// (`overrideDeviceSchedule`).
        ///
        /// - Parameters:
        ///   - mac: the device's MAC address.
        ///   - blockedPeriods: when internet access is blocked, in seconds since Monday 00:00 (0 to 604 800). A
        ///     period whose begin is after its end runs past Sunday midnight. `[]` never blocks; one period from 0 to
        ///     604 800 blocks all week.
        ///   - enable: whether the schedule is on.
        ///
        /// The router silently drops a period that runs past Sunday midnight, so it's split in two (03 › Quirks to
        /// keep). (scheduler.py: set_device_schedule)
        @discardableResult
        public func setDeviceSchedule(
            mac: String, blockedPeriods: [Schedule.Period], enable: Bool = true
        ) async throws -> RouterAnswer {
            let info: [String: JSONValue] = [
                "ID": .string(try MACAddress.normalized(mac)),
                "enable": .bool(enable),
                "base": "Weekly",
                "def": "Enable",
                "override": "",
                "schedule": Self.json(try Self.blockedPeriods(blockedPeriods)),
            ]
            return try await connection.call(.sysbus("Scheduler:addSchedule", ["type": "ToD", "info": .object(info)]))
        }

        /// Turns a device's internet access schedule on or off, keeping its periods.
        ///
        /// - Parameters:
        ///   - mac: the device's MAC address.
        ///   - enable: true to turn the schedule on, false to turn it off.
        ///
        /// (scheduler.py: enable_device_schedule)
        @discardableResult
        public func enableDeviceSchedule(mac: String, enable: Bool = true) async throws -> RouterAnswer {
            let id = try MACAddress.normalized(mac)
            return try await connection.call(
                .sysbus("Scheduler:enableSchedule", ["type": "ToD", "ID": .string(id), "enable": .bool(enable)]))
        }

        /// Allows or blocks a device's internet access now, whatever its schedule says, e.g. for one more evening.
        ///
        /// A lasting override stays until it's set back to `.schedule`, also when the schedule is turned off and on.
        /// `setDeviceSchedule` ends it, and so does `Devices.block(mac:)` if it allows access. The web UI doesn't show
        /// overrides.
        ///
        /// - Parameters:
        ///   - mac: the device's MAC address. The device needs a schedule that's on (`setDeviceSchedule`).
        ///   - access: allow or block internet access, or follow the schedule again.
        ///   - untilNextChange: override only until the schedule next switches the other way, e.g. allow until the
        ///     schedule next blocks the device. False: until set back to `.schedule`.
        /// - Returns: the device's schedule, as from `deviceSchedule(mac:)`. "value" is "Disable" while it's blocked.
        ///
        /// Throws `invalidInput` if the device has no schedule, or it's off, or `untilNextChange` is given with
        /// `.schedule`. (scheduler.py: override_device_schedule)
        @discardableResult
        public func overrideDeviceSchedule(
            mac: String, access: Access, untilNextChange: Bool = false
        ) async throws -> RouterAnswer {
            if untilNextChange && access == .schedule {
                throw RouterError.invalidInput(
                    "An override until the schedule next changes must allow or block access.")
            }
            let mac = try MACAddress.normalized(mac)
            let schedule = try await deviceSchedule(mac: mac)
            guard schedule.status?.isTruthy == true else {
                throw RouterError.invalidInput(
                    String(localized: "\(mac) has no internet access schedule. Set one first.", bundle: .module))
            }
            if access != .schedule && Self.scheduleInfo(schedule)["enable"]?.isTruthy != true {
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "The internet access schedule of \(mac) is off, so overriding it does nothing. Turn it on first.",
                        bundle: .module))
            }
            try await setOverride(mac: mac, access: access, untilNextChange: untilNextChange)
            return try await deviceSchedule(mac: mac)
        }

        /// (scheduler.py: _override)
        func setOverride(mac: String, access: Access, untilNextChange: Bool = false) async throws {
            if untilNextChange {
                _ = try await connection.call(
                    .sysbus(
                        "Scheduler:overrideState",
                        ["type": "ToD", "ID": .string(mac), "state": .string(access.routerValue)]))
            } else {
                _ = try await connection.call(
                    .sysbus(
                        "Scheduler:overrideSchedule",
                        ["type": "ToD", "ID": .string(mac), "override": .string(access.routerValue)]))
            }
        }

        /// Deletes a device's internet access schedule.
        ///
        /// The router ignores the removal of a schedule turned on with `enableSchedule` until it's turned off again, so
        /// a schedule is turned off first.
        ///
        /// - Parameter mac: the device's MAC address.
        ///
        /// (scheduler.py: remove_device_schedule)
        @discardableResult
        public func removeDeviceSchedule(mac: String) async throws -> RouterAnswer {
            let mac = try MACAddress.normalized(mac)
            if try await deviceSchedule(mac: mac).status?.isTruthy == true {
                try await enableDeviceSchedule(mac: mac, enable: false)
            }
            return try await connection.call(.sysbus("Scheduler:removeSchedules", ["type": "ToD", "ID": .string(mac)]))
        }

        /// The Wi-Fi schedule, which turns Wi-Fi off at set times to save power (the web UI's power settings), as a
        /// `Schedule`.
        ///
        /// In the answer, "schedule" lists the periods when Wi-Fi is off, "enable" whether the schedule is on, and
        /// "value" the current state: "Disable" while Wi-Fi is off. Without a schedule, the answer is
        /// `{"status": false}`. (scheduler.py: wifi_schedule)
        public func wifiSchedule() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Scheduler:getSchedule", Self.wifiSchedule))
        }

        /// Turns Wi-Fi off at set times every week, like the Wi-Fi schedule in the web UI's power settings.
        ///
        /// The schedule covers all Wi-Fi networks, including the guest Wi-Fi. While it's on, wireless devices lose
        /// their connection during the off periods, including this iPhone if it's on Wi-Fi.
        ///
        /// - Parameters:
        ///   - offPeriods: when Wi-Fi is off, like the blocked periods of `setDeviceSchedule`. With `[]`, Wi-Fi stays
        ///     on, and the schedule is saved turned off, like in the web UI.
        ///   - enable: whether the schedule is on.
        ///
        /// Throws `invalidInput` if Wi-Fi would be off all week: `WiFi.setEnabled(false)` turns it off.
        /// (scheduler.py: set_wifi_schedule)
        @discardableResult
        public func setWiFiSchedule(offPeriods: [Schedule.Period], enable: Bool = true) async throws -> RouterAnswer {
            let schedule = try Self.blockedPeriods(offPeriods)
            if schedule == [Schedule.Period(begin: 0, end: WeekTime.week)] {
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "The schedule would turn Wi-Fi off all week. To turn Wi-Fi off, use its switch instead.",
                        bundle: .module))
            }
            return try await saveWiFiSchedule(Self.json(schedule), enable: enable && !schedule.isEmpty)
        }

        /// Turns the Wi-Fi schedule on or off, keeping its periods, like its switch in the web UI's power settings.
        ///
        /// While the schedule is on, wireless devices lose their connection during its off periods.
        ///
        /// - Parameter enable: true to turn the schedule on, false to turn it off.
        ///
        /// Throws `invalidInput` if there's no Wi-Fi schedule, or when turning on one without off periods.
        /// (scheduler.py: enable_wifi_schedule)
        @discardableResult
        public func enableWiFiSchedule(enable: Bool = true) async throws -> RouterAnswer {
            let answer = try await wifiSchedule()
            guard answer.status?.isTruthy == true, let info = answer.data?["scheduleInfo"], info.isTruthy else {
                throw RouterError.invalidInput(
                    String(localized: "There's no Wi-Fi schedule. Set one first.", bundle: .module))
            }
            let schedule = info["schedule"].flatMap { $0.isTruthy ? $0 : nil } ?? []
            if enable && !schedule.isTruthy {
                throw RouterError.invalidInput(
                    String(
                        localized: "The Wi-Fi schedule has no off periods, so it can't be turned on. Set some first.",
                        bundle: .module))
            }
            return try await saveWiFiSchedule(schedule, enable: enable)
        }

        /// Deletes the Wi-Fi schedule. Wi-Fi then stays on.
        ///
        /// As for device schedules, the router may ignore the removal of a schedule that's on, so it's turned off
        /// first. (scheduler.py: remove_wifi_schedule)
        @discardableResult
        public func removeWiFiSchedule() async throws -> RouterAnswer {
            if try await wifiSchedule().status?.isTruthy == true {
                var parameters = Self.wifiSchedule
                parameters["enable"] = false
                _ = try await connection.call(.sysbus("Scheduler:enableSchedule", parameters))
            }
            return try await connection.call(.sysbus("Scheduler:removeSchedules", Self.wifiSchedule))
        }

        /// Saves the Wi-Fi schedule, as the web UI does for every change, including turning it on or off.
        /// (scheduler.py: _save_wifi_schedule)
        func saveWiFiSchedule(_ schedule: JSONValue, enable: Bool) async throws -> RouterAnswer {
            let info: [String: JSONValue] = [
                "ID": Self.wifiSchedule["ID"]!,
                "enable": .bool(enable),
                "base": "Weekly",
                "def": "Enable",
                "override": "",
                "schedule": schedule,
            ]
            return try await connection.call(
                .sysbus("Scheduler:addSchedule", ["type": Self.wifiSchedule["type"]!, "info": .object(info)]))
        }

        /// The "scheduleInfo" of a `getSchedule` answer, or `{}` without a schedule. (scheduler.py: _schedule_info)
        static func scheduleInfo(_ answer: RouterAnswer) -> JSONValue {
            let data = answer.data.flatMap { $0.isTruthy ? $0 : nil } ?? [:]
            return data["scheduleInfo"].flatMap { $0.isTruthy ? $0 : nil } ?? [:]
        }

        /// Periods in the router's form: within the week, sorted and merged, without empty ones.
        ///
        /// The router silently drops a period that wraps past Sunday midnight (begin > end), so it's split in two.
        /// Throws `invalidInput` for a time outside 0 to 604 800 seconds. (scheduler.py: _blocked_periods)
        static func blockedPeriods(_ periods: [Schedule.Period]) throws -> [Schedule.Period] {
            var spans: [(begin: Int, end: Int)] = []
            for period in periods {
                let begin = try checked(period.begin)
                let end = try checked(period.end)
                spans += begin > end ? [(begin, WeekTime.week), (0, end)] : [(begin, end)]
            }
            var merged: [Schedule.Period] = []
            for span in spans.filter({ $0.begin < $0.end }).sorted(by: { ($0.begin, $0.end) < ($1.begin, $1.end) }) {
                if let last = merged.last, span.begin <= last.end {
                    merged[merged.count - 1].end = max(last.end, span.end)
                } else {
                    merged.append(Schedule.Period(begin: span.begin, end: span.end))
                }
            }
            return merged
        }

        /// Blocked periods as the router writes them: `{"begin", "end", "state": "Disable"}`.
        static func json(_ periods: [Schedule.Period]) -> JSONValue {
            .array(periods.map { ["begin": JSONValue($0.begin), "end": JSONValue($0.end), "state": "Disable"] })
        }

        private static func checked(_ seconds: Int) throws -> Int {
            guard (0...WeekTime.week).contains(seconds) else {
                throw RouterError.invalidInput(
                    "Times must be between Monday 00:00 and Sunday 24:00 (0 to \(WeekTime.week) seconds), not \(seconds)."
                )
            }
            return seconds
        }

        private static let days = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

        /// Seconds since Monday 00:00, from seconds or a time like "Tue 07:30" ("Sun 24:00" is the end of the week),
        /// as Python's callers give them. Throws `invalidInput` for anything else. (scheduler.py: _week_seconds)
        static func weekSeconds(_ value: JSONValue) throws -> Int {
            if case .string(let text) = value {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || !trimmed.allSatisfy({ $0.isASCII && $0.isWholeNumber }) {
                    let wrong = RouterError.invalidInput(
                        "Times must be seconds since Monday 00:00 or like “Tue 07:30”, not “\(text)”.")
                    let pattern = /([a-z]{3})[a-z]*\s+(\d{1,2}):(\d{2})/.asciiOnlyDigits()
                    guard let match = trimmed.lowercased().wholeMatch(of: pattern),
                        let day = days.firstIndex(of: String(match.1)), let hours = Int(match.2),
                        let minutes = Int(match.3), minutes <= 59, hours * 60 + minutes <= 1440
                    else { throw wrong }
                    return day * WeekTime.day + hours * 3600 + minutes * 60
                }
                guard let seconds = Int(trimmed) else { throw wrongSeconds(value) }
                return try checked(seconds)
            }
            switch value {
            case .int(let number):
                guard let seconds = Int(exactly: number) else { throw wrongSeconds(value) }
                return try checked(seconds)
            case .double(let number):
                // Python's int() drops the fraction.
                guard let seconds = Int(exactly: number.rounded(.towardZero)) else { throw wrongSeconds(value) }
                return try checked(seconds)
            case .bool(let flag):
                return flag ? 1 : 0
            default:
                throw wrongSeconds(value)
            }
        }

        private static func wrongSeconds(_ value: JSONValue) -> RouterError {
            .invalidInput("Times must be seconds since Monday 00:00 or like “Tue 07:30”, not \(value.jsonString()).")
        }
    }
}
