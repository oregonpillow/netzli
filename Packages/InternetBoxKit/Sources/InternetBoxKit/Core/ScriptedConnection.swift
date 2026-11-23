import Foundation

/// Answers from a list, in order, and keeps every request: for tests, e.g. the golden requests (02 › Testing).
public actor ScriptedConnection: RouterConnection {
    /// One answer: a body with HTTP 200, or an HTTP error with its body.
    public enum Answer: Sendable, Hashable {
        case text(String)
        case failure(httpStatus: Int, body: String)

        public static func json(_ value: JSONValue) -> Answer { .text(value.jsonString()) }
    }

    public private(set) var requests: [RouterRequest] = []
    private var answers: [Answer]
    private var next = 0

    public init(answers: [Answer]) {
        self.answers = answers
    }

    /// Bodies with HTTP 200.
    public init(texts: [String]) {
        answers = texts.map(Answer.text)
    }

    /// How many answers have been given.
    public var answered: Int { next }

    public func call(_ call: RouterCall) async throws -> RouterAnswer {
        requests.append(.call(call))
        switch try nextAnswer() {
        case .text(let text):
            return try RouterAnswer.checking(httpStatus: 200, data: Data(text.utf8))
        case .failure(let status, let body):
            return try RouterAnswer.checking(httpStatus: status, data: Data(body.utf8))
        }
    }

    public func download(path: String) async throws -> Data {
        requests.append(.download(path: path))
        return Data(try text(of: nextAnswer()).utf8)
    }

    public func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        requests.append(.upload(path: path, field: field, filename: filename, data: data))
        return try text(of: nextAnswer())
    }

    private func nextAnswer() throws -> Answer {
        guard next < answers.count else {
            throw RouterError.unexpectedAnswer("The script has no answer for request \(next + 1).")
        }
        defer { next += 1 }
        return answers[next]
    }

    private func text(of answer: Answer) throws -> String {
        switch answer {
        case .text(let text):
            return text
        case .failure(let status, let body):
            _ = try RouterAnswer.checking(httpStatus: status, data: Data(body.utf8))
            throw RouterError.rejected(httpStatus: status, reasons: [])
        }
    }
}

/// Passes every request on to another connection and keeps it with its outcome: for `ibox-probe --record`.
public actor RecordingConnection: RouterConnection {
    public enum Outcome: Sendable {
        case answer(JSONValue)
        case file(Data)
        case text(String)
        case failure(RouterError)
    }

    public struct Entry: Sendable {
        public var request: RouterRequest
        public var outcome: Outcome
    }

    public let base: any RouterConnection
    public private(set) var entries: [Entry] = []

    public init(_ base: any RouterConnection) {
        self.base = base
    }

    public func call(_ call: RouterCall) async throws -> RouterAnswer {
        do {
            let answer = try await base.call(call)
            entries.append(Entry(request: .call(call), outcome: .answer(answer.json)))
            return answer
        } catch {
            entries.append(Entry(request: .call(call), outcome: .failure(Self.routerError(error))))
            throw error
        }
    }

    public func download(path: String) async throws -> Data {
        do {
            let data = try await base.download(path: path)
            entries.append(Entry(request: .download(path: path), outcome: .file(data)))
            return data
        } catch {
            entries.append(Entry(request: .download(path: path), outcome: .failure(Self.routerError(error))))
            throw error
        }
    }

    public func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        let request = RouterRequest.upload(path: path, field: field, filename: filename, data: data)
        do {
            let text = try await base.upload(path: path, field: field, filename: filename, data: data)
            entries.append(Entry(request: request, outcome: .text(text)))
            return text
        } catch {
            entries.append(Entry(request: request, outcome: .failure(Self.routerError(error))))
            throw error
        }
    }

    private static func routerError(_ error: any Error) -> RouterError {
        error as? RouterError ?? .unreachable(underlying: error)
    }
}
