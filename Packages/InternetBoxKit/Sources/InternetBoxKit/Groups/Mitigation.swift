import Foundation

extension InternetBox {
    /// Thermal mitigation: the router slows itself down when it's too hot (mitigation.py).
    public struct Mitigation: Sendable {
        let connection: any RouterConnection

        /// Whether thermal mitigation is on: `Status` is "Disabled" while the router isn't too hot
        /// (`ThermalMitigation`). Works without the password. (mitigation.py: status)
        public func status() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Temperature/X_SWISSCOM-COM_Mitigation:get").withoutLogin())
        }
    }
}
