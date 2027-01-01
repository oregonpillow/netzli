import InternetBoxKit
import LiveMetrics
import SwiftUI

/// Settings (01 › Settings): the routers, Advanced mode, Live updates, Alerts, App lock, the demo, and About.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var appLockProblem: String?

    var body: some View {
        @Bindable var app = app
        Form {
            Section {
                NavigationLink(value: Route.routers) {
                    LabeledContent(
                        "Routers", value: app.isDemo ? String(localized: "Demo") : app.activeProfile?.name ?? "")
                }
            }
            Section {
                Toggle("Advanced mode", isOn: $app.advancedMode)
                    .accessibilityIdentifier("advancedMode")
            } footer: {
                Text("Shows settings for experienced users, such as port forwarding, DNS servers and backups.")
            }
            Section {
                Picker("Live updates", selection: $app.livePace) {
                    ForEach(LivePace.allCases, id: \.self) { pace in
                        Text(Words.pace(pace)).tag(pace)
                    }
                }
                .accessibilityIdentifier("livePace")
            } footer: {
                Text(
                    "How often Live asks the router: Gentle every 5 s, Normal every 2 s, Fast every second for the internet's speed. Faster updates give the router more work."
                )
            }
            Section {
                NavigationLink(value: Route.alerts) {
                    LabeledContent("Alerts", value: Words.onOff(!app.alerts.isEmpty))
                }
            }
            Section {
                Toggle("App lock", isOn: appLock)
            } footer: {
                Text("Asks for Face ID or your passcode when Netzli opens.")
            }
            Section {
                if app.isDemo {
                    Button("Leave demo") { app.leaveDemo() }
                } else {
                    Button("Try the demo") { Task { await app.enterDemo() } }
                }
            } footer: {
                Text("The demo shows a made-up household, without a router. Nothing you do there reaches your router.")
            }
            Section {
                NavigationLink(value: Route.about) {
                    Text("About Netzli")
                }
            }
        }
        .navigationTitle("Settings")
        .alert(
            "App lock needs a passcode",
            isPresented: Binding(get: { appLockProblem != nil }, set: { _ in appLockProblem = nil })
        ) {
            Button("OK") {}
        } message: {
            Text(appLockProblem ?? "")
        }
    }

    private var appLock: Binding<Bool> {
        Binding(
            get: { app.appLock },
            set: { on in
                Task {
                    if await app.setAppLock(on) == .noPasscode {
                        appLockProblem = String(
                            localized:
                                "Set a passcode for this iPhone first, in the Settings app under Face ID & Passcode.")
                    }
                }
            })
    }
}

/// Settings › Routers: the saved routers, which one is shown, and adding, renaming and removing them.
struct RoutersView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var navigator
    @State private var renaming: RouterProfile?
    @State private var newName = ""
    @State private var removing: RouterProfile?

    var body: some View {
        List {
            Section {
                if app.isDemo {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Demo")
                            Text("A made-up household")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "checkmark")
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Shown now")
                    }
                    .accessibilityElement(children: .combine)
                }
                ForEach(app.profiles) { profile in
                    Button {
                        app.show(profile)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name)
                                    .foregroundStyle(.primary)
                                Text("\(Words.model(profile.model)) · \(profile.address.host)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !app.isDemo, profile.serialNumber == app.activeProfile?.serialNumber {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                                    .accessibilityLabel("Shown now")
                            }
                        }
                    }
                    .swipeActions {
                        // Not `.destructive` in swipe actions: the list would remove the row at once, before the change is asked about or
                        // made, and iOS 27's list crashes when the data then changes (08, 2026-12-03).
                        Button("Remove") { removing = profile }
                            .tint(.red)
                        Button("Rename") {
                            newName = profile.name
                            renaming = profile
                        }
                    }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") {
                            newName = profile.name
                            renaming = profile
                        }
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = profile }
                    }
                }
                Button("Add a router", systemImage: "plus") { navigator.addingRouter = AddRouter() }
            } footer: {
                Text("Netzli switches by itself when it finds another saved router.")
            }
        }
        .navigationTitle("Routers")
        .alert("Rename router", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let renaming { app.rename(renaming.serialNumber, to: newName) }
            }
        }
        .confirmationDialog(
            removing.map { String(localized: "Remove \($0.name)?") } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let removing { app.remove(removing.serialNumber) }
            }
        } message: {
            Text("Netzli forgets its password and what it saved about it. The router keeps its settings.")
        }
    }
}

/// About (01 › Settings): the version, links, the disclaimer and privacy.
struct AboutView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: Self.version)
            }
            Section {
                NavigationLink("Report a problem", value: Route.report)
                Link("Suggest an idea", destination: ProblemReport.ideaURL)
            } footer: {
                Text("On GitHub, where everyone can read them.")
            }
            Section {
                Text("Not affiliated with or endorsed by Swisscom.")
                Text(
                    "The router's API isn't public: Netzli uses it the way the router's web interface does, as pyinternetbox does. Use at your own risk."
                )
            } header: {
                Text("Disclaimer")
            }
            Section {
                Text(
                    "Netzli collects no data. Everything stays between this iPhone and your router: no servers, no analytics."
                )
                Link("Privacy policy", destination: Links.privacy)
            } header: {
                Text("Privacy")
            }
            Section {
                Link("Support", destination: Links.support)
                Link("Source code", destination: Links.sourceCode)
                Link("Licence: MIT", destination: Links.licence)
                Link("pyinternetbox", destination: Links.pyinternetbox)
            } footer: {
                Text("Netzli is built on what pyinternetbox learned about the router.")
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Want weeks of history? pyinternetbox's exporter and Grafana dashboards do that.")
                    Link("pyinternetbox's exporter", destination: Links.exporter)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Need a setting that isn't here? The router's web page and pyinternetbox have the rest.")
                    Link(
                        "The router's web page",
                        destination: URL(string: (app.router?.profile.address ?? .standard).url) ?? Links.routerWebPage)
                }
            }
        }
        .navigationTitle("About")
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

enum Links {
    /// The website's pages (`docs/`), on GitHub Pages (02 › Release).
    static let privacy = URL(string: "https://oregonpillow.github.io/netzli/privacy/")!
    static let support = URL(string: "https://oregonpillow.github.io/netzli/support/")!
    static let sourceCode = URL(string: "https://github.com/oregonpillow/netzli")!
    static let licence = URL(string: "https://github.com/oregonpillow/netzli/blob/main/LICENSE")!
    static let pyinternetbox = URL(string: "https://github.com/oregonpillow/pyinternetbox")!
    static let exporter = URL(string: "https://oregonpillow.github.io/pyinternetbox/exporter/")!
    static let routerWebPage = URL(string: "https://internetbox.swisscom.ch")!
}

#Preview("Settings") {
    DemoPreview {
        NavigationStack {
            SettingsView()
                .withRoutes()
        }
    }
}

#Preview("About") {
    NavigationStack {
        AboutView()
            .environment(AppModel.preview())
    }
}
