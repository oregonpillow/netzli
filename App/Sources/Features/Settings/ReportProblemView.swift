import InternetBoxKit
import SwiftUI

/// Report a problem (01 › *Reporting a problem*): the report for Netzli's developers, in full, to copy or to post on
/// GitHub, whose form opens with it filled in, in GitHub's app or in Safari. Netzli sends nothing itself.
struct ReportProblemView: View {
    /// What onboarding found out about the local network, when it opens the report.
    var localNetwork: LocalNetworkAccess?
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var copied = false
    @State private var answers = RouterAnswersFile()
    @State private var addsAnswers = false

    /// Made again as the router's answers come in, e.g. its capabilities after a login.
    private var currentReport: ProblemReport { .current(app, localNetwork: localNetwork) }

    var body: some View {
        List {
            Section {
                Text(
                    "Netzli writes a report for its developers: which iPhone, router and version of Netzli you have, and what went wrong lately. Nothing about your home: no names, addresses, passwords, Wi-Fi networks or settings. Netzli doesn't send it: you post it on GitHub, where everyone can read it. You need a GitHub account."
                )
            }
            let report = currentReport
            Section {
                Text(verbatim: report.text)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .accessibilityIdentifier("report")
                Button {
                    Pasteboard.copy(report.text)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            } header: {
                Text("The report")
            } footer: {
                Text("In English, for the people who read it on GitHub.")
            }
            if let router = app.router, router.state == .connected || router.state == .demo {
                AnswersSection(router: router, answers: answers, isOn: $addsAnswers)
            }
            Section {
                Button("Open on GitHub", systemImage: "arrow.up.forward.app") {
                    openURL(report.issueURL())
                }
            } footer: {
                if addsAnswers {
                    Text(
                        "GitHub's form for a problem opens, in GitHub's app or in Safari, with the report filled in. Add the file with the router's answers there too."
                    )
                } else {
                    Text("GitHub's form for a problem opens, in GitHub's app or in Safari, with the report filled in.")
                }
            }
            if report.isTestedModel == false {
                Section {
                    Button("Report how it goes", systemImage: "checklist") {
                        openURL(report.issueURL(howItGoes: true))
                    }
                } footer: {
                    Text(
                        "Netzli hasn't been tested on an \(Words.model(report.router?.model)) yet. Tell us how it goes, even if everything works."
                    )
                }
            }
        }
        .navigationTitle("Report a problem")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
        .onDisappear {
            answers.stop()
            addsAnswers = false
        }
    }
}

/// *Add the router's answers*: the switch, then how far the router is, then the file to save.
private struct AnswersSection: View {
    let router: RouterStore
    let answers: RouterAnswersFile
    @Binding var isOn: Bool

    var body: some View {
        Section {
            Toggle("Add the router's answers", isOn: $isOn)
                .accessibilityIdentifier("addAnswers")
                .onChange(of: isOn) { _, on in
                    if on { answers.start(router) } else { answers.stop() }
                }
            if isOn {
                switch answers.state {
                case .idle:
                    EmptyView()
                case .asking(let done, let total):
                    ProgressView(value: Double(done), total: Double(max(total, 1))) {
                        Text("Asking your router… \(done) of \(total)")
                    }
                case .ready(let file, let bytes):
                    ShareLink(item: file) {
                        Label(
                            "Save the file (\(Int64(bytes).formatted(.byteCount(style: .file))))",
                            systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("saveAnswers")
                case .failed:
                    Text("Your router didn't answer. Try again when Netzli is connected to it.")
                        .foregroundStyle(.secondary)
                    Button("Try again") { answers.start(router) }
                }
            }
        } footer: {
            Text(
                "For a screen that shows something wrong, or a router Netzli doesn't know yet. Netzli asks your router again for everything it can show, and saves the answers in a file for you to add to the issue. Names, addresses and keys in it are replaced, and the settings you made, such as port forwarding, are left out."
            )
        }
    }
}

#Preview("Report a problem") {
    DemoPreview {
        NavigationStack {
            ReportProblemView()
        }
    }
}
