import Foundation

/// One request to the router, in either of its two forms (03 › Requests).
public struct RouterCall: Sendable, Hashable {
    public enum Target: Sendable, Hashable {
        /// `POST /ws` with `{"service", "method", "parameters"}`.
        case ws(service: String, method: String)
        /// `POST /sysbus/<path>` with `{"parameters"}`; the path is e.g. "NMC/Wifi:get".
        case sysbus(path: String)
    }

    public var target: Target
    public var parameters: [String: JSONValue]
    /// False for functions that work without the password (05's Auth "no"). Each function sets it, e.g.
    /// `nmc.wanStatus(details: true)` needs a login and `details: false` doesn't.
    public var requiresLogin: Bool
    /// Event polls: the router holds them for 10 s while there are no events, so they have their own timeout and
    /// don't count towards the limit of 3 requests at a time (02 › Session).
    public var longPoll: Bool
    public var timeout: Duration

    public init(
        target: Target,
        parameters: [String: JSONValue] = [:],
        requiresLogin: Bool = true,
        longPoll: Bool = false,
        timeout: Duration = .seconds(30)
    ) {
        self.target = target
        self.parameters = parameters
        self.requiresLogin = requiresLogin
        self.longPoll = longPoll
        self.timeout = timeout
    }

    public static func ws(_ service: String, _ method: String, _ parameters: [String: JSONValue] = [:]) -> RouterCall {
        RouterCall(target: .ws(service: service, method: method), parameters: parameters)
    }

    public static func sysbus(_ path: String, _ parameters: [String: JSONValue] = [:]) -> RouterCall {
        RouterCall(target: .sysbus(path: path), parameters: parameters)
    }

    /// The same call, sent without logging in.
    public func withoutLogin(_ withoutLogin: Bool = true) -> RouterCall {
        var call = self
        call.requiresLogin = !withoutLogin
        return call
    }

    /// "/ws" or "/sysbus/NMC/Wifi:get", as in golden-requests.json.
    public var urlPath: String {
        switch target {
        case .ws: "/ws"
        case .sysbus(let path): "/sysbus/" + path
        }
    }

    /// The JSON body, as pyinternetbox sends it.
    public var body: JSONValue {
        switch target {
        case .ws(let service, let method):
            ["service": .string(service), "method": .string(method), "parameters": .object(parameters)]
        case .sysbus:
            ["parameters": .object(parameters)]
        }
    }

    /// The body as sent: for `/ws`, "service", "method" and "parameters" in that order, like pyinternetbox.
    var bodyText: String {
        switch target {
        case .ws(let service, let method):
            var text = "{\"service\":"
            JSONValue.writeString(service, to: &text)
            text += ",\"method\":"
            JSONValue.writeString(method, to: &text)
            text += ",\"parameters\":" + JSONValue.object(parameters).jsonString() + "}"
            return text
        case .sysbus:
            return body.jsonString()
        }
    }

    /// The function's name in the router's own terms, e.g. "NMC/Wifi:get" or "Devices.Device.HGW:getEventLog".
    public var endpoint: String {
        switch target {
        case .ws(let service, let method): "\(service):\(method)"
        case .sysbus(let path): path
        }
    }

    /// The method part of the endpoint, e.g. "get" or "getEventLog".
    public var methodName: String {
        switch target {
        case .ws(_, let method): method
        case .sysbus(let path): path.split(separator: ":").last.map(String.init) ?? path
        }
    }
}
