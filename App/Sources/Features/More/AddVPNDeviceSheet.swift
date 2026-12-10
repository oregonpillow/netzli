import InternetBoxKit
import SwiftUI
import UniformTypeIdentifiers

/// *Add a VPN device* (01 › More, *Remote access*): a name, whether it may reach the devices at home, and where it
/// finds the router. Face ID or the passcode first, as the result shows its configuration (`wireguard.add_client`'s
/// result is secret). The router doesn't keep its private key, so the app keeps the configuration, to show it again on
/// the device's screen (07 › P3.8).
struct AddVPNDeviceSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(RouterStore.self) private var router
    @Environment(MoreStore.self) private var more
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var name = ""
    @State private var reachesHome = true
    /// A DynDNS host name, or nil for the public IP address. The first host name until one is chosen.
    @State private var endpoint: String?
    @State private var choseEndpoint = false
    @State private var adding = false
    /// The new device's configuration.
    @State private var added: VPNConfiguration?
    /// Whether this iPhone kept it, to show it again; if not, it's shown only now.
    @State private var kept = false

    /// The DynDNS host names that are on: they follow the public IP address when it changes.
    private var hosts: [String] {
        (more.dynDNS.value ?? []).filter(\.isEnabled).map(\.hostname)
    }

    private var problem: VPNNameProblem? {
        VPNNameProblem.check(name, taken: (more.vpnClients.value ?? []).map(\.alias))
    }

    private var serverIsOff: Bool {
        more.vpnServer.value?.isEnabled == false
    }

    var body: some View {
        NavigationStack {
            if let added {
                VPNConfigurationView(
                    configuration: added, note: kept ? .kept : .shownOnlyNow, serverIsOff: serverIsOff
                ) { dismiss() }
            } else {
                form
            }
        }
        .changeHost()
        .interactiveDismissDisabled(adding || added != nil)
        .onChange(of: hosts, initial: true) { _, hosts in
            if !choseEndpoint { endpoint = hosts.first }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from My Swisscom, e.g. with a new DynDNS host name.
            if phase == .active, added == nil, hosts.isEmpty { Task { await more.loadDynDNS() } }
        }
    }

    private var form: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text(verbatim: "Anna-iPhone"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("vpnDeviceName")
            } footer: {
                switch problem {
                case .taken?:
                    Text("There's already a VPN device named “\(name)”.")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("vpnNameProblem")
                case .notAllowed?:
                    Text(VPNNameProblem.rule)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("vpnNameProblem")
                case .tooShort?, nil:
                    Text(VPNNameProblem.rule)
                }
            }
            Section {
                Toggle("Can reach devices at home", isOn: $reachesHome)
                    .accessibilityIdentifier("vpnReachesHome")
            } footer: {
                Text("Without the devices at home, it uses only the internet, through your home.")
            }
            Section {
                Picker(
                    "Finds your router at",
                    selection: Binding {
                        endpoint
                    } set: {
                        endpoint = $0
                        choseEndpoint = true
                    }
                ) {
                    ForEach(hosts, id: \.self) { host in
                        Text(verbatim: host).tag(Optional(host))
                    }
                    Text(publicAddress).tag(String?.none)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Finds your router at")
            } footer: {
                if !hosts.isEmpty {
                    Text("A host name follows your public IP address when it changes.")
                }
            }
            if hosts.isEmpty {
                Section {
                    Label {
                        Text("Set up DynDNS first, unless you have a fixed IP address.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    Link(destination: Self.routerSettings) {
                        Label("Set up DynDNS in My Swisscom", systemImage: "arrow.up.forward.app")
                    }
                    .accessibilityIdentifier("setUpDynDNS")
                } footer: {
                    Text(
                        "Your public IP address can change. The device then can't connect until you add it again. A DynDNS host name follows your public IP address, and Netzli offers it here."
                    )
                }
            }
            if serverIsOff {
                Section {
                    Label("The VPN is off. This device can connect once it's on.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .sheetTitle("Add a VPN device")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .disabled(adding)
            }
            ToolbarItem(placement: .confirmationAction) {
                if adding {
                    ProgressView()
                } else {
                    Button("Add") { Task { await add() } }
                        .disabled(problem != nil)
                        .accessibilityIdentifier("addVPNDeviceConfirm")
                }
            }
        }
    }

    /// My Swisscom's router settings, where DynDNS is set up.
    static let routerSettings = URL(string: "https://www.swisscom.ch/myswisscom/d?useCase=routerSettings")!

    /// "Public IP address, 203.0.113.1", or without it when it isn't known.
    private var publicAddress: String {
        guard let address = router.wan.value?.ipAddress, !address.isEmpty, address != "0.0.0.0" else {
            return String(localized: "Public IP address")
        }
        return String(localized: "Public IP address, \(address)")
    }

    private func add() async {
        adding = true
        defer { adding = false }
        guard await app.secrets.unlock(reason: String(localized: "Show the VPN device's configuration")) else { return }
        let name = name
        let outcome = await changes.perform(Self.change(name: name, endpoint: endpoint, reachesHome: reachesHome))
        if let text = outcome.result?.status?.stringValue {
            // After the read-back, which deletes the configurations that no longer work.
            kept = more.vpnConfigurations.keep(text, for: name)
            added = VPNConfiguration(name: name, text: text)
        }
    }

    /// `wireguard.add_client`. Without `endpoint`, the router's public IPv4 address: the kit reads it as it adds.
    static func change(name: String, endpoint: String?, reachesHome: Bool) -> Change<RouterAnswer> {
        var arguments: [String: JSONValue] = ["name": .string(name), "intranet_access": .bool(reachesHome)]
        if let endpoint { arguments["endpoint"] = .string(endpoint) }
        return Change("wireguard.add_client", arguments: arguments) {
            try await $0.wireguard.addClient(name: name, endpoint: endpoint, intranetAccess: reachesHome)
        }
    }
}

/// What's wrong with a new VPN device's name, as `wireguard.add_client` checks it (`InternetBox.WireGuard.isClientName`).
enum VPNNameProblem: Equatable {
    /// Empty, or 1 or 2 allowed characters: it can still become a name. The footer says the rule, without red.
    case tooShort
    /// It can't become a name: a character that isn't allowed, a first character that isn't a letter, or more than 16.
    case notAllowed
    /// Another VPN device has it.
    case taken

    static var rule: String {
        String(localized: "3 to 16 letters, digits, - or _, starting with a letter.")
    }

    static func check(_ name: String, taken: [String]) -> VPNNameProblem? {
        if InternetBox.WireGuard.isClientName(name) { return taken.contains(name) ? .taken : nil }
        return name.isEmpty || name.wholeMatch(of: /[a-zA-Z][a-zA-Z0-9_-]?/) != nil ? .tooShort : .notAllowed
    }
}

/// A VPN device's configuration, from `wireguard.add_client` or the Keychain (`VPNConfigurations`): a secret, never in
/// a file.
struct VPNConfiguration: Transferable, Identifiable {
    var name: String
    var text: String

    var id: String { name }

    /// To the WireGuard app as a `.conf` file, without a file on disk.
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .wireGuardConfiguration) { configuration in
            Data(configuration.text.utf8)
        }
        .suggestedFileName { "\($0.name).conf" }
    }
}

extension UTType {
    /// A WireGuard configuration file, `.conf`, as the WireGuard app declares it (its Info.plist) and opens it. Netzli's
    /// Info.plist imports it.
    static let wireGuardConfiguration = UTType(importedAs: "com.wireguard.config.quick", conformingTo: .text)
}

/// A VPN device's configuration (01 › More, *Remote access*): a QR code for the WireGuard app on another device, and
/// *Send to WireGuard* for the one on this iPhone. The app switcher doesn't show it. Just after adding the device, it
/// doesn't close in the background, unlike other secret screens: it may be shown only now. Shown again from the
/// device's screen, it does (`ShowVPNConfigurationButton`).
struct VPNConfigurationView: View {
    /// Where the configuration is kept, which its note says.
    enum Note {
        /// Just added, and kept on this iPhone.
        case kept
        /// Just added, but the Keychain refused to keep it.
        case shownOnlyNow
        /// Shown again, from the VPN device's screen.
        case shownAgain

        var text: LocalizedStringKey {
            switch self {
            case .kept:
                "Keep it safe. It's kept on this iPhone only, so you can show it again on the VPN device's screen."
            case .shownOnlyNow: "Keep it safe. It's shown only now: the router doesn't keep the private key."
            case .shownAgain: "Keep it safe. It's kept on this iPhone only: the router doesn't keep the private key."
            }
        }
    }

    var configuration: VPNConfiguration
    var note: Note
    var serverIsOff: Bool
    var done: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let code = QRCode.image(for: configuration.text, scale: 8) {
                    Image(uiImage: code)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 300)
                        .padding(12)
                        .background(.white, in: .rect(cornerRadius: 12))
                        .accessibilityLabel("QR code with the configuration of “\(configuration.name)”")
                        .accessibilityIdentifier("vpnQRCode")
                }
                Text(
                    "Scan it with the WireGuard app on the other device, or send it to the WireGuard app on this iPhone."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                ShareLink(item: configuration, preview: SharePreview(configuration.name + ".conf")) {
                    Label("Send to WireGuard", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                Label(note.text, systemImage: "exclamationmark.shield")
                if serverIsOff {
                    Label("The VPN is off. This device can connect once it's on.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle(configuration.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: done)
            }
        }
        .onAppear { app.secrets.screenOpened() }
        .onDisappear { app.secrets.screenClosed() }
    }
}

#Preview {
    DemoPreview {
        AddVPNDeviceSheet()
    }
}

#Preview("The configuration") {
    NavigationStack {
        VPNConfigurationView(
            configuration: VPNConfiguration(
                name: "Lena-iPad",
                text: """
                    [Interface]
                    PrivateKey = gICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIA=
                    Address = 10.0.1.4/32
                    DNS = 192.168.0.254

                    [Peer]
                    PublicKey = AwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwM=
                    AllowedIPs = 0.0.0.0/0
                    Endpoint = muellers.example.net:51820
                    """),
            note: .kept, serverIsOff: true, done: {})
    }
    .environment(AppModel.preview())
}
