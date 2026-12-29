import Foundation

/// A fixture file (07 › P0.5): what a router answered, for decoder tests and demo mode. `tools/capture_fixtures.py`
/// writes them for each model of router; `ibox-probe call --record` writes one for a single function.
///
/// ```json
/// {"model": "IB4-00", "firmware": "15.21.36", "date": "2026-11-23", "entries": [
///   {"function": "nmc.status", "arguments": {},
///    "call": {"verb": "POST", "path": "/sysbus/NMC:get", "body": {"parameters": {}}, "auth": false},
///    "answer": {"status": {...}}}
/// ]}
/// ```
///
/// `auth` is whether the call was sent with the session: the router can answer the same call with less without it,
/// e.g. `nmc.wan_status` without its details. When the router refused, `answer` is null and `error` has the HTTP status
/// and the reasons it gave. Entries written by hand, in the shape of recorded ones, have `"source": "hand-written"`.
public struct Fixture: Sendable, Hashable {
    public struct Entry: Sendable, Hashable {
        /// e.g. "wifi.station_stats".
        public var function: String
        public var arguments: [String: JSONValue]
        /// `{"verb", "path", "body", "auth"}`, as in golden-requests.json.
        public var call: JSONValue
        /// The router's whole answer, or nil when it refused.
        public var answer: JSONValue?
        public var error: Failure?
        /// "hand-written", or nil for a recorded answer.
        public var source: String?

        public init(
            function: String, arguments: [String: JSONValue], call: JSONValue, answer: JSONValue?,
            error: Failure? = nil, source: String? = nil
        ) {
            self.function = function
            self.arguments = arguments
            self.call = call
            self.answer = answer
            self.error = error
            self.source = source
        }

        public init(json: JSONValue) throws {
            guard let function = json["function"]?.stringValue, let call = json["call"], call["path"] != nil else {
                throw RouterError.unexpectedAnswer("Not a fixture entry: \(json.jsonString().prefix(200))")
            }
            self.function = function
            arguments = json["arguments"]?.objectValue ?? [:]
            self.call = call
            answer = json["answer"].flatMap { $0.isNull ? nil : $0 }
            error = json["error"].flatMap { $0.isNull ? nil : Failure(json: $0) }
            source = json["source"]?.stringValue
        }

        public var json: JSONValue {
            var object: [String: JSONValue] = [
                "function": .string(function), "arguments": .object(arguments), "call": call, "answer": answer ?? .null,
            ]
            if let error { object["error"] = error.json }
            if let source { object["source"] = .string(source) }
            return .object(object)
        }
    }

    /// The router refused: the HTTP status and its reasons.
    public struct Failure: Sendable, Hashable {
        public var httpStatus: Int
        public var reasons: [RouterReason]

        public init(httpStatus: Int, reasons: [RouterReason]) {
            self.httpStatus = httpStatus
            self.reasons = reasons
        }

        init?(json: JSONValue) {
            guard let status = json["http_status"]?.intValue else { return nil }
            httpStatus = Int(status)
            reasons = json["reasons"]?.arrayValue?.map(RouterReason.init(json:)) ?? []
        }

        /// What a connection threw, if the router refused. Errors of our own, and lost connections, aren't answers.
        public init?(_ error: RouterError) {
            switch error {
            case .rejected(let status, let reasons): self.init(httpStatus: status, reasons: reasons)
            case .notAvailable(let text): self.init(httpStatus: 404, reasons: [RouterReason(description: text)])
            case .notPermitted(let text): self.init(httpStatus: 401, reasons: [RouterReason(description: text)])
            default: return nil
            }
        }

        public var json: JSONValue {
            ["http_status": JSONValue(httpStatus), "reasons": .array(reasons.map(\.json))]
        }

        /// The error a connection throws for this answer.
        public var routerError: RouterError {
            let body: JSONValue = ["status": .null, "errors": .array(reasons.map(\.json))]
            do {
                _ = try RouterAnswer.checking(httpStatus: httpStatus, data: body.jsonData())
                return .rejected(httpStatus: httpStatus, reasons: reasons)
            } catch let error as RouterError {
                return error
            } catch {
                return .rejected(httpStatus: httpStatus, reasons: reasons)
            }
        }
    }

    /// e.g. "IB4-00".
    public var model: String
    /// e.g. "15.21.36".
    public var firmware: String
    /// When it was recorded, e.g. "2026-11-23".
    public var date: String
    /// What recorded it, for a problem report's file, e.g. "Netzli 1.0.0 (310)".
    public var recordedBy: String?
    public var entries: [Entry]

    public init(model: String, firmware: String, date: String, recordedBy: String? = nil, entries: [Entry]) {
        self.model = model
        self.firmware = firmware
        self.date = date
        self.recordedBy = recordedBy
        self.entries = entries
    }

    public init(json: JSONValue) throws {
        guard let model = json["model"]?.stringValue, let entries = json["entries"]?.arrayValue else {
            throw RouterError.unexpectedAnswer("Not a fixture file.")
        }
        self.model = model
        firmware = json["firmware"]?.stringValue ?? ""
        date = json["date"]?.stringValue ?? ""
        recordedBy = json["recorded_by"]?.stringValue
        self.entries = try entries.map(Entry.init(json:))
    }

    public init(data: Data) throws {
        try self.init(json: JSONValue(data: data))
    }

    public var json: JSONValue {
        var object: [String: JSONValue] = [
            "model": .string(model), "firmware": .string(firmware), "date": .string(date),
            "entries": .array(entries.map(\.json)),
        ]
        if let recordedBy { object["recorded_by"] = .string(recordedBy) }
        return .object(object)
    }

    /// The entry recorded for a call: the same path and a JSON-equal body, sent the same way, with the session or
    /// without it, if there's one: without it, the router can answer with less.
    public func entry(for call: RouterCall) -> Entry? {
        let request = RouterRequest.call(call).json(includingAuth: true)
        let same = entries.filter { $0.call["path"] == request["path"] && $0.call["body"] == request["body"] }
        return same.first { $0.call["auth"] == request["auth"] } ?? same.first
    }

    /// Recorded requests as fixture entries, with personal data replaced (`Anonymizer`). Calls only: file transfers
    /// aren't recorded. Failures that aren't the router's answers, e.g. a lost connection, are left out.
    public static func entries(
        from recorded: [RecordingConnection.Entry], function: String, arguments: [String: JSONValue]
    ) -> [Entry] {
        recorded.compactMap { entry in
            guard case .call(let call) = entry.request else { return nil }
            let request = RouterRequest.call(call).json(includingAuth: true)
            switch entry.outcome {
            case .answer(let json):
                return Entry(function: function, arguments: arguments, call: request, answer: json)
            case .failure(let error):
                guard let failure = Failure(error) else { return nil }
                return Entry(function: function, arguments: arguments, call: request, answer: nil, error: failure)
            case .file, .text:
                return nil
            }
        }
    }

    /// The fixture with personal data replaced in every entry, consistently (`Anonymizer`). Not in the function's name
    /// or the source: they're ours, not the router's.
    public func anonymized() -> Fixture {
        var anonymizer = Anonymizer()
        return anonymized(with: &anonymizer)
    }

    /// The fixture anonymized with `anonymizer`, which then knows what it replaced.
    func anonymized(with anonymizer: inout Anonymizer) -> Fixture {
        let replaced = anonymizer.anonymize(
            entries.map { entry in
                var object = entry.json.objectValue ?? [:]
                object["function"] = nil
                object["source"] = nil
                return .object(object)
            })
        var copy = self
        copy.entries = zip(entries, replaced).compactMap { entry, json in
            var object = json.objectValue ?? [:]
            object["function"] = .string(entry.function)
            if let source = entry.source { object["source"] = .string(source) }
            return try? Entry(json: .object(object))
        }
        return copy
    }
}

extension RouterReason {
    /// `{"error", "description", "info"}`, as the router writes it.
    public var json: JSONValue {
        var object: [String: JSONValue] = ["description": .string(description)]
        if let code { object["error"] = .int(code) }
        if let info { object["info"] = .string(info) }
        return .object(object)
    }
}
