import InternetBoxKit
import SwiftUI

/// A network to share: a card of the Wi-Fi tab, one band or bands with the same name and password, or several cards
/// whose QR codes are the same (`merged(_:)`).
struct SharedNetwork: Identifiable, Hashable {
    var ssid: String
    var password: String?
    var encryption: String?
    var isHidden: Bool
    var isGuest: Bool
    /// The bands it's on, e.g. 2.4 and 5 GHz; none for one that isn't read from the router, e.g. after *Edit*.
    var bands: [WiFiBand] = []

    /// With the bands, as cards may have the same name, e.g. an Internet Box 5 Pro's.
    var id: String { "\(isGuest ? "guest" : "home")-\(ssid)-\(bands.map(\.rawValue).joined(separator: "+"))" }

    /// An open network, without a password.
    var isOpen: Bool { encryption?.caseInsensitiveCompare("None") == .orderedSame }

    /// Whether it can be shared: the password is known, e.g. not only the snapshot's network without it.
    var canShare: Bool { password != nil || isOpen }

    var qrText: String { WiFiQRCode.text(ssid: ssid, password: password, encryption: encryption, hidden: isHidden) }

    /// Whether it's `other`, a card's network, or has it merged in.
    func includes(_ other: SharedNetwork) -> Bool {
        guard isGuest == other.isGuest else { return false }
        return other.bands.isEmpty ? ssid == other.ssid : !Set(bands).isDisjoint(with: other.bands)
    }

    /// The cards' networks that can be shared, with those whose QR codes are the same as one. An Internet Box 5 Pro's
    /// 6 GHz network is WPA3 only, so it has a card of its own, though phones join it with the same name and password
    /// as the other bands: three codes that are the same would only make people choose.
    static func merged(_ cards: [[WiFiNetwork]]) -> [SharedNetwork] {
        var networks: [SharedNetwork] = []
        for network in cards.compactMap(SharedNetwork.init).filter(\.canShare) {
            let index = networks.firstIndex { $0.isGuest == network.isGuest && $0.qrText == network.qrText }
            if let index {
                networks[index].bands += network.bands
            } else {
                networks.append(network)
            }
        }
        return networks
    }
}

extension SharedNetwork {
    init?(card: [WiFiNetwork]) {
        guard let first = card.first, let ssid = first.ssid, !ssid.isEmpty else { return nil }
        self.init(
            ssid: ssid, password: first.password.flatMap { $0.isEmpty ? nil : $0 }, encryption: first.encryption,
            isHidden: card.contains { $0.isVisible == false }, isGuest: first.isGuest, bands: card.compactMap(\.band))
    }
}

extension WiFiStore {
    /// The networks *Share Wi-Fi* offers: the home network's cards, and the guest network's while it's on.
    var sharedNetworks: [SharedNetwork] {
        let guest = isGuestOn == true ? guestCards : []
        return SharedNetwork.merged(homeCards + guest)
    }
}

/// *Share Wi-Fi*: Face ID or the passcode first, as it shows the password (01 › Wi-Fi).
struct ShareWiFiButton: View {
    var card: [WiFiNetwork]?
    var title: LocalizedStringKey = "Share Wi-Fi"
    @Environment(AppModel.self) private var app
    @Environment(WiFiStore.self) private var wifi
    @State private var sharing: SharedNetwork?

    var body: some View {
        let network = card.flatMap(SharedNetwork.init)
        Button(title, systemImage: "qrcode") {
            Task {
                guard let network,
                    await app.secrets.unlock(reason: String(localized: "Show the Wi-Fi password"))
                else { return }
                sharing = network
            }
        }
        .disabled(network?.canShare != true)
        .fullScreenCover(item: $sharing) { network in
            let networks = wifi.sharedNetworks
            ShareWiFiView(networks: networks, selection: networks.first { $0.includes(network) }?.id ?? network.id)
        }
    }
}

/// The QR code that joins the Wi-Fi, with the name and password in large type, to share or print (01 › Wi-Fi).
struct ShareWiFiView: View {
    var networks: [SharedNetwork]
    @State var selection: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var image: UIImage?

    private var network: SharedNetwork? {
        networks.first { $0.id == selection } ?? networks.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if networks.count > 1 {
                        Picker("Network", selection: $selection) {
                            ForEach(networks) { network in
                                Text(Self.label(of: network, among: networks)).tag(network.id)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    if let network {
                        WiFiCard(network: network)
                        Text("Point the other phone's camera at the code to join.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding()
            }
            .navigationTitle("Share Wi-Fi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if let image, let network {
                        ShareLink(
                            item: Image(uiImage: image),
                            preview: SharePreview(network.ssid, image: Image(uiImage: image))
                        ) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        Spacer()
                        Button("Print", systemImage: "printer") { print(image, name: network.ssid) }
                    }
                }
            }
        }
        .onAppear { app.secrets.screenOpened() }
        .onDisappear { app.secrets.screenClosed() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { dismiss() }
        }
        .task(id: selection) {
            image = network.flatMap(Self.render)
        }
    }

    /// The picker's name for a network: its name, and when another has the same name, its bands, e.g. "Home · 5 GHz",
    /// or "Guest network".
    static func label(of network: SharedNetwork, among networks: [SharedNetwork]) -> String {
        guard networks.contains(where: { $0.id != network.id && $0.ssid == network.ssid }) else { return network.ssid }
        let detail =
            network.isGuest
            ? String(localized: "Guest network") : network.bands.map(Words.band).formatted(.list(type: .and))
        return detail.isEmpty ? network.ssid : "\(network.ssid) · \(detail)"
    }

    /// The card as an image, light, as it's printed.
    static func render(_ network: SharedNetwork) -> UIImage? {
        let renderer = ImageRenderer(
            content: WiFiCard(network: network)
                .padding(32)
                .frame(width: 420)
                .background(.white)
                .environment(\.colorScheme, .light))
        renderer.scale = 3
        return renderer.uiImage
    }

    private func print(_ image: UIImage, name: String) {
        let info = UIPrintInfo.printInfo()
        info.outputType = .general
        info.jobName = name
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = image
        controller.present(animated: true)
    }
}

/// The QR code with the network's name and password under it.
struct WiFiCard: View {
    var network: SharedNetwork

    var body: some View {
        VStack(spacing: 20) {
            if let code = QRCode.image(for: network.qrText) {
                Image(uiImage: code)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 280)
                    .padding(12)
                    .background(.white, in: .rect(cornerRadius: 12))
                    .accessibilityLabel("QR code to join \(network.ssid)")
            }
            VStack(spacing: 4) {
                Text("Network")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(network.ssid)
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
            }
            if let password = network.password {
                VStack(spacing: 4) {
                    Text("Password")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(password)
                        .font(.title.monospaced())
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

#Preview {
    let network = SharedNetwork(
        ssid: "Müller", password: "Sonnenblume-42", encryption: "WPA2-WPA3-Personal", isHidden: false, isGuest: false)
    ShareWiFiView(networks: [network], selection: network.id)
        .environment(AppModel.preview())
}

#Preview("The same name, two passwords") {
    let networks = [
        SharedNetwork(
            ssid: "Müller", password: "Sonnenblume-42", encryption: "WPA2-WPA3-Personal", isHidden: false,
            isGuest: false, bands: [.twoPointFourGHz, .fiveGHz]),
        SharedNetwork(
            ssid: "Müller", password: "Mondblume-7", encryption: "WPA3-Personal", isHidden: false, isGuest: false,
            bands: [.sixGHz]),
    ]
    ShareWiFiView(networks: networks, selection: networks[0].id)
        .environment(AppModel.preview())
}
