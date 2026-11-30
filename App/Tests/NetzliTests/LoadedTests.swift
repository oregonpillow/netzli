import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// 01 › *When something's missing*: what a section shows for each state of its data.
@Suite("Loaded sections")
struct LoadedTests {
    static let then = Date(timeIntervalSince1970: 1_800_000_000)
    static let now = then.addingTimeInterval(60)

    @Test("A value is kept until a new one comes, whatever goes wrong in between")
    func apply() {
        var loaded = Loaded<Int>()
        #expect(loaded.isPlaceholder)
        loaded.start()
        #expect(loaded.isLoading && loaded.isPlaceholder)
        loaded.apply(.value(1), at: Self.then)
        #expect(loaded.value == 1 && loaded.updated == Self.then && loaded.phase == .idle && !loaded.isPlaceholder)

        loaded.start()
        loaded.apply(.failed(nil), at: Self.now)
        #expect(loaded.value == 1 && loaded.updated == Self.then && loaded.didFail)

        loaded.start()
        loaded.apply(.connectionLost)
        #expect(loaded.value == 1 && loaded.phase == .idle, "the banner says what's wrong")
        loaded.start()
        loaded.apply(.cancelled)
        #expect(loaded.value == 1 && loaded.phase == .idle)

        loaded.apply(.value(2), at: Self.now)
        #expect(loaded.value == 2 && loaded.updated == Self.now && !loaded.didFail)
    }

    @Test("Not available or not permitted hides the section, also from later reads")
    func hidden() {
        var loaded = Loaded<Int>(value: 1, updated: Self.then)
        loaded.apply(.hidden)
        #expect(loaded.isHidden && loaded.value == nil && !loaded.isPlaceholder)
        loaded.start()
        #expect(loaded.isHidden, "start() doesn't show it again")
        loaded.apply(.value(3), at: Self.now)
        #expect(loaded.value == 3 && !loaded.isHidden, "a value shows it again")
    }

    @Test("A cached value comes back with when it was read")
    func cached() {
        let loaded = Loaded(Cached(value: [1, 2], updated: Self.then))
        #expect(loaded.value == [1, 2] && loaded.updated == Self.then && loaded.phase == .idle)
        #expect(loaded.cached?.value == [1, 2])
        #expect(Loaded<[Int]>(nil).cached == nil)
        #expect(Loaded<[Int]>(nil).isPlaceholder)
    }

    // MARK: - What the section shows

    static func loaded(value: Int?, phase: Loaded<Int>.Phase) -> Loaded<Int> {
        var loaded = Loaded<Int>(value: value, updated: value == nil ? nil : then)
        loaded.phase = phase
        return loaded
    }

    @Test("Nothing yet: the section's shape as a placeholder")
    func placeholder() {
        for phase in [Loaded<Int>.Phase.idle, .loading] {
            let look = SectionLook(Self.loaded(value: nil, phase: phase), isOffline: false)
            #expect(look == SectionLook(hasValue: false, isPlaceholder: true, didFail: false, isOffline: false))
            #expect(look.showsRows && look.isRedacted && !look.isDimmed && look.note == nil)
        }
    }

    @Test("A value: shown as it is, also while it's read again")
    func value() {
        for phase in [Loaded<Int>.Phase.idle, .loading] {
            let look = SectionLook(Self.loaded(value: 1, phase: phase), isOffline: false)
            #expect(look.showsRows && !look.isRedacted && !look.isDimmed && look.note == nil)
        }
    }

    @Test("The read failed: what's kept, dimmed, with Couldn't update; without it, only Couldn't load this.")
    func failed() {
        let kept = SectionLook(Self.loaded(value: 1, phase: .failed), isOffline: false)
        #expect(kept.showsRows && !kept.isRedacted && kept.isDimmed && kept.note == .couldntUpdate)
        let nothing = SectionLook(Self.loaded(value: nil, phase: .failed), isOffline: false)
        #expect(!nothing.showsRows && !nothing.isDimmed && nothing.note == .couldntLoad)
    }

    @Test("Hidden: no rows and no note")
    func hiddenLook() {
        let look = SectionLook(Self.loaded(value: nil, phase: .hidden), isOffline: false)
        #expect(!look.showsRows && !look.isRedacted && look.note == nil)
        #expect(!SectionLook(Self.loaded(value: nil, phase: .hidden), isOffline: true).showsRows)
    }

    @Test("Offline: what's kept, dimmed; with nothing kept, the shape. No notes: the banner says what's wrong.")
    func offline() {
        for phase in [Loaded<Int>.Phase.idle, .loading, .failed] {
            let kept = SectionLook(Self.loaded(value: 1, phase: phase), isOffline: true)
            #expect(kept.showsRows && !kept.isRedacted && kept.isDimmed && kept.note == nil)
            let nothing = SectionLook(Self.loaded(value: nil, phase: phase), isOffline: true)
            #expect(nothing.showsRows && nothing.isRedacted && !nothing.isDimmed && nothing.note == nil)
        }
    }

    @Test("The connection states that make the screens offline")
    func connectionStates() {
        let info = DeviceInfo(json: ["SerialNumber": "SN2"])
        let offline: [ConnectionState] = [
            .notAtHome, .wrongPassword, .loginBlocked(until: Self.now), .busy(retryAt: Self.now),
            .differentRouter(info), .certificateFailed(nil), .reconnecting, .restarting,
        ]
        for state in offline {
            #expect(state.isOffline && !state.allowsReads, "\(state)")
        }
        for state in [ConnectionState.connecting, .connected, .demo] {
            #expect(!state.isOffline && state.allowsReads, "\(state)")
        }
    }
}
