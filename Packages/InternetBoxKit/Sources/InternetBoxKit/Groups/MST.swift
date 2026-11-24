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
    }
}
