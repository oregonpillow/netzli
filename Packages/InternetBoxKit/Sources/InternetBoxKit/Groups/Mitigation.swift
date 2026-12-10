import Foundation

extension InternetBox {
    /// Thermal mitigation: the router slows itself down when it's too hot (mitigation.py).
    public struct Mitigation: Sendable {
        let connection: any RouterConnection

        /// Whether thermal mitigation is on: `Status` is "Mitigation" while the router slows itself down, and e.g.
        /// "Disabled" or "Monitoring" otherwise (`ThermalMitigation`). Works without the password. (mitigation.py: status)
        public func status() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Temperature/X_SWISSCOM-COM_Mitigation:get").withoutLogin())
        }
    }
}
