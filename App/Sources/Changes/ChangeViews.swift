import InternetBoxKit
import SwiftUI

extension View {
    /// Shows the questions and failures of changes (01 › Safety). The main view has it; a sheet that makes changes
    /// needs it too, as nothing can show over a sheet from below it.
    func changeHost() -> some View {
        modifier(ChangeHost())
    }
}

private struct ChangeHost: ViewModifier {
    @Environment(ChangeCoordinator.self) private var changes
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { changes.hostAppeared(id) }
            .onDisappear { changes.hostDisappeared(id) }
            .sheet(item: question) { question in
                ChangeQuestionSheet(question: question) { changes.answer($0, to: question.id) }
            }
            .alert(
                changes.failure?.message ?? "", isPresented: showsFailure, presenting: changes.failure
            ) { _ in
                Button("OK") { changes.failure = nil }
            } message: { failure in
                Text(Self.message(of: failure))
            }
    }

    private var question: Binding<ChangeQuestion?> {
        Binding {
            changes.question.flatMap { $0.host == id ? $0 : nil }
        } set: { new in
            // Swiped away.
            if new == nil, let shown = changes.question, shown.host == id { changes.answer(false, to: shown.id) }
        }
    }

    private var showsFailure: Binding<Bool> {
        Binding {
            changes.failure.map { $0.host == id } ?? false
        } set: { shows in
            if !shows { changes.failure = nil }
        }
    }

    /// What it means, then the router's reasons under *Details* (01 › Safety).
    static func message(of failure: ChangeFailure) -> String {
        var parts: [String] = []
        if let explanation = failure.explanation { parts.append(explanation) }
        if let details = failure.details, !details.isEmpty { parts.append(String(localized: "Details: \(details)")) }
        return parts.joined(separator: "\n\n")
    }
}

/// A control's label (01 › Safety): with a spinner while its change waits or runs, and "Waiting…" or "Reconnecting…"
/// under it while that takes a while.
struct ChangeLabel: View {
    var title: Text
    var phase: ChangeCoordinator.Phase?

    init(_ title: LocalizedStringKey, phase: ChangeCoordinator.Phase?) {
        self.title = Text(title)
        self.phase = phase
    }

    init(verbatim title: String, phase: ChangeCoordinator.Phase?) {
        self.title = Text(verbatim: title)
        self.phase = phase
    }

    var body: some View {
        HStack(spacing: 8) {
            title
            if phase != nil {
                ProgressView()
            }
        }
        if let phase, let text = Words.changePhase(phase) {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// The question before a change (01 › Safety): the question, the *This iPhone* warning, what will change, and a red
/// confirm button, pinned below them so that it shows at the sheet's half height too, however long they are.
struct ChangeQuestionSheet: View {
    var question: ChangeQuestion
    var answer: (Bool) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(question.text)
                        .font(.headline)
                    if let warning = question.warning {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("thisIPhoneWarning")
                    }
                }
                if !question.details.isEmpty {
                    Section("What changes") {
                        ForEach(question.details) { detail in
                            LabeledContent(detail.label, value: detail.value)
                        }
                    }
                }
            }
            .bottomBar {
                Button(role: .destructive) {
                    answer(true)
                } label: {
                    Text(question.confirm)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .accessibilityIdentifier("confirmChange")
                .padding()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { answer(false) }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension View {
    /// Content pinned below a list, e.g. a sheet's main button: the list scrolls under it, behind the system's soft
    /// edge (iOS 26), or a bar (iOS 18).
    @ViewBuilder
    fileprivate func bottomBar(@ViewBuilder _ content: () -> some View) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .bottom, content: content)
        } else {
            safeAreaInset(edge: .bottom) { content().background(.bar) }
        }
    }
}

#Preview("Question") {
    ChangeQuestionSheet(
        question: ChangeQuestion(
            text: "Change the Wi-Fi settings? Wireless devices lose their connection and must reconnect, with the new "
                + "password if it changed.",
            warning: ChangeCoordinator.thisIPhoneWarning,
            details: [ChangeDetail(label: "Name", value: "Müller"), .secret("Password")], confirm: "Save")
    ) { _ in }
}
