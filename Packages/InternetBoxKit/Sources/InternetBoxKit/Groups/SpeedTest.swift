import Foundation

extension InternetBox {
    /// The router's speed test, a service of Vestiacom's (speedtest.py). Its answers hold JSON in strings: these
    /// functions give it decoded, e.g. `{"status": {"event": "IDLE"}}` for `{"status": "{\n\t\"event\":\t\"IDLE\"\n}"}`.
    public struct SpeedTest: Sendable {
        let connection: any RouterConnection

        /// The speed test's service, which is called with `/ws`.
        public static let service = "com.vestiacom.speedtest/com/vestiacom/speedtest.com.vestiacom.speedtest"

        /// Starts a speed test. It takes about 50 s and uses the whole connection; `status()` shows how it goes.
        ///
        /// - Parameters:
        ///   - origin: who started it. The web UI sends "webui".
        ///   - waitForLANResult: whether to wait for the LAN result.
        ///
        /// (speedtest.py: start)
        @discardableResult
        public func start(origin: String = "webui", waitForLANResult: Bool = false) async throws -> RouterAnswer {
            let answer = try await connection.call(
                .ws(
                    Self.service, "TestStart",
                    ["origin": .string(origin), "waitforlanresult": .string(waitForLANResult ? "true" : "false")]))
            return RouterAnswer(json: Self.decodingNestedJSON(answer.json))
        }

        /// The speed test's state and results: poll it every second while a test runs. (speedtest.py: status)
        public func status() async throws -> RouterAnswer {
            let answer = try await connection.call(.ws(Self.service, "TestStatus"))
            return RouterAnswer(json: Self.decodingNestedJSON(answer.json))
        }

        /// `value` with the JSON in its strings decoded, at any depth: a string that holds an object or a list becomes
        /// it. Other strings stay. (helpers.py: decode_nested_json)
        static func decodingNestedJSON(_ value: JSONValue) -> JSONValue {
            switch value {
            case .object(let object):
                return .object(object.mapValues(decodingNestedJSON))
            case .array(let array):
                return .array(array.map(decodingNestedJSON))
            case .string(let text):
                let start = text.unicodeScalars.first { !" \t\n\r".unicodeScalars.contains($0) }
                guard start == "{" || start == "[", let parsed = try? JSONValue(json: text),
                    parsed.objectValue != nil || parsed.arrayValue != nil
                else { return value }
                return decodingNestedJSON(parsed)
            default:
                return value
            }
        }
    }
}
