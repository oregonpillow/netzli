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

        /// The router's clock, to the second, with its time zone (`data.time`, e.g. "Mon, 23 Nov 2026 21:32:20
        /// GMT+0100"): `RouterClock`. Live charts use it to draw the router's history at the phone's time (04).
        /// (sysbus.py: time)
        public func time() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Time:getTime"))
        }

        /// The fibre line (`veip0`): its optical power (`SignalRxPower` and `SignalTxPower`, in thousandths of a
        /// dBm), its rates in kbit/s and its PON mode (`FibreLine`). Works without the password. (sysbus.py: veip)
        public func veip() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NeMo/Intf/veip0:get").withoutLogin())
        }
    }
}
