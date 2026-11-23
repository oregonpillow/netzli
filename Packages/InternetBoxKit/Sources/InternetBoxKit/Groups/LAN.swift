import Foundation

extension InternetBox {
    /// The home network's Ethernet ports (lan.py).
    public struct LAN: Sendable {
        let connection: any RouterConnection

        /// An Ethernet port: its link speed and duplex, and the devices behind it (`LLinks`).
        ///
        /// - Parameter port: the port's number, 0 to 4.
        ///
        /// (lan.py: ethernet_port)
        public func ethernetPort(_ port: Int = 4) async throws -> RouterAnswer {
            try await connection.call(.ws("Devices.Device.ETH\(port)", "get", ["flags": "full_links"]))
        }
    }
}
