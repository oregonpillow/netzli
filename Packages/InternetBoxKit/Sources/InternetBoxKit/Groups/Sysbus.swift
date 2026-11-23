import Foundation

extension InternetBox {
    /// Low-level objects of the router (sysbus.py).
    public struct Sysbus: Sendable {
        let connection: any RouterConnection

        public static let internetInterfaces = "(dslline || sfp || eth || gpon) && wan"

        /// The interfaces matching `flag` and their settings, e.g. the internet interfaces: "||" for or, "&&" for and.
        /// Works without the password. (sysbus.py: mibs)
        public func mibs(flag: String = Sysbus.internetInterfaces) async throws -> RouterAnswer {
            try await connection.call(
                .sysbus("NeMo/Intf/data:getMIBs", ["mibs": "", "flag": .string(flag), "traverse": "all"]).withoutLogin()
            )
        }

        /// The cumulative traffic counters of an interface: bytes, packets and errors, since the router started.
        ///
        /// - Parameter interface: the interface's name: "veip0" is the fibre line (all internet traffic), "bridge"
        ///   the home network's bridge.
        ///
        /// (sysbus.py: net_dev_stats)
        public func netDevStats(interface: String = "veip0") async throws -> RouterAnswer {
            try await connection.call(.sysbus("NeMo/Intf/\(interface):getNetDevStats"))
        }
    }
}
