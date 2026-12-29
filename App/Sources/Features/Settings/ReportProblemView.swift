import InternetBoxKit
import SwiftUI

/// Report a problem (01 › *Reporting a problem*): the report for Netzli's developers, in full, to copy or to post on
/// GitHub, where Safari opens the form with it filled in. Netzli sends nothing itself.
struct ReportProblemView: View {
    /// What onboarding found out about the local network, when it opens the report.
    var localNetwork: LocalNetworkAccess?
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var copied = false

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
            Section {
                Button("Open on GitHub", systemImage: "arrow.up.forward.app") {
                    openURL(report.issueURL())
                }
            } footer: {
                Text("Safari opens GitHub's form for a problem, with the report filled in.")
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
    }
}

#Preview("Report a problem") {
    DemoPreview {
        NavigationStack {
            ReportProblemView()
        }
    }
}
