import Foundation

extension InternetBox {
    /// Information about connected devices, network topology, and hardware (devices.py).
    public struct Devices: Sendable {
        let connection: any RouterConnection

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
    }
}
