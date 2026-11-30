import Foundation

extension InternetBox {
    /// Daily internet time limits for devices: "Max Surf Time" (mst.py).
    public struct MST: Sendable {
        let connection: any RouterConnection

        /// A time limit's ID: the device's MAC address in lower case, without separators, e.g. "aabbccddeeff".
        /// Throws `invalidInput` if `mac` isn't a MAC address. (mst.py: _mst_id)
        public static func id(mac: String) throws -> String {
            try MACAddress.normalized(mac).replacingOccurrences(of: ":", with: "").lowercased()
        }

        /// Whether time limits are on, and how many there are. (mst.py: status)
        public func status() async throws -> RouterAnswer {
            try await connection.call(.sysbus("ToD/MaxSurfTime:get"))
        }

        /// The IDs of every time limit (`TimeLimit.ids(in:)`). `config(id:)` and `stats(id:)` give each one's details;
        /// for an ID that isn't listed they answer "not found". (mst.py: get)
        public func get() async throws -> RouterAnswer {
            try await connection.call(.sysbus("ToD:listMST"))
        }

        /// A time limit: the minutes allowed on each day of the week, and whether it's on (`TimeLimit`).
        ///
        /// - Parameter id: the time limit's ID (`id(mac:)`).
        ///
        /// (mst.py: config)
        public func config(id: String) async throws -> RouterAnswer {
            try await connection.call(.sysbus("ToD:getMST", ["id": .string(id)]))
        }

        /// Today's use of a time limit: the minutes used ("consumed") and left (`TimeLimitUse`).
        ///
        /// - Parameter id: the time limit's ID (`id(mac:)`).
        ///
        /// (mst.py: stats)
        public func stats(id: String) async throws -> RouterAnswer {
            try await connection.call(.sysbus("ToD:statsMST", ["id": .string(id)]))
        }

        /// Creates or changes a device's daily internet time limit. Days not given keep their current limit; a new
        /// time limit starts at 1440 minutes (no limit) every day.
        ///
        /// - Parameters:
        ///   - mac: the device's MAC address, or its time limit's ID (`get()`).
        ///   - enable: whether the limit is on.
        ///   - minutesPerDay: the limit for every day of the week, 0 to 1440 minutes.
        ///   - allowedTime: the limit for single days, in minutes, e.g. `[.saturday: 240, .sunday: 240]`. Overrides
        ///     `minutesPerDay` for those days.
        ///
        /// Throws `invalidInput` for a limit outside 0 to 1440 minutes. (mst.py: set)
        @discardableResult
        public func set(
            mac: String, enable: Bool = true, minutesPerDay: Int? = nil, allowedTime: [Weekday: Int]? = nil
        ) async throws -> RouterAnswer {
            let mac = try MACAddress.normalized(mac)
            var allowed: [Weekday: Int] = [:]
            if let minutesPerDay {
                for day in Weekday.allCases { allowed[day] = minutesPerDay }
            }
            allowed.merge(allowedTime ?? [:]) { _, given in given }
            for day in Weekday.allCases {
                if let minutes = allowed[day], !(0...TimeLimit.wholeDay).contains(minutes) {
                    throw RouterError.invalidInput(
                        "A daily limit must be between 0 and 1440 minutes, not \(minutes) (\(day.routerKey)).")
                }
            }
            var parameters: [String: JSONValue] = [
                "id": .string(try Self.id(mac: mac)), "subject": .string("MAC:\(mac)"), "enable": .bool(enable),
            ]
            if !allowed.isEmpty {
                parameters["allowedTime"] = .object(
                    Dictionary(uniqueKeysWithValues: allowed.map { ($0.key.routerKey, JSONValue($0.value)) }))
            }
            return try await connection.call(.sysbus("ToD:setMST", parameters))
        }

        /// Deletes a device's daily internet time limit.
        ///
        /// - Parameter mac: the device's MAC address, or its time limit's ID (`get()`).
        ///
        /// (mst.py: delete)
        @discardableResult
        public func delete(mac: String) async throws -> RouterAnswer {
            try await connection.call(.sysbus("ToD:deleteMST", ["id": .string(try Self.id(mac: mac))]))
        }

        /// Whether the device has a time limit: its ID is among `get()`'s. (devices.py: _has_time_limit)
        func hasTimeLimit(mac: String) async throws -> Bool {
            let id = try Self.id(mac: mac)
            let ids = try await get().data?["ids"]?.arrayValue ?? []
            return ids.contains(.string(id))
        }
    }
}
