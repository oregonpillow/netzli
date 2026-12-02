import Foundation

extension InternetBox {
    /// The router's lights (led.py).
    public struct LED: Sendable {
        let connection: any RouterConnection

        /// One of the router's lights.
        public enum Light: String, Sendable, Hashable, Codable, CaseIterable {
            /// The main status light.
            case status = "Status"
            /// The Wi-Fi light, usually on top of the router.
            case wireless = "Wireless"

            /// The light of Python's name, which goes through `camel()` there: "Status" or "status". Throws
            /// `invalidInput` for another name.
            public init(checking name: String) throws {
                let camel = name.lowercased().split(whereSeparator: { "_- \t\n".contains($0) })
                    .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
                guard let light = Light(rawValue: camel) else {
                    throw RouterError.invalidInput("The light must be “Status” or “Wireless”, not “\(name)”.")
                }
                self = light
            }
        }

        /// A light's brightness, 0 to 100, and its colour (`LightStatus`).
        ///
        /// - Parameter light: the status light or the Wi-Fi light.
        ///
        /// (led.py: status)
        public func status(_ light: Light) async throws -> RouterAnswer {
            try await connection.call(.sysbus("LEDs/LED/\(light.rawValue):get"))
        }

        /// Sets a light's brightness.
        ///
        /// 30 is the dimmest the lights get on an Internet Box 4: below it, they're off (08 › H24).
        ///
        /// - Parameters:
        ///   - light: the status light or the Wi-Fi light.
        ///   - brightness: 0 (off) to 100.
        ///
        /// (led.py: set)
        @discardableResult
        public func set(_ light: Light, brightness: Int = 100) async throws -> RouterAnswer {
            try await connection.call(.sysbus("LEDs/LED/\(light.rawValue):set", ["Brightness": JSONValue(brightness)]))
        }
    }
}
