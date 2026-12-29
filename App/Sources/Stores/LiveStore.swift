import Foundation
import InternetBoxKit
import LiveMetrics
import SwiftUI

/// Live (01 › Live, 04 › The engine): the engine that reads the router's live data for the screens on show, and what
/// it has gathered. A screen watches the topics it shows with `.watchLive(_:)`: the engine reads for them while the
/// screen is on show, the app is in the foreground and the router answers.
@MainActor
@Observable
final class LiveStore {
    @ObservationIgnored weak var router: RouterStore?
    /// What the engine has gathered. Its series keep 30 minutes, also while nothing watches them, so coming back to a
    /// screen shows them at once. Nothing is kept on the phone.
    private(set) var snapshot = LiveSnapshot()
    /// How often Live reads (01 › Settings, *Live updates*).
    private(set) var pace: LivePace
    /// Counts the engines: the screens on show watch again when a new one starts, e.g. at another address.
    private(set) var generation = 0

    @ObservationIgnored private var engine: LiveEngine?
    /// Whether the newest failure went to the connection's state already.
    @ObservationIgnored private var reportedFailure = false

    init(pace: LivePace = .normal) {
        self.pace = pace
    }

    /// Reads the topics until the calling task is cancelled, e.g. a screen's `.task`, or the engine stops.
    func watch(_ topics: Set<LiveTopic>) async {
        guard let engine = currentEngine() else { return }
        for await snapshot in await engine.subscribe(topics) {
            apply(snapshot)
        }
    }

    func setPace(_ pace: LivePace) {
        guard pace != self.pace else { return }
        self.pace = pace
        let engine = engine
        Task { await engine?.setPace(pace) }
    }

    /// Stops reading, and returns once nothing is read any more: before logging out (02 › Session). The series stay,
    /// and the screens watch again when they're back on show.
    func stop() async {
        await engine?.stop()
    }

    /// A new engine for the router's connection and capabilities as they are now, e.g. at another address: the old
    /// one stops, and the screens on show watch the new one. Returns once the old one has stopped.
    func restart() async {
        let old = engine
        engine = nil
        generation += 1
        await old?.stop()
    }

    /// The engine, made on first use: it needs the router's capabilities.
    private func currentEngine() -> LiveEngine? {
        if let engine { return engine }
        guard let router, let capabilities = router.capabilities else { return nil }
        let engine = LiveEngine(box: router.box, capabilities: capabilities, pace: pace)
        self.engine = engine
        return engine
    }

    /// Shows a snapshot, unless a newer one is shown already: each screen's subscription brings them. A lost
    /// connection or a refused password goes to the banner (01 › *Connection states*).
    private func apply(_ new: LiveSnapshot) {
        if let date = new.date, let shown = snapshot.date, date < shown { return }
        snapshot = new
        guard let failure = new.failure else {
            reportedFailure = false
            return
        }
        guard !reportedFailure else { return }
        reportedFailure = true
        router?.problems?.note(.live, error: failure)
        router?.connectionFailed(failure)
    }
}

extension View {
    /// Has Live read `topics` while this view is on show, the app is in the foreground and the router answers (04 ›
    /// The engine, *Only what's watched is polled*).
    func watchLive(_ topics: Set<LiveTopic>) -> some View {
        modifier(LiveWatch(topics: topics))
    }
}

private struct LiveWatch: ViewModifier {
    var topics: Set<LiveTopic>
    @Environment(RouterStore.self) private var router
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let live = router.live
        let watching = scenePhase != .background && router.state.allowsLive && !topics.isEmpty
        content
            .task(id: Key(topics: topics, generation: live.generation, watching: watching)) {
                guard watching else { return }
                await live.watch(topics)
            }
    }

    struct Key: Hashable {
        var topics: Set<LiveTopic>
        var generation: Int
        var watching: Bool
    }
}
