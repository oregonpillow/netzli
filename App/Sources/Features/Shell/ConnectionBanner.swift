import InternetBoxKit
import SwiftUI

/// The banner for the connection as a whole (01 › *Connection states*), at the top of every screen, under its
/// navigation bar (`withBanner()`).
struct ConnectionBanner: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var navigator
    @Environment(RouterStore.self) private var router
    @State private var enteringPassword = false
    @State private var certificate: CertificateQuestion?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            switch router.state {
            case .connected:
                EmptyView()
            case .connecting:
                // From iOS 26, under the screen's title instead (ConnectionStatus).
                if #unavailable(iOS 26) {
                    bar(symbol: nil) {
                        Text("Connecting to \(router.name)…")
                    }
                }
            case .notAtHome:
                bar(symbol: "wifi.exclamationmark") {
                    Text("Can't reach your router. Connect to your home Wi-Fi, or turn on your VPN.")
                } action: {
                    Button {
                        Task { await router.refresh() }
                    } label: {
                        Text("Try again").largeTarget()
                    }
                }
            case .wrongPassword:
                bar(symbol: "key") {
                    Text("The router didn't accept the password.")
                } action: {
                    Button {
                        enteringPassword = true
                    } label: {
                        Text("Enter password").largeTarget()
                    }
                }
            case .loginBlocked(let until):
                bar(symbol: "hourglass") {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let seconds = max(1, Int(until.timeIntervalSince(context.date).rounded(.up)))
                        Text("Too many wrong passwords. Trying again in \(seconds) seconds…")
                    }
                }
            case .busy:
                bar(symbol: "hourglass") {
                    Text("The router isn't answering. Trying again…")
                }
            case .differentRouter(let info):
                bar(symbol: "questionmark.circle") {
                    Text("This isn't \(router.name), it's another Internet-Box.")
                } action: {
                    Button {
                        navigator.addingRouter = AddRouter(
                            found: FoundRouter(address: router.profile.address, info: info))
                    } label: {
                        Text("Add it").largeTarget()
                    }
                }
            case .certificateFailed(let details):
                bar(symbol: "exclamationmark.shield") {
                    Text("This router's certificate can't be checked.")
                } action: {
                    Button {
                        certificate = CertificateQuestion(details: details)
                    } label: {
                        Text("Details").largeTarget()
                    }
                }
            case .reconnecting:
                if #unavailable(iOS 26) {
                    bar(symbol: nil) {
                        Text("Reconnecting to \(router.name)…")
                    }
                }
            case .restarting:
                bar(symbol: nil) {
                    Text("Your router is restarting. This takes a few minutes.")
                }
            case .demo where app.hidesDemoBanner:
                EmptyView()
            case .demo:
                bar(symbol: "theatermasks") {
                    Text("Demo: these aren't real devices.")
                } action: {
                    Button {
                        app.leaveDemo()
                    } label: {
                        Text("Leave demo").largeTarget()
                    }
                }
            }
        }
        .sheet(isPresented: $enteringPassword) {
            PasswordSheet()
        }
        .sheet(item: $certificate) { question in
            if let details = question.details {
                CertificateSheet(details: details) {
                    Task { await router.trust(details) }
                }
            } else {
                CertificateSheet.unknown
            }
        }
    }

    private func bar(
        symbol: String?, @ViewBuilder text: () -> some View, @ViewBuilder action: () -> some View = { EmptyView() }
    ) -> some View {
        // At the accessibility text sizes, the action goes under the text, which needs the whole width: the symbol
        // only repeats what the text says.
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout =
            isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if !isStacked {
                if let symbol {
                    Image(systemName: symbol)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                } else {
                    ProgressView()
                }
            }
            text()
                .font(.subheadline)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("banner")
            action()
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
        }
        .padding(.horizontal)
        // It stays on screen while the screen scrolls: at the largest sizes, it would take a third of it.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // Only behind the banner: into the safe area above, it would cover the screen's large title.
        .background(.bar, ignoresSafeAreaEdges: [])
    }
}

/// While the app connects or reconnects to the router, from iOS 26: a spinner and "Connecting to Home…" under the
/// screen's title, as Mail says it's checking for mail, rather than a banner. The screen keeps showing what Netzli saved,
/// so it's there at once (01 › *Connection states*).
struct ConnectionStatus: ViewModifier {
    @Environment(RouterStore.self) private var router

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.toolbar {
                if let text {
                    // Under the large title, and under the small one once the screen scrolls.
                    ToolbarItem(placement: .largeSubtitle) {
                        status(text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ToolbarItem(placement: .subtitle) { status(text) }
                }
            }
        } else {
            content
        }
    }

    private var text: String? {
        switch router.state {
        case .connecting: String(localized: "Connecting to \(router.name)…")
        case .reconnecting: String(localized: "Reconnecting to \(router.name)…")
        default: nil
        }
    }

    private func status(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
            Text(text)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("connectionStatus")
    }
}

/// The certificate a sheet asks about.
struct CertificateQuestion: Identifiable {
    let id = UUID()
    var details: CertificateDetails?
}

/// *Enter password*: after the router refused the saved one. The new one is checked by logging in before it's kept.
struct PasswordSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(RouterStore.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var checking = false
    @State private var problem: String?
    @State private var blockedUntil: Date?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit { Task { await check() } }
                } footer: {
                    Text("The password of your router's web page, internetbox.swisscom.ch.")
                }
                PasswordProblem(problem: problem, blockedUntil: $blockedUntil)
            }
            .navigationTitle("Enter password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if checking {
                        ProgressView()
                    } else {
                        Button("Log in") { Task { await check() } }
                            .disabled(password.isEmpty || blockedUntil != nil)
                    }
                }
            }
        }
    }

    private func check() async {
        guard !password.isEmpty, blockedUntil == nil, !checking else { return }
        checking = true
        defer { checking = false }
        let profile = router.profile
        let outcome = await PasswordCheck.check(
            address: router.link.address, username: profile.username, password: password, pin: profile.pin)
        switch outcome {
        case .accepted:
            do {
                try app.storage.setPassword(password, serialNumber: profile.serialNumber)
            } catch {
                problem = String(localized: "The password couldn't be saved on this iPhone.")
                return
            }
            dismiss()
            await router.passwordChanged(password)
        case .blocked(let until):
            problem = nil
            blockedUntil = until
        default:
            problem = outcome.message
        }
    }
}

/// What went wrong with a password: a message, or the countdown while the router blocks logins.
struct PasswordProblem: View {
    var problem: String?
    @Binding var blockedUntil: Date?

    var body: some View {
        if let until = blockedUntil {
            Section {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(1, Int(until.timeIntervalSince(context.date).rounded(.up)))
                    Label {
                        Text("Too many wrong passwords. Try again in \(seconds) seconds.")
                    } icon: {
                        Image(systemName: "hourglass")
                    }
                    .foregroundStyle(.orange)
                }
            }
            .task(id: until) {
                try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
                if blockedUntil == until { blockedUntil = nil }
            }
        } else if let problem {
            Section {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
        }
    }
}

/// "Trust this router?" (02 › TLS): the certificate's details, once, before only its key is accepted from then on.
struct CertificateSheet: View {
    var details: CertificateDetails
    var trust: () -> Void
    @Environment(\.dismiss) private var dismiss

    /// When the details are gone: the next refresh asks again.
    static var unknown: some View {
        ContentUnavailableView(
            "This router's certificate can't be checked.", systemImage: "exclamationmark.shield",
            description: Text("Try again to see its details."))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("This router's certificate can't be checked. Trust this router?")
                        .font(.headline)
                    Text(
                        "Only trust it if this is your router, e.g. a Wingo box or one that hasn't been updated. From then on, Netzli accepts only this certificate's key from it."
                    )
                    .foregroundStyle(.secondary)
                }
                Section("Certificate") {
                    LabeledContent("Address", value: details.host)
                    if let subject = details.subject { LabeledContent("Issued to", value: subject) }
                    if let issuer = details.issuer { LabeledContent("Issued by", value: issuer) }
                    LabeledContent("Problem", value: details.reason)
                    if let pin = details.pin {
                        LabeledContent("Key (SHA-256)") {
                            Text(pin.publicKeySHA256)
                                .font(.footnote.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("Certificate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Trust") {
                        dismiss()
                        trust()
                    }
                    .disabled(details.pin == nil)
                }
            }
        }
    }
}
