import DemoRouter
import Foundation
import InternetBoxKit
import LiveMetrics
import Testing

@testable import Netzli

/// Live's store (07 › P2): the screens' topics are read while they watch and not after, a new engine for a new
/// connection, the pace, and failures that go to the banner.
@MainActor
@Suite("Live store", .timeLimit(.minutes(1)))
struct LiveStoreTests {
    @Test("A screen's topics are read while it watches, and not once it stops")
    func watch() async throws {
        let (router, demo) = try RouterStore.demo()
        await router.refresh()
        let watching = Task { await router.live.watch([.internet]) }
        try await Self.wait("an internet speed") { router.live.snapshot.internet.currentSpeed(now: .now) != nil }
        #expect(await Self.internetReads(demo) > 0)

        watching.cancel()
        await watching.value
        // The engine hears of it a moment later, and ends a read that's under way.
        try await Task.sleep(for: .milliseconds(500))
        let reads = await Self.internetReads(demo)
        try await Task.sleep(for: .seconds(2.5))
        #expect(await Self.internetReads(demo) == reads, "every 2 s while watched")
        #expect(await demo.changes.isEmpty)
    }

    @Test("restart(): the old engine stops, its screens' watching ends, and they watch the new one")
    func restart() async throws {
        let (router, _) = try RouterStore.demo()
        await router.refresh()
        let watching = Task { await router.live.watch([.internet]) }
        try await Self.wait("an internet speed") { router.live.snapshot.internet.currentSpeed(now: .now) != nil }

        let generation = router.live.generation
        await router.live.restart()
        await watching.value
        #expect(router.live.generation == generation + 1, "the screens on show watch again")

        let again = Task { await router.live.watch([.health]) }
        try await Self.wait("the router's load") { router.live.snapshot.systemInfo != nil }
        again.cancel()
    }

    @Test("Live updates: the engine reads at the new pace")
    func pace() async throws {
        let (router, _) = try RouterStore.demo()
        await router.refresh()
        let watching = Task { await router.live.watch([.internet]) }
        try await Self.wait("a first snapshot") { router.live.snapshot.date != nil }
        #expect(router.live.snapshot.pace == .normal)

        router.live.setPace(.fast)
        #expect(router.live.pace == .fast)
        try await Self.wait("the fast pace") { router.live.snapshot.pace == .fast }
        watching.cancel()
    }

    @Test("A refused password while Live reads: Enter password, once, and Live stops reading")
    func wrongPassword() async throws {
        let demo = try DemoRouter.household()
        let connection = SwitchingConnection(demo)
        let router = RouterStore(profile: AppModel.demoProfile(), link: .switching(connection))
        await router.refresh()
        #expect(router.state == .connected)
        let watching = Task { await router.live.watch([.internet]) }
        try await Self.wait("an internet speed") { router.live.snapshot.internet.currentSpeed(now: .now) != nil }

        await connection.fail(with: .wrongPassword)
        try await Self.wait("Enter password") { router.state == .wrongPassword }
        #expect(router.profile.passwordNeeded)
        let refused = await connection.refused
        try await Task.sleep(for: .seconds(2.5))
        #expect(await connection.refused == refused, "no more tries with a refused password (08 › H2)")
        watching.cancel()
    }

    /// Waits until `condition` holds, for up to 10 s.
    static func wait(
        _ what: String, within seconds: TimeInterval = 10, sourceLocation: SourceLocation = #_sourceLocation,
        until condition: () -> Bool
    ) async throws {
        let deadline = Date.now.addingTimeInterval(seconds)
        while !condition() {
            guard Date.now < deadline else {
                Issue.record("no \(what) within \(Int(seconds)) s", sourceLocation: sourceLocation)
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// How often the demo was asked for the internet's counters (S2).
    static func internetReads(_ demo: DemoRouter) async -> Int {
        await demo.requests.count { request in
            guard case .call(let call) = request else { return false }
            return call.urlPath.contains("veip0:getNetDevStats")
        }
    }
}

/// The demo, until told to fail every call with an error from then on.
private actor SwitchingConnection: RouterConnection {
    let base: any RouterConnection
    private var error: RouterError?
    /// The calls refused since then.
    private(set) var refused = 0

    init(_ base: any RouterConnection) {
        self.base = base
    }

    func fail(with error: RouterError) {
        self.error = error
    }

    func call(_ call: RouterCall) async throws -> RouterAnswer {
        if let error {
            refused += 1
            throw error
        }
        return try await base.call(call)
    }

    func download(path: String) async throws -> Data { try await base.download(path: path) }

    func upload(path: String, field: String, filename: String, data: Data) async throws -> String {
        try await base.upload(path: path, field: field, filename: filename, data: data)
    }
}

extension RouterLink {
    /// A real router's link, not the demo's, that answers through `connection` at every address.
    fileprivate static func switching(_ connection: SwitchingConnection) -> RouterLink {
        let info = DeviceInfo(json: ["SerialNumber": "SN0000000001", "ModelName": "IB4-00"])
        return RouterLink(
            connection: connection, isDemo: false, address: .standard, probe: { _ in .internetBox(info) },
            moved: { _ in .switching(connection) }, logout: {}, certificateFailure: { nil })
    }
}
