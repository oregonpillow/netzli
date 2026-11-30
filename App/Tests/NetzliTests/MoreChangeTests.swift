import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// More's changes (07 › P3.4, 01 › More), with the demo's router: what each sends, and what the screens show once it's
/// read back.
@MainActor
@Suite("More's changes")
struct MoreChangeTests {
    // MARK: - Router

    @Test("The lights: a brightness from 0 (off) to 100, without asking, read back")
    func lights() async throws {
        let home = try await ChangeTests.Household()
        let more = home.router.more
        await more.loadLights()
        #expect(more.statusLight.value?.brightness == 100 && more.wifiLight.value?.brightness == 100)

        let (question, off) = await home.perform(LightRow.change(.status, brightness: 0))
        #expect(question == nil)
        #expect(off.result != nil)
        #expect(more.statusLight.value?.brightness == 0, "read back")
        #expect(more.wifiLight.value?.brightness == 100)

        let dimmed = await home.changes.perform(LightRow.change(.wireless, brightness: 30))
        #expect(dimmed.result != nil)
        #expect(more.wifiLight.value?.brightness == 30)
        #expect(LightRow.key(.status) != LightRow.key(.wireless), "each light's slider waits for its own change")
    }

    @Test("A light's brightness in words")
    func lightWords() {
        #expect(LightRow.words(0) == "Off")
        #expect(LightRow.words(70) == Words.percent(0.7))
        #expect(LightRow.words(100) == Words.percent(1))
    }
}
