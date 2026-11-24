import Foundation

extension InternetBox {
    /// The router's temperature sensors (temperature.py).
    public struct Temperature: Sendable {
        let connection: any RouterConnection

        /// Each sensor's temperature in °C, e.g. "cpu", "wl0" or "eth10g" (`TemperatureSensor`).
        /// (temperature.py: sensor)
        public func sensor() async throws -> RouterAnswer {
            try await connection.call(.sysbus("Temperature/Sensor:get"))
        }
    }
}
