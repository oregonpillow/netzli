import Foundation

/// Answers from a list, in order, and keeps every request: for tests, e.g. the golden requests (02 › Testing).
///
/// Requests a function sends at once, e.g. `wifi.set_network`'s saves, come in any order. A script of `Step`s gives
/// each its own answer: the steps of a task, e.g. one band's save, are answered in order, and different tasks' in the
/// order their requests come.
public actor ScriptedConnection: RouterConnection {
    /// One answer: a body with HTTP 200, or an HTTP error with its body.
    public enum Answer: Sendable, Hashable {
        case text(String)
        case failure(httpStatus: Int, body: String)

        public static func json(_ value: JSONValue) -> Answer { .text(value.jsonString()) }
    }

    /// A request the script expects, with its answer. Steps with a `task` are sent at once with the other tasks'
    /// steps next to them, as golden-requests.json marks them (02 › Testing); the others come in order.
    public struct Step: Sendable, Hashable {
        /// The request as `RouterRequest.json(includingAuth: true)` gives it.
        public var request: JSONValue
        public var answer: Answer
        public var task: Int?

        public init(request: JSONValue, answer: Answer, task: Int? = nil) {
            self.request = request
            self.answer = answer
            self.task = task
        }
    }

    public private(set) var requests: [RouterRequest] = []
    /// For each request, the step of the script that answered it, e.g. to put the requests in the script's order.
    public private(set) var steps: [Int] = []
    private let script: [Step]
    /// The steps not answered yet, in the script's order.
    private var remaining: [Int]
    private var next = 0

    public init(steps: [Step]) {
        script = steps
        remaining = Array(steps.indices)
    }

    /// Answers in order, whatever the requests.
    public init(answers: [Answer]) {
        self.init(steps: answers.map { Step(request: .null, answer: $0) })
    }

    /// Bodies with HTTP 200.
    public init(texts: [String]) {
        self.init(answers: texts.map(Answer.text))
    }

    /// How many answers have been given.
    public var answered: Int { next }

    public func call(_ call: RouterCall) async throws -> RouterAnswer {
        let request = RouterRequest.call(call)
        requests.append(request)
        switch try answer(to: request) {
        case .text(let text):
            return try RouterAnswer.checking(httpStatus: 200, data: Data(text.utf8))
        case .failure(let status, let body):
            return try RouterAnswer.checking(httpStatus: status, data: Data(body.utf8))
        }
    }

    public func download(path: String) async throws -> Data {
        let request = RouterRequest.download(path: path)
        requests.append(request)
        return Data(try text(of: answer(to: request)).utf8)
    }

    public func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        let request = RouterRequest.upload(path: path, field: field, filename: filename, data: data)
        requests.append(request)
        return try text(of: answer(to: request))
    }

    /// The next step's answer. While the next steps are tasks', the request picks its own task's next step; one that
    /// matches none gets the next step, so a test shows how it differs.
    private func answer(to request: RouterRequest) throws -> Answer {
        guard let first = remaining.first else {
            throw RouterError.unexpectedAnswer("The script has no answer for request \(next + 1).")
        }
        var chosen = first
        if script[first].task != nil {
            let json = request.json(includingAuth: true)
            var tasks: Set<Int> = []
            for index in remaining {
                guard let task = script[index].task else { break }
                guard tasks.insert(task).inserted else { continue }
                if script[index].request == json {
                    chosen = index
                    break
                }
            }
        }
        remaining.removeAll { $0 == chosen }
        steps.append(chosen)
        next += 1
        return script[chosen].answer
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
