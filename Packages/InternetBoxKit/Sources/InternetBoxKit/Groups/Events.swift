import Foundation

extension InternetBox {
    /// Event logs, and the event channels the router pushes events through (events.py, 03 › Event channels).
    public struct Events: Sendable {
        let connection: any RouterConnection

        /// How long an event poll may take: the router holds it for 10 s while there are no events (08 › H7), so
        /// this leaves room for a slow network (02 › Session).
        public static let pollTimeout: Duration = .seconds(45)

        /// The traffic history of a Wi-Fi device or an Ethernet port: 100 samples of a Wi-Fi device, or 72 of a port,
        /// one every 15 s, oldest first (04 › Sources, S5 and S6).
        ///
        /// - Parameter mac: a device's MAC address, or a port's name, "ETH0" to "ETH4".
        ///
        /// For a wired device, the router answers "not found" (404). An Internet Box 5 Pro also answered so for Wi-Fi
        /// devices that weren't connected. (events.py: log)
        public func log(mac: String) async throws -> RouterAnswer {
            try await connection.call(.ws("Devices.Device.\(mac.uppercased())", "getEventLog", ["type": "network"]))
        }

        /// Opens an event channel with these subscriptions, and answers at once with its ID (`channelid`). Read its
        /// events with `poll(id:)`.
        ///
        /// - Parameter events: subscriptions, each `{"service": …, "event": …}`, with `"data"` for events that take
        ///   it, e.g. `{"types": "sysinfo"}`, or `{"handler": …}`. They can be mixed.
        ///
        /// (events.py: open_channel)
        public func openChannel(events: [JSONValue]) async throws -> RouterAnswer {
            try await connection.call(.ws("eventmanager", "open_channel", ["events": .array(events)]))
        }

        /// Adds subscriptions to an open channel. (events.py: subscribe)
        public func subscribe(events: [JSONValue], id: Int) async throws -> RouterAnswer {
            try await connection.call(
                .ws("eventmanager", "subscribe", ["channelid": JSONValue(id), "events": .array(events)]))
        }

        /// Removes subscriptions from an open channel. (events.py: unsubscribe)
        public func unsubscribe(events: [JSONValue], id: Int) async throws -> RouterAnswer {
            try await connection.call(
                .ws("eventmanager", "unsubscribe", ["channelid": JSONValue(id), "events": .array(events)]))
        }

        /// The events of a channel (long polling): answers at once if there are any, otherwise after 10 s with none
        /// (08 › H7). Poll again straight away, or the router closes the channel. It waits outside the limit of 3
        /// requests at a time, with its own timeout (02 › Session). (events.py: poll)
        public func poll(id: Int) async throws -> RouterAnswer {
            var call = RouterCall.ws("eventmanager", "get_events", ["channelid": JSONValue(id)])
            call.longPoll = true
            call.timeout = Self.pollTimeout
            return try await connection.call(call)
        }

        /// Opens an event channel with each device's "network" events. (events.py: device_network)
        public func deviceNetwork(macs: [String]) async throws -> RouterAnswer {
            let events = macs.map { mac -> JSONValue in
                [
                    "service": .string("Devices.Device.\(mac.uppercased())"), "event": "network",
                    "data": ["types": "network"],
                ]
            }
            return try await openChannel(events: events)
        }

        /// Opens an event channel with the Ethernet ports' "network" events, and the wired devices' updates.
        ///
        /// - Parameter ports: e.g. ["ETH1", "ETH4"]; nil for ETH0 to ETH4.
        ///
        /// (events.py: ethernet_ports)
        public func ethernetPorts(_ ports: [String]? = nil) async throws -> RouterAnswer {
            let ports = ports ?? ["ETH0", "ETH1", "ETH2", "ETH3", "ETH4"]
            let events: [JSONValue] =
                [["service": "Devices.Device", "event": "eth_device_updated"]]
                + ports.map { port in
                    ["service": .string("Devices.Device.\(port)"), "event": "network", "data": ["types": "network"]]
                }
            return try await openChannel(events: events)
        }
    }
}
