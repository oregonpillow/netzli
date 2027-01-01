import InternetBoxKit
import SwiftUI

/// Onboarding (01 › Onboarding): Welcome, the Local Network permission, finding the router, its password and a name.
/// Adding another router starts at finding it; a router that answered instead of the saved one starts at its
/// password.
struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var navigator
    @State private var model: OnboardingModel
    private let isAdding: Bool

    init(start: OnboardingModel.Start, isAdding: Bool = false) {
        _model = State(initialValue: OnboardingModel(start: start))
        self.isAdding = isAdding
    }

    var body: some View {
        NavigationStack(path: $model.path) {
            root
                .toolbar {
                    if isAdding {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { navigator.addingRouter = nil }
                        }
                    }
                }
                .navigationDestination(for: OnboardingModel.Step.self) { step in
                    switch step {
                    case .localNetwork: LocalNetworkStep(model: model)
                    case .find: FindStep(model: model)
                    case .password: PasswordStep(model: model)
                    case .name: NameStep(model: model)
                    }
                }
        }
        .onAppear { model.problems = app.problems }
        .onChange(of: model.localNetwork) { _, access in app.localNetwork = access }
    }

    @ViewBuilder
    private var root: some View {
        switch model.start {
        case .welcome: WelcomeStep(model: model)
        case .find: FindStep(model: model)
        case .password: PasswordStep(model: model)
        }
    }
}

/// What the app does, in two lines, and that it isn't from Swisscom.
private struct WelcomeStep: View {
    let model: OnboardingModel
    @Environment(AppModel.self) private var app
    @State private var startingDemo = false

    var body: some View {
        FitOrScroll {
            welcome
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var welcome: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "wifi.router")
                .font(.system(size: 72))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(spacing: 12) {
                Text("Netzli")
                    .font(.largeTitle.bold())
                Text("See what's on your home network and what the internet is doing.")
                Text("Look after your Internet-Box: Wi-Fi, guests and internet blocking.")
            }
            .multilineTextAlignment(.center)
            Spacer()
            VStack(spacing: 12) {
                Button {
                    model.path.append(.localNetwork)
                } label: {
                    Text("Get started")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Button {
                    startingDemo = true
                    Task { await app.enterDemo() }
                } label: {
                    Text("Try the demo")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .disabled(startingDemo)
                Text("Netzli isn't from Swisscom.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }
}

/// Why the app needs the home network, then iOS's Local Network question (01 › Onboarding).
private struct LocalNetworkStep: View {
    let model: OnboardingModel
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "network")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("Your home network")
                    .font(.title.bold())
                Text(
                    "Netzli talks to your Internet-Box directly, over your home network. Nothing goes through the internet or anyone's servers."
                )
                Text("Your iPhone asks whether Netzli may find devices on your local network. Choose Allow.")
                if model.localNetwork == .denied {
                    VStack(spacing: 12) {
                        Label("Netzli may not use the local network.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Turn on Local Network for Netzli in the Settings app, then try again.")
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                    .padding()
                    .background(.fill.quaternary, in: .rect(cornerRadius: 12))
                }
            }
            .multilineTextAlignment(.center)
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await model.checkLocalNetwork { app.scenePhase == .active } }
            } label: {
                Group {
                    if model.isCheckingLocalNetwork {
                        ProgressView()
                    } else {
                        Text(model.localNetwork == .denied ? "Try again" : "Continue")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isCheckingLocalNetwork)
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Finding the router (02 › Discovery): what was found, or *Try again* and *Enter address*.
private struct FindStep: View {
    let model: OnboardingModel
    @Environment(\.openURL) private var openURL
    @State private var enteringAddress = false
    @State private var address = ""
    @State private var certificate: CertificateQuestion?
    @State private var reporting = false

    var body: some View {
        VStack(spacing: 20) {
            switch model.search {
            case .idle, .searching:
                Spacer()
                ProgressView("Looking for your Internet-Box…")
                Spacer()
            case .found(let router):
                Spacer()
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("\(Words.model(router.info.modelName)) found at \(router.address.host)")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("foundRouter")
                Spacer()
                Button {
                    model.choose(router)
                } label: {
                    Text("Continue")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            case .untrusted(let details):
                ContentUnavailableView {
                    Label("This router's certificate can't be checked.", systemImage: "exclamationmark.shield")
                } description: {
                    Text("Something answered at \(details.host), but its certificate can't be checked.")
                } actions: {
                    Button("Details") { certificate = CertificateQuestion(details: details) }
                        .buttonStyle(.borderedProminent)
                    Button("Try again") { Task { await model.findRouter() } }
                    Button("Enter address") { enteringAddress = true }
                    Button("Report a problem") { reporting = true }
                }
            case .nothing:
                ContentUnavailableView {
                    Label("No Internet-Box found", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(
                        "Connect to your home Wi-Fi, then try again. Check too that Netzli may use the local network, in the Settings app."
                    )
                } actions: {
                    Button("Try again") { Task { await model.findRouter() } }
                        .buttonStyle(.borderedProminent)
                    Button("Enter address") { enteringAddress = true }
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    // Settings can't be reached yet (01 › Onboarding).
                    Button("Report a problem") { reporting = true }
                }
            }
            if let problem = model.addressProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
        }
        .padding()
        .navigationTitle("Your router")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if model.search == .idle { await model.findRouter() }
        }
        .alert("Enter address", isPresented: $enteringAddress) {
            TextField("Address", text: $address)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Connect") { Task { _ = await model.connect(to: address) } }
        } message: {
            Text("The router's host name or IP address, e.g. 192.168.1.1.")
        }
        .sheet(item: $certificate) { question in
            if let details = question.details {
                CertificateSheet(details: details) {
                    Task { await model.trust(details) }
                }
            }
        }
        .sheet(isPresented: $reporting) {
            NavigationStack {
                ReportProblemView(localNetwork: model.localNetwork)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { reporting = false }
                        }
                    }
            }
        }
    }
}

/// The password of the router's web page, checked by logging in (01 › Onboarding).
private struct PasswordStep: View {
    @Bindable var model: OnboardingModel
    @State private var showsUser = false
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                if showsUser || model.username != "admin" {
                    TextField("User name", text: $model.username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                SecureField("Password", text: $model.password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit { Task { await model.checkPassword() } }
                    .accessibilityIdentifier("routerPassword")
            } header: {
                if let found = model.found {
                    Text("\(Words.model(found.info.modelName)) at \(found.address.host)")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("The password of your router's web page, internetbox.swisscom.ch.")
                    if model.found?.address.isPlainHTTP == true {
                        Text(Words.unencrypted)
                    }
                    if !showsUser, model.username == "admin" {
                        Button("Other user") { showsUser = true }
                            .font(.footnote)
                    }
                }
            }
            PasswordProblem(problem: model.problem, blockedUntil: $model.blockedUntil)
            Section {
                Button {
                    Task { await model.checkPassword() }
                } label: {
                    HStack {
                        Text("Log in")
                        if model.isCheckingPassword {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.password.isEmpty || model.blockedUntil != nil || model.isCheckingPassword)
                .accessibilityIdentifier("logIn")
            }
        }
        .navigationTitle("Password")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = true }
        .sheet(item: $model.certificateQuestion) { question in
            if let details = question.details {
                CertificateSheet(details: details) {
                    model.trustForPassword(details)
                    Task { await model.checkPassword() }
                }
            } else {
                CertificateSheet.unknown
            }
        }
    }
}

/// A name for the router, "Home" by default (01 › Onboarding).
private struct NameStep: View {
    @Bindable var model: OnboardingModel
    @Environment(AppModel.self) private var app
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $model.name)
                    .submitLabel(.done)
                    .onSubmit(finish)
                    .accessibilityIdentifier("routerName")
            } footer: {
                Text("Netzli remembers the router by this name, e.g. for when you have another one at a holiday home.")
            }
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            Section {
                Button("Done", action: finish)
                    .disabled(model.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("finishOnboarding")
            }
        }
        .navigationTitle("Name your router")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
    }

    private func finish() {
        guard let profile = model.profile else {
            problem = String(localized: "The router didn't say its serial number, so Netzli can't remember it.")
            return
        }
        do {
            try app.add(profile, password: model.password)
            model.password = ""
        } catch {
            problem = String(localized: "The password couldn't be saved on this iPhone.")
        }
    }
}

#Preview("Welcome") {
    OnboardingView(start: .welcome)
        .environment(AppModel.preview())
        .environment(Navigator())
}

#Preview("Find") {
    OnboardingView(start: .find, isAdding: true)
        .environment(AppModel.preview())
        .environment(Navigator())
}
