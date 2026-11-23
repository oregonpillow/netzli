import CryptoKit
import Foundation

/// Something that answers router calls: the real router, the demo, or a script for tests.
public protocol RouterConnection: Sendable {
    func call(_ call: RouterCall) async throws -> RouterAnswer
    /// `GET <path>?context=…`, e.g. a backup. The answer's bytes.
    func download(path: String) async throws -> Data
    /// `POST <path>` as multipart/form-data, with the context ID first, then the file. The answer's text.
    func upload(path: String, field: String, filename: String, data: Data) async throws -> String
}

/// What a connection was asked to do: a call, or a file transfer.
public enum RouterRequest: Sendable, Hashable {
    case call(RouterCall)
    case download(path: String)
    case upload(path: String, field: String, filename: String, data: Data)

    /// The request as golden-requests.json and the fixtures write it (02 › Testing): `{"verb", "path", "body"}`, with
    /// `"auth"` when `includingAuth`. A download is `{"verb": "GET", "path"}`; an upload names its field and file and
    /// gives the file's SHA-256.
    public func json(includingAuth: Bool) -> JSONValue {
        switch self {
        case .call(let call):
            var object: [String: JSONValue] = ["verb": "POST", "path": .string(call.urlPath), "body": call.body]
            if includingAuth { object["auth"] = .bool(call.requiresLogin) }
            return .object(object)
        case .download(let path):
            return ["verb": "GET", "path": .string(path)]
        case .upload(let path, let field, let filename, let data):
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return [
                "verb": "UPLOAD", "path": .string(path), "field": .string(field), "filename": .string(filename),
                "sha256": .string(digest),
            ]
        }
    }
}

extension RouterAnswer {
    /// An answer with HTTP 200, or the refusal it stands for: the router can send its reasons with HTTP 200 too (03 ›
    /// Answers).
    public init(checking json: JSONValue) throws {
        let answer = RouterAnswer(json: json)
        guard answer.errors.isEmpty else { throw RouterError.rejected(httpStatus: 200, reasons: answer.errors) }
        self = answer
    }

    /// The answer an HTTP status and body stand for, or the error (03 › Answers). Errors can come with HTTP 200 too.
    static func checking(httpStatus: Int, data: Data) throws -> RouterAnswer {
        let json = try? JSONValue(data: data)
        let reasons = json.map { RouterAnswer(json: $0).errors } ?? []
        let reasonText = reasons.isEmpty ? "HTTP \(httpStatus)" : reasons.map(\.text).joined(separator: "; ")
        switch httpStatus {
        case 200..<300:
            guard let json else {
                throw RouterError.unexpectedAnswer("Not JSON: \(String(decoding: data.prefix(200), as: UTF8.self))")
            }
            guard reasons.isEmpty else { throw RouterError.rejected(httpStatus: httpStatus, reasons: reasons) }
            return RouterAnswer(json: json)
        case 401:
            throw RouterError.notPermitted(reasonText)
        case 404:
            throw RouterError.notAvailable(reasonText)
        default:
            throw RouterError.rejected(httpStatus: httpStatus, reasons: reasons)
        }
    }
}
