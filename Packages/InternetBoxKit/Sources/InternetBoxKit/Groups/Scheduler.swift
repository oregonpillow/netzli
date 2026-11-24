import Foundation

extension InternetBox {
    /// Schedules: when devices' internet access is blocked (parental controls), and when the Wi-Fi is off
    /// (scheduler.py). Times are seconds since Monday 00:00 (03 › Quirks to keep).
    public struct Scheduler: Sendable {
        let connection: any RouterConnection

        /// The Wi-Fi schedule's ID, of the web UI's power settings: one schedule, "wl0", for all Wi-Fi networks.
        static let wifiSchedule: [String: JSONValue] = ["type": "WLAN", "ID": "wl0"]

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

        /// The Wi-Fi schedule, which turns Wi-Fi off at set times to save power (the web UI's power settings), as a
        /// `Schedule`.
        ///
        /// In the answer, "schedule" lists the periods when Wi-Fi is off, "enable" whether the schedule is on, and
        /// "value" the current state: "Disable" while Wi-Fi is off. Without a schedule, the answer is
        /// `{"status": false}`. (scheduler.py: wifi_schedule)
        public func wifiSchedule() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Scheduler:getSchedule", Self.wifiSchedule))
        }
    }
}
