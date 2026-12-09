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

        /// A backup of all settings: the file the web UI's "Save Current Configuration" button saves, which
        /// `restore(_:)` loads back. The phone book isn't in it. The router keeps the dates of its last two backups.
        ///
        /// It holds the router's passwords: it goes only where the user saves it, never into a log or a file of the
        /// app's (02 › Security and privacy). (nmc.py: backup)
        public func backup() async throws -> Data {
            try await connection.download(path: "/backup")
        }

        /// Replaces all settings with a backup file. The router restarts: internet, Wi-Fi and phone are down for a few
        /// minutes. The phone book isn't in the file and stays as it is.
        ///
        /// - Parameter file: a file saved with `backup()` or the web UI.
        /// - Returns: the router's answer: a page that tells the web UI the restore worked.
        /// - Throws: `invalidInput` before anything is sent, if the file isn't a backup (`checkedBackup(_:)`);
        ///   `unexpectedAnswer` if the router's page doesn't say it worked: the web page counts anything else as
        ///   a failure.
        ///
        /// (nmc.py: restore)
        @discardableResult
        public func restore(_ file: Data) async throws -> String {
            let content = try Self.checkedBackup(file)
            // Sent under the name the router gives its backups: the web UI only uploads .cfg files.
            let answer = try await connection.upload(
                path: "/restore", field: "restore", filename: "internetbox.cfg", data: content)
            // A page that passes the result to the web UI: …fire('sah:models:System:state', 'restore-success')
            if answer.contains("restore-success") { return answer }
            throw RouterError.unexpectedAnswer(
                "The router didn't confirm the restore. It answered: \(answer.prefix(300))")
        }

        /// A backup file's content with the router's line endings, as files saved on Windows have "\r\n", after
        /// checking that it's a backup: base 64 text, as the router saves them. (nmc.py: _read_backup)
        public static func checkedBackup(_ file: Data) throws -> Data {
            var content = Data(capacity: file.count)
            var index = file.startIndex
            while index < file.endIndex {
                let byte = file[index]
                let next = file.index(after: index)
                if byte == 0x0D, next < file.endIndex, file[next] == 0x0A {
                    index = next
                    continue
                }
                content.append(byte)
                index = next
            }
            // Python's bytes.split(): ASCII whitespace.
            let text = content.filter { ![0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D].contains($0) }
            guard isBase64(text) else {
                throw RouterError.invalidInput(
                    String(
                        localized:
                            "This file isn't a backup of the router's settings. Use a file saved with Netzli or the router's web page.",
                        bundle: .module)
                )
            }
            return content
        }

        /// Whether the text is base 64 as Python's `b64decode(validate=True)` takes it, and not empty: only base 64's
        /// letters, at most two "=" at the end, in groups of 4. Apple's decoder takes more, e.g. "TmV0emxp=".
        static func isBase64(_ text: Data) -> Bool {
            let data = text.prefix { $0 != UInt8(ascii: "=") }
            let padding = text.count - data.count
            guard !text.isEmpty, text.count % 4 == 0, padding <= 2 else { return false }
            guard text.suffix(padding).allSatisfy({ $0 == UInt8(ascii: "=") }) else { return false }
            return data.allSatisfy { byte in
                switch byte {
                case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                    UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "+"), UInt8(ascii: "/"):
                    true
                default: false
                }
            }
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
