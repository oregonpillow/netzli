import SwiftUI

extension EnvironmentValues {
    /// Advanced mode (01 › Settings): what 05 marks Advanced shows only while it's on (`.advanced()`).
    @Entry var advancedMode = false
    /// The connection as a whole is down: screens show what they have, dimmed, without errors of their own
    /// (01 › *Connection states*).
    @Entry var isOffline = false
}

/// Shows its content only in Advanced mode (02 › The app).
struct AdvancedOnly: ViewModifier {
    @Environment(\.advancedMode) private var advancedMode

    func body(content: Content) -> some View {
        if advancedMode {
            content
        }
    }
}

extension View {
    /// Hides what's marked Advanced in 05 while Advanced mode is off.
    func advanced() -> some View {
        modifier(AdvancedOnly())
    }

    /// A button's label at least 44 × 44 points, the size iOS asks for a target, where the label alone is smaller,
    /// e.g. an icon. Inside the label: a frame outside a borderless button doesn't make it bigger.
    func largeTarget() -> some View {
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    /// A sheet's title between *Cancel* and *Save*, which gets smaller rather than cut off where it's long for the
    /// space, e.g. "Programmation" on the iPhone Duo's outer display. In the font and size of iOS's own title, which
    /// doesn't grow with the text size either; the navigation title stays, for VoiceOver and the UI tests.
    func sheetTitle(_ title: Text) -> some View {
        navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    title
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .dynamicTypeSize(.large)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityShowsLargeContentViewer()
                }
            }
    }

    func sheetTitle(_ title: LocalizedStringKey) -> some View {
        sheetTitle(Text(title))
    }

    /// A placeholder in the shape of what's coming, while `isOn`. Its sample values, e.g. "203.0.113.1", are hidden from
    /// the eye (`.redacted`), and from VoiceOver, which would read them otherwise.
    func placeholder(_ isOn: Bool = true) -> some View {
        redacted(reason: isOn ? .placeholder : []).accessibilityHidden(isOn)
    }

    /// A section's state (01 › *When something's missing*): its shape as a placeholder until there's something to
    /// show, and what it shows dimmed while the router can't be reached or its last read failed.
    func loadState<Value>(_ loaded: Loaded<Value>) -> some View {
        modifier(
            LoadStateModifier(
                hasValue: loaded.value != nil, isPlaceholder: loaded.isPlaceholder, didFail: loaded.didFail))
    }
}

/// Content laid out for the screen's height, e.g. between spacers, that scrolls when it doesn't fit, e.g. at the largest
/// text sizes.
struct FitOrScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView {
                content
            }
        }
    }
}

struct LoadStateModifier: ViewModifier {
    var hasValue: Bool
    var isPlaceholder: Bool
    var didFail: Bool
    @Environment(\.isOffline) private var isOffline

    func body(content: Content) -> some View {
        let look = SectionLook(hasValue: hasValue, isPlaceholder: isPlaceholder, didFail: didFail, isOffline: isOffline)
        content
            .placeholder(look.isRedacted)
            .opacity(look.isDimmed ? 0.5 : 1)
    }
}

/// How a section shows its data (01 › *When something's missing*), and whether the connection as a whole is down.
struct SectionLook: Equatable {
    enum Note: Equatable {
        /// Under what's kept: "Couldn't update", with *Try again*.
        case couldntUpdate
        /// Instead of the rows: "Couldn't load this.", with *Try again*.
        case couldntLoad
    }

    /// The rows show, unless the section is hidden or its read failed with nothing to show.
    var showsRows: Bool
    /// The rows' shape as a placeholder: nothing to show yet, or away from home with nothing kept.
    var isRedacted: Bool
    /// What's shown is old: the router can't be reached, or the last read failed.
    var isDimmed: Bool
    /// A line under the rows. None while the connection as a whole is down: the banner says so.
    var note: Note?

    init(hasValue: Bool, isPlaceholder: Bool, didFail: Bool, isHidden: Bool = false, isOffline: Bool) {
        showsRows = !isHidden && !(didFail && !hasValue && !isOffline)
        isRedacted = !isHidden && (isPlaceholder || (isOffline && !hasValue))
        isDimmed = hasValue && (isOffline || didFail)
        note = didFail && !isOffline ? (hasValue ? .couldntUpdate : .couldntLoad) : nil
    }

    init<Value>(_ loaded: Loaded<Value>, isOffline: Bool) {
        self.init(
            hasValue: loaded.value != nil, isPlaceholder: loaded.isPlaceholder, didFail: loaded.didFail,
            isHidden: loaded.isHidden, isOffline: isOffline)
    }
}

/// A section's rows in the state of their data (01 › *When something's missing*): their shape as a placeholder until
/// there's something to show; dimmed, with "Couldn't update" and *Try again*, when the last read failed; only
/// "Couldn't load this." when it failed with nothing to show.
struct LoadedRows<Value, Content: View>: View {
    var loaded: Loaded<Value>
    var retry: () async -> Void
    var content: Content
    @Environment(\.isOffline) private var isOffline

    init(_ loaded: Loaded<Value>, retry: @escaping () async -> Void, @ViewBuilder content: () -> Content) {
        self.loaded = loaded
        self.retry = retry
        self.content = content()
    }

    var body: some View {
        // Not available or not permitted: hidden.
        if SectionLook(loaded, isOffline: isOffline).showsRows {
            content
                .loadState(loaded)
        }
        CouldntUpdate(loaded: loaded, retry: retry)
    }
}

/// The row under a section whose last read failed: "Couldn't update" with *Try again*, or "Couldn't load this." when
/// there's nothing to show. Nothing while the connection as a whole is down: the banner says so.
struct CouldntUpdate<Value>: View {
    var loaded: Loaded<Value>
    var retry: () async -> Void
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        if let note = SectionLook(loaded, isOffline: isOffline).note {
            HStack {
                Label(
                    note == .couldntLoad ? "Couldn't load this." : "Couldn't update",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.secondary)
                Spacer()
                Button("Try again") { Task { await retry() } }
                    .buttonStyle(.borderless)
            }
            .font(.footnote)
        }
    }
}

/// "Updated 2 minutes ago", kept current.
struct UpdatedLabel: View {
    var date: Date?

    var body: some View {
        if let date {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text("Updated \(Words.ago(min(date, context.date), now: context.date))")
            }
        }
    }
}

/// A small capsule next to a name, e.g. "New", "This iPhone" or "Blocked".
struct Badge: View {
    var text: LocalizedStringKey
    var tint: Color = .accentColor

    init(_ text: LocalizedStringKey, tint: Color = .accentColor) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(tint.opacity(0.15), in: .capsule)
    }
}

/// A status in colour and words (01 › *Look*): green when fine, orange when something needs a look, red when it
/// isn't working. Blue for news that needs nothing, e.g. a restart.
enum StatusLevel {
    case good, attention, bad, info, unknown

    var color: Color {
        switch self {
        case .good: .green
        case .attention: .orange
        case .bad: .red
        case .info: .blue
        case .unknown: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .attention: "exclamationmark.triangle.fill"
        case .bad: "xmark.circle.fill"
        case .info: "info.circle.fill"
        case .unknown: "circle.dotted"
        }
    }
}

/// A row with a title and a line or two under it, e.g. Home's Devices card.
struct SummaryRow<Details: View>: View {
    var title: LocalizedStringKey
    var systemImage: String
    @ViewBuilder var details: Details

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                details
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(.tint)
        }
    }
}

/// A row that opens another tab or a sheet, e.g. Home's Devices card or a device's schedule: it looks like a row that
/// opens a screen.
struct OpeningRow<Content: View>: View {
    var action: () -> Void
    @ViewBuilder var label: Content

    var body: some View {
        Button(action: action) {
            HStack {
                label
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
    }
}

/// A row that copies its value when tapped, e.g. the public IP address, or the DNS servers, one per line.
struct CopyableRow: View {
    var title: LocalizedStringKey
    var value: String
    @State private var copied = false

    var body: some View {
        Button {
            Pasteboard.copy(value)
            copied = true
        } label: {
            LabeledContent(title) {
                // The value keeps its place while "Copied" shows, so a row of two lines doesn't jump.
                Text(value)
                    .multilineTextAlignment(.trailing)
                    .opacity(copied ? 0 : 1)
                    .accessibilityHidden(copied)
                    .overlay(alignment: .trailing) {
                        if copied {
                            Text("Copied")
                        }
                    }
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityHint("Copies it")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
