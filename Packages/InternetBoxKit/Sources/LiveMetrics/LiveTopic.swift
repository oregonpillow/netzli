import Foundation
import InternetBoxKit

/// What a screen watches (04 › The engine). The engine reads the sources a topic needs while at least one subscriber
/// watches it.
public enum LiveTopic: Hashable, Sendable {
    /// The internet's speed, for Live: its history (S1) once, then its counters (S2) at the pace.
    case internet
    /// The internet's last minutes, for Home: its history (S1) every 30 s.
    case internetHistory
    /// Each Wi-Fi access point's counters (S3), the guest ones too, and the home network's (S4).
    case networks
    /// The guest access points' counters (S3): the guest Wi-Fi's traffic, which is a device's when it's the only one
    /// there (04 › Guest Wi-Fi). `networks` reads them too.
    case guestNetwork
    /// The devices on the main Wi-Fi networks (S7, each main access point).
    case wifiDevices
    /// The Ethernet ports (S14), and the history of those with a link (S5).
    case ports
    /// One device. On Wi-Fi: its history (S6) once, then its access point's counters (S7). On guest Wi-Fi: its
    /// history every 15 s (04 › Guest Wi-Fi); the Internet Box 4 keeps none, so a device alone there watches
    /// `guestNetwork` too. On a cable: its port's history (S5), which is the device's traffic when it's alone on the
    /// port (04 › Wired devices).
    case device(mac: String, connection: DeviceConnection)
    /// The router's load, processor and memory, pushed by the router (S8), and its temperatures (S10).
    case health
    /// The Wi-Fi radios (S11).
    case radios
    /// The fibre line (S12).
    case fibre

    /// The topic as the engine keeps it: the MAC address and the port in upper case, as the router writes them, and
    /// without the band, which the engine doesn't need.
    var normalized: LiveTopic {
        guard case .device(let mac, let connection) = self else { return self }
        switch connection {
        case .wifi(_, let guest): return .device(mac: mac.uppercased(), connection: .wifi(band: nil, guest: guest))
        case .ethernet(let port): return .device(mac: mac.uppercased(), connection: .ethernet(port: port.uppercased()))
        case .other: return .device(mac: mac.uppercased(), connection: connection)
        }
    }
}

/// How often Live reads (01 › Settings, *Live updates*; 04 › Paces).
public enum LivePace: String, Sendable, Hashable, Codable, CaseIterable {
    case gentle
    case normal
    case fast

    /// How often the internet's counters are read (S2), in seconds.
    public var internetInterval: Double {
        switch self {
        case .gentle: 5
        case .normal: 2
        case .fast: 1
        }
    }

    /// How often the access points' counters are read (S3, S4), in seconds.
    public var networksInterval: Double { self == .gentle ? 10 : 5 }

    /// How often the devices on the main Wi-Fi networks are read (S7), in seconds.
    public var stationsInterval: Double {
        switch self {
        case .gentle: 10
        case .normal: 5
        case .fast: 2
        }
    }

    /// How often the Wi-Fi radios are read (S11), in seconds.
    public var radiosInterval: Double { self == .gentle ? 30 : 15 }
}

/// A source the engine reads (04 › Sources), for marking it unavailable: after "not found" (404) or "Permission
/// denied" the engine stops reading it until it starts again, and what depends on it hides.
public enum LiveSource: Hashable, Sendable {
    /// S1.
    case internetHistory
    /// S2.
    case internetCounters
    /// S3 or S4: the counters of an access point, e.g. "wl0", or of the "bridge".
    case interface(String)
    /// S7: the devices of an access point, e.g. "wl0".
    case stations(String)
    /// S6: a Wi-Fi device's history.
    case deviceHistory(String)
    /// S5: a port's history, e.g. "ETH3".
    case portHistory(String)
    /// S14: a port's link and devices.
    case port(String)
    /// S8: the event channel.
    case events
    /// S10.
    case temperatures
    /// S11: a radio, e.g. "wifi0_bcm".
    case radio(String)
    /// S12.
    case fibre
}
