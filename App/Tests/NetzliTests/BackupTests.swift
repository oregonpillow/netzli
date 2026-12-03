import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// Backups (07 › P4.4, 01 › Router), with the demo's router: the file, and a restore, which asks first and restarts the
/// router.
@MainActor
@Suite("Backups")
struct BackupTests {
    @Test("The file: the router's ending, today's date, and nothing bigger than a backup could be read")
    func file() async throws {
        let date = try Date("2026-12-03T10:00:00Z", strategy: .iso8601)
        #expect(BackupFile.name(on: date) == "internetbox-2026-12-03.cfg")
        #expect(BackupFile.type.preferredFilenameExtension == "cfg")

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let backup = folder.appending(path: "internetbox.cfg")
        try DemoRouter.backup.write(to: backup)
        #expect(try await BackupFile.read(backup) == DemoRouter.backup)
        let big = folder.appending(path: "big.cfg")
        try Data(count: BackupFile.largest + 1).write(to: big)
        await #expect(throws: RouterError.self) { try await BackupFile.read(big) }
    }

    @Test("A restore asks first, with the file and the warning; then the router restarts and everything is read again")
    func restore() async throws {
        let home = try await ChangeTests.Household()
        await home.connection.set(
            outage: .init(endpoint: "/restore", reachesRouter: false, answered: true, calls: 3))
        let before = await home.demo.requests.count
        let change = BackupSection.restore(DemoRouter.backup, name: "internetbox-2026-12-01.cfg")

        let (refused, cancelled) = await home.perform(change, confirm: false)
        guard case .cancelled = cancelled else {
            Issue.record("\(cancelled)")
            return
        }
        #expect(await home.connection.uploads.isEmpty, "No sends nothing")

        let (question, outcome) = await home.perform(change)
        #expect(question?.text == refused?.text)
        #expect(
            question?.text
                == "Replace all settings with this backup? The router then restarts: internet and Wi-Fi will be down for a few minutes."
        )
        #expect(question?.warning == ChangeCoordinator.thisIPhoneWarning)
        #expect(question?.confirm == "Restore")
        #expect(question?.details == [ChangeDetail(label: "File", value: "internetbox-2026-12-01.cfg")])
        guard case .done = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(await home.connection.uploads == ["/restore"])
        #expect(await home.connection.unanswered == 3)
        #expect(home.waits.states.count == 3 && home.waits.states.allSatisfy { $0 == .restarting })
        #expect(home.router.state == .demo)
        let calls = await home.calls(since: before)
        #expect(calls.contains("NMC/Reboot:get"), "the Router screen's starts")
        #expect(calls.contains("Scheduler:getCompleteSchedules"), "the devices' schedules")
        #expect(home.changes.failure == nil)
    }

    @Test(
        "A restore after which the router doesn't restart says nothing was restored, with or without its answer (08 › H28)",
        arguments: [true, false])
    func notRestarted(answered: Bool) async throws {
        let home = try await ChangeTests.Household()
        let router = home.router
        // The file doesn't reach the router, which goes away for a moment but doesn't restart.
        await home.connection.set(
            outage: .init(endpoint: "/restore", reachesRouter: false, answered: answered, calls: 3))
        let task = Task { await BackupSection.restore(DemoRouter.backup, name: "internetbox.cfg", on: router) }
        #expect(await ChangeTests.yield { home.changes.question != nil })
        home.changes.answer(true)
        let problem = await task.value
        #expect(problem?.title == "Nothing was restored")
        #expect(problem?.message.hasPrefix("The router didn't restart") == true)
        #expect(await home.connection.uploads == ["/restore"])
    }

    @Test("A restore that restarts the router, and one that's cancelled, show no problem")
    func restarted() async throws {
        let home = try await ChangeTests.Household()
        let router = home.router
        await home.connection.set(
            outage: .init(endpoint: "/restore", reachesRouter: false, answered: false, calls: 3, restarts: true))
        let cancelled = Task { await BackupSection.restore(DemoRouter.backup, name: "internetbox.cfg", on: router) }
        #expect(await ChangeTests.yield { home.changes.question != nil })
        home.changes.answer(false)
        #expect(await cancelled.value == nil)

        let restored = Task { await BackupSection.restore(DemoRouter.backup, name: "internetbox.cfg", on: router) }
        #expect(await ChangeTests.yield { home.changes.question != nil })
        home.changes.answer(true)
        #expect(await restored.value == nil)
        #expect(await home.connection.uploads == ["/restore"])
    }
}
