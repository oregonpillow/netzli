import Foundation

extension InternetBox {
    /// The router's network configuration: internet connection, restarts, backups (nmc.py).
    public struct NMC: Sendable {
        let connection: any RouterConnection

        /// The router's network status, e.g. `ActiveWANInterface`. Works without the password. (nmc.py: status)
        public func status() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC:get").withoutLogin())
        }

        /// The internet connection's status: link type and state, protocol and connection state.
        ///
        /// - Parameter details: also get the public IPv4 and IPv6 addresses, the delegated IPv6 prefix, the gateway
        ///   and the provider's DNS servers. Needs the password; without it, the router answers with the basics only.
        ///
        /// (nmc.py: wan_status)
        public func wanStatus(details: Bool = false) async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC:getWANStatus").withoutLogin(!details))
        }

        /// Devices on the home network that use the same IP address: empty when there are none (`IPConflict`). Works
        /// without the password. (nmc.py: ip_conflicts)
        public func ipConflicts() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC:getIPConflicts").withoutLogin())
        }

        /// The router's address on the home network, and the range of addresses it gives out (`LANAddress`).
        /// (nmc.py: lan_ip)
        public func lanIP() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC:getLANIP"))
        }

        /// How often the router has started: `BootCounter` counts every start, and `WatchdogRebootCounter` and
        /// `RebootSinceLastUpgrade` count some of them (`RebootInfo`). `rebootHistory()` shows when and why it last
        /// started. (nmc.py: reboot_info)
        public func rebootInfo() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/Reboot:get"))
        }

        /// The router's last 10 starts: when and why it started (`BootDate`, `BootReason`) and shut down before
        /// (`BootRecord`).
        ///
        /// The starts are numbered like `BootCounter` in `rebootInfo()`, so the newest is the current one. `BootReason`
        /// is e.g. "POR" when it was switched on, also after a power cut, "NMC" after `reboot()` or a restart in the web
        /// UI, or "Watchdog". `ShutdownReason` is the reason given to `reboot()`, or "Upgrade" for a firmware upgrade.
        /// A `ShutdownDate` of 0001-01-01T00:00:00Z means no shutdown was recorded: the router lost power, or it's
        /// still running. (nmc.py: reboot_history)
        public func rebootHistory() async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC/Reboot/Reboot:get"))
        }

        /// Restarts the router. Internet and Wi-Fi are down for a few minutes.
        ///
        /// - Parameter reason: the reason the router keeps, as `ShutdownReason` in `rebootHistory()`. The web UI sends
        ///   "WebUI".
        ///
        /// (nmc.py: reboot)
        @discardableResult
        public func reboot(reason: String = "Netzli") async throws -> RouterAnswer {
            try await connection.call(.sysbus("NMC:reboot", ["reason": .string(reason)]))
        }
    }
}
