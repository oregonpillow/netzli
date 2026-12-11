import SwiftUI

/// A topic that *Learn more…* explains, under a section's note (01 › *Learn more*): what it is, why you'd use it, and
/// what's good to know, in plain words. Each shows only where its setting does, so the Advanced ones only in Advanced
/// mode.
enum Explanation: String, Identifiable, CaseIterable {
    /// (A) The Wi-Fi tab's band steering.
    case bandSteering
    /// (A) A band's radio screen: the bands, channels and widths, and the band's switch.
    case bands
    /// The Wi-Fi tab's guest network.
    case guestNetwork
    /// A device's network, and More › Network's fixed IP addresses.
    case fixedIPAddress
    /// A device's *Wake up*.
    case wakeOnLAN
    /// (A) More › Network's DNS servers.
    case dnsServers
    /// More › Remote access.
    case vpn
    /// (A) More › Security's port forwarding, and a device's.
    case portForwarding
    /// (A) More › Security's DMZ.
    case dmz
    /// (A) More › Security's firewall.
    case firewall
    /// (A) More › Security's UPnP.
    case upnp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bandSteering: String(localized: "Band steering")
        case .bands: String(localized: "Bands and channels")
        case .guestNetwork: String(localized: "Guest network")
        case .fixedIPAddress: String(localized: "Fixed IP address")
        case .wakeOnLAN: String(localized: "Wake-on-LAN")
        case .dnsServers: String(localized: "DNS servers")
        case .vpn: String(localized: "VPN")
        case .portForwarding: String(localized: "Port forwarding")
        case .dmz: String(localized: "DMZ")
        case .firewall: String(localized: "Firewall")
        case .upnp: String(localized: "UPnP")
        }
    }

    var whatItIs: String {
        switch self {
        case .bandSteering:
            String(
                localized:
                    "The router moves each device between 2.4 and 5 GHz, to the band that works best for it where it is. Both bands have the same name, so your devices see one network."
            )
        case .bands:
            String(
                localized:
                    "2.4 GHz reaches furthest, also through walls, but is the slowest. 5 GHz is faster and reaches less far. 6 GHz is the fastest and reaches least, and only newer devices use it. Each band has channels: your Wi-Fi uses one, as wide as its channel width."
            )
        case .guestNetwork:
            String(
                localized:
                    "A second Wi-Fi network, with its own name and password. Devices on it get the internet, but can't reach your devices at home."
            )
        case .fixedIPAddress:
            String(
                localized:
                    "Each device on your network has an IP address, which the router gives it, and which can change from time to time. A fixed IP address is one the router keeps for a device: it always gets the same one."
            )
        case .wakeOnLAN:
            String(localized: "Wake up sends a message over your network that tells a sleeping computer to start.")
        case .dnsServers:
            String(
                localized:
                    "DNS turns names like swisscom.ch into the addresses devices connect to. Your devices ask the router, and the router usually asks Swisscom's DNS servers."
            )
        case .vpn:
            String(
                localized:
                    "A VPN connects a phone or laptop away from home to your router, in an encrypted connection over the internet. Your router uses WireGuard: each VPN device gets a configuration of its own."
            )
        case .portForwarding:
            String(
                localized:
                    "Connections from the internet usually stop at the router. A port forwarding rule sends those on one port, a numbered door, to a device at home."
            )
        case .dmz:
            String(
                localized:
                    "The DMZ sends one device every connection from the internet that no port forwarding rule takes.")
        case .firewall:
            String(
                localized:
                    "The firewall decides which connections from the internet reach your devices. Over IPv4, none do, except through port forwarding or the DMZ. Over IPv6, each device has an address of its own on the internet, and the mode decides."
            )
        case .upnp:
            String(
                localized:
                    "With UPnP, a device at home opens a port for itself, without a port forwarding rule from you. Those ports show under Port forwarding."
            )
        }
    }

    var whyUseIt: String {
        switch self {
        case .bandSteering:
            String(
                localized:
                    "Devices stay connected as you move around: far from the router they use 2.4 GHz, which reaches further, and close to it 5 GHz, which is faster."
            )
        case .bands:
            String(
                localized:
                    "If Wi-Fi is slow, neighbours' networks may use the same channel: Nearby networks shows which are busy. Another channel, or a narrower width, can help. A band you don't need can be turned off."
            )
        case .guestNetwork:
            String(
                localized:
                    "Visitors get the internet without your home Wi-Fi's password. Turn it off when they leave, or let it turn off by itself, e.g. after 4 hours."
            )
        case .fixedIPAddress:
            String(
                localized:
                    "Port forwarding, the DMZ and some apps find a device by its address, e.g. a game console, a NAS, a printer or a Pi-hole. With a fixed address, they keep finding it."
            )
        case .wakeOnLAN:
            String(
                localized:
                    "Start a computer or a NAS without going to it, e.g. to use its files from another room, or from away through the VPN."
            )
        case .dnsServers:
            String(
                localized:
                    "To block ads and trackers for the whole home with a DNS server of your own, e.g. a Pi-hole, or to use another service, e.g. Quad9."
            )
        case .vpn:
            String(
                localized:
                    "Reach your devices at home from anywhere, e.g. a NAS or a camera, and use Netzli. On public Wi-Fi, e.g. in a hotel, your traffic goes safely through your home."
            )
        case .portForwarding:
            String(
                localized:
                    "To run something at home that others reach from the internet, e.g. a game server, a NAS or a camera."
            )
        case .dmz:
            String(
                localized:
                    "Rarely needed: for a device that needs many ports without saying which, e.g. a router of your own behind this one."
            )
        case .firewall:
            String(
                localized:
                    "Strict protects the most: over IPv6 too, only your devices start connections. Standard lets the internet reach your devices over IPv6, except for some common services. Off is only for testing."
            )
        case .upnp:
            String(
                localized:
                    "Game consoles and some apps need it for online games and voice chat. Without it, a console may show a strict or moderate NAT type."
            )
        }
    }

    var goodToKnow: String {
        switch self {
        case .bandSteering:
            String(
                localized:
                    "2.4 and 5 GHz need the same name and password. A device loses its connection for a moment when it's moved. Some devices, e.g. smart plugs, use only 2.4 GHz and may have trouble joining a network on both bands: if one does, turn band steering off."
            )
        case .bands:
            String(
                localized:
                    "Devices on the band lose their connection for a moment when its channel changes, the guest network's too. On 5 GHz channels 52 to 144, the router first listens for radar for about a minute. Turning a band off moves its devices to another band; those that can't move lose their connection. On an Internet-Box 5 Pro, a band that's off also stops Wi-Fi 7 devices from using several bands at once."
            )
        case .guestNetwork:
            String(
                localized:
                    "It shares the router's radios, and so its speed, with your home Wi-Fi. Turning it off disconnects everyone on it. Visitors can't use what's on your home network, e.g. your printer."
            )
        case .fixedIPAddress:
            String(
                localized:
                    "The device gets the address the next time it connects. The router knows the device by its MAC address: a device that changes it, as phones can with a private Wi-Fi address, doesn't get its fixed address."
            )
        case .wakeOnLAN:
            String(
                localized:
                    "The device must support Wake-on-LAN and have it turned on in its settings. It usually works only over a cable, and not every device wakes when it's shut down rather than asleep."
            )
        case .dnsServers:
            String(
                localized:
                    "Devices then ask those servers instead of the router: the names of your devices at home may stop working, and so may Swisscom's Internet-Guard, which blocks dangerous websites. If a server doesn't answer, websites don't open. Devices use the new servers once they reconnect."
            )
        case .vpn:
            String(
                localized:
                    "Anyone with a VPN device's configuration can get into your home network: keep it to yourself, and delete devices you don't use any more. VPN devices find your router by its DynDNS name: set one up first, unless your public IP address is fixed. Your home's upload speed limits how fast it is."
            )
        case .portForwarding:
            String(
                localized:
                    "Anyone on the internet can then reach the device on that port: keep it up to date, with a strong password. Give it a fixed IP address, so the rule keeps finding it. To reach your own devices from away, the VPN is safer."
            )
        case .dmz:
            String(
                localized:
                    "The device is open to the whole internet, on every port, without the router's protection. Port forwarding, or UPnP for game consoles, is safer. Give the device a fixed IP address, or another device may get its connections."
            )
        case .firewall:
            String(
                localized:
                    "With Strict, devices at home can't be reached over IPv6, e.g. for a game or a server, and apps that connect to each other directly may be slower."
            )
        case .upnp:
            String(
                localized:
                    "Any device can open ports, also one with a security flaw or malware. If nothing at home needs it, turn it off."
            )
        }
    }
}

/// *Learn more…* at the end of a section's note: opens the topic's explanation.
struct LearnMoreButton: View {
    let topic: Explanation
    @State private var showing = false

    init(_ topic: Explanation) {
        self.topic = topic
    }

    var body: some View {
        Button {
            showing = true
        } label: {
            // The note's small text, but a target of 44 points, as the accessibility audit asks.
            Text("Learn more…")
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .font(.footnote)
        .accessibilityHint(Text(topic.title))
        .accessibilityIdentifier("learnMore-\(topic.rawValue)")
        .sheet(isPresented: $showing) {
            ExplanationSheet(topic: topic)
        }
    }
}

/// A topic's explanation: what it is, why use it, and what's good to know. A full sheet rather than a half one, so
/// *Good to know* shows without dragging it up.
struct ExplanationSheet: View {
    let topic: Explanation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("What is it?") {
                    Text(topic.whatItIs)
                }
                Section("Why use it?") {
                    Text(topic.whyUseIt)
                }
                Section("Good to know") {
                    Text(topic.goodToKnow)
                }
            }
            .navigationTitle(topic.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#Preview("Band steering") {
    ExplanationSheet(topic: .bandSteering)
}

#Preview("Learn more…") {
    List {
        Section {
            Text(verbatim: "Band steering")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Moves devices between 2.4 and 5 GHz, to the band that suits them best.")
                LearnMoreButton(.bandSteering)
            }
        }
    }
}
