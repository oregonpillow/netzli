import Foundation
import InternetBoxKit

/// Where each tab is in a window (02 › The app, *Navigation*): the app has no URL scheme, so Home's cards and alerts,
/// notifications and Shortcuts open screens through this. On the iPad, each window has its own (07 › P8.1).
@MainActor
@Observable
final class Navigator {
    enum Tab: Hashable {
        case home, live, devices, wifi, more
    }

    var tab = Tab.home
    var homePath: [Route] = []
    var livePath: [Route] = []
    var devicesPath: [Route] = []
    var wifiPath: [Route] = []
    var morePath: [Route] = []
    /// The device list's filter, e.g. *Blocked* from Home's alert.
    var devicesFilter = DeviceList.Filter.all
    /// The device list's search, e.g. an address from Home's alert about IP address conflicts.
    var devicesSearch = ""
    /// Onboarding for another router, as a sheet: from Settings, or *Add it* in the banner.
    var addingRouter: AddRouter?

    func open(_ route: Route) {
        switch route {
        case .device:
            tab = .devices
            devicesPath = [route]
        case .internet, .speedTest, .blocking, .remoteAccess, .security, .network, .router, .shortcuts, .settings,
            .routers, .about:
            tab = .more
            morePath = [route]
        case .alerts:
            tab = .more
            morePath = [.settings, route]
        case .vpnClient:
            tab = .more
            morePath = [.remoteAccess, route]
        case .report:
            tab = .more
            morePath = [.about, route]
        case .band, .ports, .port, .routerHealth:
            tab = .live
            livePath = [route]
        case .radio, .neighbours:
            tab = .wifi
            wifiPath = [route]
        }
    }

    /// Back to Home, e.g. for another router.
    func reset() {
        tab = .home
        homePath = []
        livePath = []
        devicesPath = []
        wifiPath = []
        morePath = []
        devicesFilter = .all
        devicesSearch = ""
    }

    func showDevices(filter: DeviceList.Filter = .all, search: String = "") {
        devicesFilter = filter
        devicesSearch = search
        devicesPath = []
        tab = .devices
    }
}

/// A screen that's pushed onto a tab's stack.
enum Route: Hashable {
    case device(String)
    /// The devices on a band of the main Wi-Fi, with their speeds (01 › Live).
    case band(WiFiBand)
    /// The Ethernet ports, and a port (01 › Live, *Port*).
    case ports
    case port(String)
    /// The router's load, processor, memory and temperatures, as gathered while the app is open (01 › Live).
    case routerHealth
    /// (A) A band's radio: its channel and width, and how busy the channel is (01 › Wi-Fi).
    case radio(WiFiBand)
    /// (A) The Wi-Fi networks around the router, from a scan, starting on a band (01 › Wi-Fi).
    case neighbours(WiFiBand)
    case internet
    case speedTest
    case blocking
    case remoteAccess
    /// A VPN device, by its name.
    case vpnClient(String)
    /// (A) The firewall, UPnP, port forwarding and the DMZ (01 › More).
    case security
    case network
    case router
    /// More › Shortcuts: ideas for the app's actions (06 › *More › Shortcuts*).
    case shortcuts
    case settings
    /// Settings › Alerts (06 › Alerts).
    case alerts
    case routers
    case about
    /// Report a problem (01 › *Reporting a problem*).
    case report
}
