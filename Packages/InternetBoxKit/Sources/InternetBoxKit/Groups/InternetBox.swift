import Foundation

/// The router's functions, in pyinternetbox's groups (02 › The API groups). One type per resource group, one function
/// per Python method, with the same names in Swift's style.
public struct InternetBox: Sendable {
    public let connection: any RouterConnection

    public init(connection: any RouterConnection) {
        self.connection = connection
    }

    /// devices.py
    public var devices: Devices { Devices(connection: connection) }
    /// lan.py
    public var lan: LAN { LAN(connection: connection) }
    /// nmc.py
    public var nmc: NMC { NMC(connection: connection) }
    /// sysbus.py
    public var sysbus: Sysbus { Sysbus(connection: connection) }
    /// wifi.py
    public var wifi: WiFi { WiFi(connection: connection) }
    /// wireguard.py
    public var wireguard: WireGuard { WireGuard(connection: connection) }
}
