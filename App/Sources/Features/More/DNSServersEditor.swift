import InternetBoxKit
import SwiftUI

/// (A) The DNS servers the router gives devices, for IPv4 or IPv6 (01 › Network): the router, or up to two servers,
/// e.g. a Pi-hole. They're checked as they're typed, as the router's web page checks its two fields (03). Saving doesn't
/// ask: devices use the new servers when they next reconnect.
struct DNSServersEditor: View {
    /// What the editor opens with: an IP version, and its servers now.
    struct Target: Hashable, Identifiable {
        var version: InternetBox.DNS.Version
        var servers: [String]

        var id: Int { version.rawValue }
    }

    var target: Target
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DNSServersDraft
    @State private var saving = false

    init(target: Target) {
        self.target = target
        _draft = State(initialValue: DNSServersDraft(version: target.version, servers: target.servers))
    }

    /// What Save sends; nil while something's missing or wrong, or nothing changed.
    private var servers: [String]? {
        guard let servers = draft.servers, servers != target.servers else { return nil }
        return servers
    }

    var body: some View {
        NavigationStack {
            form
                .sheetTitle(target.version == .ipv4 ? "DNS servers for IPv4" : "DNS servers for IPv6")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .disabled(saving)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if saving {
                            ProgressView()
                        } else {
                            Button("Save") {
                                guard let servers else { return }
                                saving = true
                                Task {
                                    let saved =
                                        await changes.perform(Self.change(servers, version: target.version)).result
                                        != nil
                                    saving = false
                                    if saved { dismiss() }
                                }
                            }
                            .disabled(servers == nil)
                            .accessibilityIdentifier("saveDNS")
                        }
                    }
                }
        }
        .changeHost()
        .interactiveDismissDisabled(saving)
    }

    private var form: some View {
        Form {
            Section {
                Picker("DNS servers", selection: $draft.usesRouter) {
                    Text("The router (default)").tag(true)
                    Text("Other servers").tag(false)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("dnsChoice")
            } footer: {
                if draft.usesRouter {
                    Text("Devices ask the router. This is how it's set up at first.")
                }
            }
            if !draft.usesRouter {
                Section {
                    Menu {
                        ForEach(PublicDNSService.all.filter { !$0.servers(draft.version).isEmpty }) { service in
                            Button {
                                draft.use(service)
                            } label: {
                                Text(verbatim: service.name)
                                Text(verbatim: service.servers(draft.version).joined(separator: ", "))
                            }
                        }
                    } label: {
                        Label("Public DNS services", systemImage: "list.bullet")
                    }
                    .accessibilityIdentifier("dnsServices")
                    field(
                        "First server", text: $draft.first,
                        example: draft.version == .ipv4 ? "192.168.1.53" : "2606:4700:4700::1111"
                    )
                    .accessibilityIdentifier("dnsFirst")
                    field("Second server", text: $draft.second, example: nil)
                        .accessibilityIdentifier("dnsSecond")
                    if let problem = draft.problem {
                        Text(problem)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("dnsProblem")
                    }
                } header: {
                    Text("Servers")
                } footer: {
                    Text(
                        "For example a Pi-hole at home, or a public DNS service. If these servers don't answer, devices can't open websites. Devices use the new servers when they next reconnect."
                    )
                }
            }
        }
        .disabled(saving)
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, example: String?) -> some View {
        TextField(title, text: text, prompt: example.map { Text(verbatim: $0) } ?? Text("Optional"))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(draft.version == .ipv4 ? .numbersAndPunctuation : .asciiCapable)
            .monospacedDigit()
    }

    /// The control's key, which shows the change's progress on Network's row.
    static func key(_ version: InternetBox.DNS.Version) -> String { "dns-\(version.rawValue)" }

    /// `dns.set_device_servers` or `dns.set_device_servers_ipv6`, which don't ask.
    static func change(_ servers: [String], version: InternetBox.DNS.Version) -> Change<RouterAnswer> {
        Change(
            version == .ipv4 ? "dns.set_device_servers" : "dns.set_device_servers_ipv6",
            arguments: ["servers": .array(servers.map(JSONValue.string))], key: key(version)
        ) { box in
            switch version {
            case .ipv4: try await box.dns.setDeviceServers(servers)
            case .ipv6: try await box.dns.setDeviceServersIPv6(servers)
            }
        }
    }
}

/// A public DNS service, to fill in the fields with (01 › Network).
struct PublicDNSService: Hashable, Identifiable {
    var name: String
    var ipv4: [String]
    var ipv6: [String]

    var id: String { name }

    func servers(_ version: InternetBox.DNS.Version) -> [String] {
        version == .ipv4 ? ipv4 : ipv6
    }

    /// Swisscom's, with Internet-Guard, which blocks dangerous websites (what the router asks at first), and without;
    /// for IPv4 only. Then well-known ones; Quad9 is based in Switzerland.
    static let all = [
        PublicDNSService(
            name: String(localized: "Swisscom with Internet-Guard"), ipv4: ["193.5.23.23", "193.247.204.23"], ipv6: []),
        PublicDNSService(
            name: String(localized: "Swisscom without Internet-Guard"), ipv4: ["193.5.23.6", "193.247.204.6"], ipv6: []),
        PublicDNSService(
            name: "Cloudflare", ipv4: ["1.1.1.1", "1.0.0.1"], ipv6: ["2606:4700:4700::1111", "2606:4700:4700::1001"]),
        PublicDNSService(
            name: "Google", ipv4: ["8.8.8.8", "8.8.4.4"], ipv6: ["2001:4860:4860::8888", "2001:4860:4860::8844"]),
        PublicDNSService(name: "Quad9", ipv4: ["9.9.9.9", "149.112.112.112"], ipv6: ["2620:fe::fe", "2620:fe::9"]),
    ]
}

/// What the DNS servers' editor holds: the router, or the two fields.
struct DNSServersDraft: Hashable {
    var version: InternetBox.DNS.Version
    var usesRouter: Bool
    var first: String
    var second: String

    init(version: InternetBox.DNS.Version, servers: [String]) {
        self.version = version
        usesRouter = servers.isEmpty
        first = servers.first ?? ""
        second = servers.dropFirst().first ?? ""
    }

    /// Fills in the fields with a public service's servers.
    mutating func use(_ service: PublicDNSService) {
        let servers = service.servers(version)
        first = servers.first ?? ""
        second = servers.dropFirst().first ?? ""
    }

    /// The fields that aren't empty, without spaces around them.
    private var entered: [String] {
        [first, second].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// What's wrong with the first field that isn't an address of the version, in the app's words.
    var problem: String? {
        guard !usesRouter,
            let wrong = entered.first(where: { (try? InternetBox.DNS.checkedServer($0, version: version)) == nil })
        else { return nil }
        return switch version {
        case .ipv4: String(localized: "“\(wrong)” isn't an IPv4 address, such as 192.168.1.53.")
        case .ipv6: String(localized: "“\(wrong)” isn't an IPv6 address, such as 2606:4700:4700::1111.")
        }
    }

    /// The servers as the router keeps them: none for the router; nil while one is wrong, or none is entered.
    var servers: [String]? {
        guard !usesRouter else { return [] }
        let checked = entered.compactMap { try? InternetBox.DNS.checkedServer($0, version: version) }
        guard !checked.isEmpty, checked.count == entered.count else { return nil }
        return checked
    }
}

#Preview("IPv4") {
    DemoPreview(advanced: true) {
        DNSServersEditor(target: .init(version: .ipv4, servers: ["192.168.0.53"]))
    }
}

#Preview("IPv6") {
    DemoPreview(advanced: true) {
        DNSServersEditor(target: .init(version: .ipv6, servers: []))
    }
}
