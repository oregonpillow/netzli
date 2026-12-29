import Foundation
import InternetBoxKit
import os

/// The router's answers for a problem report (01 › *Reporting a problem*, 02 › Problem reports): asks the router for
/// everything Netzli reads, makes the answers safe to post (`Fixture.forReport()`) and saves them in a file to share:
/// a .zip with the .json in it, as GitHub's iPhone app adds a .zip to an issue, but not a .json. The file is in a folder
/// of its own in the temporary folder, deleted when it's no longer needed.
@MainActor
@Observable
final class RouterAnswersFile {
    private static let logger = Logger(subsystem: "netzli", category: "report")
    nonisolated static var standardFolder: URL {
        URL.temporaryDirectory.appending(path: "Report", directoryHint: .isDirectory)
    }

    enum State: Equatable {
        case idle
        case asking(done: Int, total: Int)
        case ready(URL, bytes: Int)
        /// The router stopped answering.
        case failed
    }

    private(set) var state = State.idle
    @ObservationIgnored let folder: URL
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Counts the starts, so a stopped one's progress doesn't show.
    @ObservationIgnored private var run = 0

    init(folder: URL = RouterAnswersFile.standardFolder) {
        self.folder = folder
    }

    /// Asks the router, unless it's asking already or the file is there.
    func start(_ router: RouterStore, now: Date = .now) {
        switch state {
        case .asking, .ready: return
        case .idle, .failed: break
        }
        Self.deleteFiles(in: folder)
        let folder = folder
        let connection = router.link.connection
        let capabilities = router.capabilities
        let info = router.info.value
        let model =
            (info?.productClass ?? capabilities?.model ?? router.profile.model).flatMap(ReportValue.token) ?? "router"
        let firmware =
            (info?.softwareVersion ?? capabilities?.firmware ?? router.profile.firmware).flatMap(ReportValue.token)
            ?? ""
        let version = AboutView.version
        run += 1
        let run = run
        state = .asking(done: 0, total: RouterRecording.plan(capabilities: capabilities).count)
        task = Task {
            do {
                let recording = try await RouterRecording.record(
                    connection, capabilities: capabilities, model: model, firmware: firmware,
                    recordedBy: "Netzli \(version)", now: now
                ) { done, total in
                    await self.asked(done, of: total, run: run)
                }
                let name = ["netzli", model, firmware].filter { !$0.isEmpty }.joined(separator: "-")
                let data = await Task.detached {
                    ZipFile.data(name: "\(name).json", contents: recording.forReport().json.jsonData(pretty: true))
                }.value
                try Task.checkCancellation()
                let url = folder.appending(path: "\(name).zip")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                state = .ready(url, bytes: data.count)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let kind = String(describing: type(of: error))
                Self.logger.notice("The router's answers couldn't be recorded: \(kind, privacy: .public)")
                state = .failed
            }
        }
    }

    /// Stops asking, and deletes the file.
    func stop() {
        task?.cancel()
        task = nil
        state = .idle
        Self.deleteFiles(in: folder)
    }

    /// Until it's done asking, for tests.
    func finished() async {
        await task?.value
    }

    private func asked(_ done: Int, of total: Int, run: Int) {
        guard run == self.run, case .asking = state else { return }
        state = .asking(done: done, total: total)
    }

    /// Deletes the files of earlier reports, e.g. one left when Netzli was closed.
    nonisolated static func deleteFiles(in folder: URL = standardFolder) {
        try? FileManager.default.removeItem(at: folder)
    }
}
