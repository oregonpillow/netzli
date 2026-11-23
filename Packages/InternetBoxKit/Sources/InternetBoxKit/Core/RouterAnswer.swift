import Foundation

/// A reason the router gave for refusing a request: `{"error": 196618, "description": "Object or parameter not found",
/// "info": "getNetDevStats"}`.
public struct RouterReason: Sendable, Hashable, Codable, CustomStringConvertible {
    public var code: Int64?
    public var description: String
    public var info: String?

    public init(code: Int64? = nil, description: String, info: String? = nil) {
        self.code = code
        self.description = description
        self.info = info
    }

    init(json: JSONValue) {
        code = json["error"]?.intValue
        description = json["description"]?.stringValue ?? json["description"].map { $0.jsonString() } ?? ""
        info = json["info"]?.stringValue ?? json["info"].flatMap { $0.isNull ? nil : $0.jsonString() }
    }

    /// "description (info)", like pyinternetbox's "Router says: …".
    public var text: String {
        if let info, !info.isEmpty { "\(description) (\(info))" } else { description }
    }
}

/// The router's answer, with the envelope helpers of 03 › Answers.
public struct RouterAnswer: Sendable, Hashable {
    public let json: JSONValue

    public init(json: JSONValue) {
        self.json = json
    }

    public init(data: Data) throws {
        json = try JSONValue(data: data)
    }

    /// "status".
    public var status: JSONValue? { json["status"] }

    /// "data".
    public var data: JSONValue? { json["data"] }

    /// The useful part, like pyinternetbox's MCP server's `_body()`: when the only keys are "status" and "data", "data"
    /// if it's there, otherwise "status". Anything else as it is.
    public var body: JSONValue {
        if case .object(let object) = json, !object.isEmpty, Set(object.keys).isSubset(of: ["status", "data"]) {
            return object["data"] ?? object["status"] ?? .null
        }
        return json
    }

    /// "errors": the reasons the router gave for refusing.
    public var errors: [RouterReason] {
        json["errors"]?.arrayValue?.map(RouterReason.init(json:)) ?? []
    }

    /// Decodes the body as a `Decodable` type.
    public func decode<T: Decodable>(_: T.Type) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: body.jsonData())
        } catch {
            throw RouterError.unexpectedAnswer("\(T.self): \(error)")
        }
    }
}
