import InternetBoxKit
import SwiftUI

/// The More tab (01 › More), with Security in Advanced mode.
struct MoreView: View {
    @Environment(RouterStore.self) private var router
    @Environment(\.listSelection) private var selection

    var body: some View {
        List(selection: selection) {
            Section {
                NavigationLink(value: Route.internet) {
                    Label("Internet", systemImage: "globe")
                }
                if router.capabilities?.has("speedtest.status") != false {
                    NavigationLink(value: Route.speedTest) {
                        Label("Speed test", systemImage: "gauge.with.needle")
                    }
                }
                NavigationLink(value: Route.blocking) {
                    Label("Internet blocking", systemImage: "hand.raised")
                }
                NavigationLink(value: Route.security) {
                    Label("Security", systemImage: "shield.lefthalf.filled")
                }
                .advanced()
                if router.capabilities?.hasWireGuard != false {
                    NavigationLink(value: Route.remoteAccess) {
                        Label("Remote access", systemImage: "lock.shield")
                    }
                }
                NavigationLink(value: Route.network) {
                    Label("Network", systemImage: "point.3.connected.trianglepath.dotted")
                }
                NavigationLink(value: Route.router) {
                    Label("Router", systemImage: "wifi.router")
                }
            }
            Section {
                NavigationLink(value: Route.shortcuts) {
                    Label("Shortcuts", systemImage: "square.2.layers.3d")
                }
                NavigationLink(value: Route.settings) {
                    Label("Settings", systemImage: "gear")
                }
            }
        }
        .navigationTitle("More")
    }
}

/// More › Internet (01): the connection, the fibre line, and the traffic since the router started.
struct InternetView: View {
    @Environment(RouterStore.self) private var router
    @Environment(MoreStore.self) private var more

    var body: some View {
        List {
            Section {
                LoadedRows(router.wan, retry: { await more.loadInternet() }) {
                    LabeledContent("Connection", value: connection)
                    if let wan = router.wan.value {
                        if let protocolName = wan.connectionProtocol, !protocolName.isEmpty {
                            LabeledContent("Protocol", value: protocolName.uppercased())
                        }
                        if let address = wan.ipAddress, !address.isEmpty {
                            CopyableRow(title: "Public IPv4 address", value: address)
                        }
                        if let address = wan.ipv6Address, !address.isEmpty {
                            CopyableRow(title: "Public IPv6 address", value: address)
                        }
                        if let gateway = wan.remoteGateway, !gateway.isEmpty {
                            CopyableRow(title: "Gateway", value: gateway)
                        }
                        if let servers = wan.dnsServers, !servers.isEmpty {
                            CopyableRow(
                                title: "DNS servers",
                                value: servers.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                                    .joined(separator: "\n"))
                        }
                    } else {
                        LabeledContent("Public IPv4 address", value: "203.0.113.1")
                        LabeledContent("Gateway", value: "203.0.113.4")
                    }
                }
            } footer: {
                UpdatedLabel(date: router.wan.updated)
            }
            if !more.traffic.isHidden {
                Section {
                    LoadedRows(more.traffic, retry: { await more.loadInternet() }) {
                        if let traffic = more.traffic.value {
                            if let received = traffic.rxBytes {
                                LabeledContent("Downloaded", value: Words.bytes(received))
                            }
                            if let sent = traffic.txBytes {
                                LabeledContent("Uploaded", value: Words.bytes(sent))
                            }
                        } else {
                            LabeledContent("Downloaded", value: "100 GB")
                            LabeledContent("Uploaded", value: "10 GB")
                        }
                    }
                } header: {
                    Text("Since the router started")
                }
            }
            if router.capabilities?.line.kind ?? .fibre == .fibre, !router.fibre.isHidden {
                FibreSection(fibre: router.fibre) { await more.loadInternet() }
            }
        }
        .navigationTitle("Internet")
        .refreshing { await more.loadInternet() }
        .task { await more.loadInternet() }
    }

    /// "Fibre · connected".
    private var connection: String {
        let line = Words.line(router.wan.value, capabilities: router.capabilities) ?? String(localized: "Internet")
        guard let wan = router.wan.value else { return line }
        return wan.isConnected ? String(localized: "\(line) · connected") : String(localized: "\(line) · not connected")
    }
}

/// The fibre line: the optical power received and sent, with a word, the line's rates and the PON mode.
private struct FibreSection: View {
    var fibre: Loaded<FibreLine>
    var retry: () async -> Void

    var body: some View {
        Section {
            LoadedRows(fibre, retry: retry) {
                if let power = fibre.value?.receivedPowerDBm, let signal = fibre.value?.signal {
                    LabeledContent("Signal received") {
                        Text("\(Words.fibre(signal)) · \(Words.dBm(power))")
                            .foregroundStyle(signal == .weak ? Color.orange : Color.secondary)
                    }
                } else if fibre.value == nil {
                    LabeledContent("Signal received", value: "Good · -17.5 dBm")
                }
                if let power = fibre.value?.transmittedPowerDBm {
                    LabeledContent("Signal sent", value: Words.dBm(power))
                }
                if let down = fibre.value?.downstreamMaxKbps, let up = fibre.value?.upstreamMaxKbps, down > 0 {
                    LabeledContent("Line rate", value: "↓ \(Words.bitRate(kbps: down)) · ↑ \(Words.bitRate(kbps: up))")
                }
                if let mode = fibre.value?.ponMode {
                    LabeledContent("Fibre type", value: mode)
                }
            }
        } header: {
            Text("Fibre")
        } footer: {
            Text("The line's rate is what the fibre can carry, not your subscription's speed.")
        }
    }
}

#Preview("More") {
    DemoPreview {
        NavigationStack {
            MoreView()
                .withRoutes()
        }
    }
}

#Preview("Internet") {
    DemoPreview {
        NavigationStack {
            InternetView()
        }
    }
}
