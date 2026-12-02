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
    /// dhcp.py
    public var dhcp: DHCP { DHCP(connection: connection) }
    /// dns.py
    public var dns: DNS { DNS(connection: connection) }
    /// dyndns.py
    public var dyndns: DynDNS { DynDNS(connection: connection) }
    /// events.py
    public var events: Events { Events(connection: connection) }
    /// firewall.py
    public var firewall: Firewall { Firewall(connection: connection) }
    /// http_service.py
    public var httpService: HTTPService { HTTPService(connection: connection) }
    /// lan.py
    public var lan: LAN { LAN(connection: connection) }
    /// led.py
    public var led: LED { LED(connection: connection) }
    /// mitigation.py
    public var mitigation: Mitigation { Mitigation(connection: connection) }
    /// mst.py
    public var mst: MST { MST(connection: connection) }
    /// nmc.py
    public var nmc: NMC { NMC(connection: connection) }
    /// scheduler.py
    public var scheduler: Scheduler { Scheduler(connection: connection) }
    /// speedtest.py
    public var speedtest: SpeedTest { SpeedTest(connection: connection) }
    /// sysbus.py
    public var sysbus: Sysbus { Sysbus(connection: connection) }
    /// temperature.py
    public var temperature: Temperature { Temperature(connection: connection) }
    /// wifi.py
    public var wifi: WiFi { WiFi(connection: connection) }
    /// wireguard.py
    public var wireguard: WireGuard { WireGuard(connection: connection) }
}
