import InternetBoxKit
import SwiftUI
import UniformTypeIdentifiers

/// Backups (01 › Router, Advanced): save the router's settings to a file in Files, and restore them from one. A backup
/// holds the router's passwords: it's downloaded only after Face ID or the passcode (01 › Secrets), goes only where the
/// user saves it, and the app doesn't keep it.
struct BackupSection: View {
    @Environment(AppModel.self) private var app
    @Environment(RouterStore.self) private var router
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// The backup on its way to Files, while the save dialog shows.
    @State private var backup: BackupFile?
    @State private var isDownloading = false
    @State private var choosesFile = false
    @State private var problem: Problem?

    // The dialogs are on the buttons: on a Section, SwiftUI would put them on each row.
    var body: some View {
        let phase = changes.phase(of: Self.restoreKey)
        Section {
            Button {
                Task { await save() }
            } label: {
                Label {
                    ChangeLabel("Save a backup", phase: isDownloading ? .sending : nil)
                } icon: {
                    Image(systemName: "square.and.arrow.down")
                }
            }
            .disabled(isDownloading || isOffline)
            .accessibilityIdentifier("saveBackup")
            .fileExporter(
                isPresented: Binding(get: { backup != nil }, set: { if !$0 { backup = nil } }), document: backup,
                contentType: BackupFile.type, defaultFilename: BackupFile.name()
            ) { result in
                backup = nil
                if case .failure(let error) = result, (error as? CocoaError)?.code != .userCancelled {
                    problem = Problem(
                        title: String(localized: "The backup wasn't saved"), message: error.localizedDescription)
                }
            }
            Button {
                choosesFile = true
            } label: {
                Label {
                    VStack(alignment: .leading) {
                        ChangeLabel("Restore a backup", phase: phase)
                    }
                } icon: {
                    Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                }
            }
            .disabled(phase != nil || isOffline)
            .accessibilityIdentifier("restoreBackup")
            .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.data]) { result in
                switch result {
                case .success(let url): Task { await restore(from: url) }
                case .failure(let error):
                    problem = Problem(title: Self.notRestored, message: error.localizedDescription)
                }
            }
            .alert(
                problem?.title ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } }),
                presenting: problem
            ) { _ in
                Button("OK") {}
            } message: { problem in
                Text(problem.message)
            }
        } header: {
            Text("Backups")
        } footer: {
            Text(
                "A backup holds all the router's settings, with its passwords. Keep it somewhere safe. Restoring one replaces every setting, and the router restarts."
            )
        }
    }

    struct Problem: Equatable {
        var title: String
        var message: String
    }

    private static let restoreKey = "nmc.restore"
    private static let notRestored = String(localized: "Nothing was restored")

    /// Downloads the backup after Face ID or the passcode, then shows the save dialog.
    private func save() async {
        guard await app.secrets.unlock(reason: String(localized: "Save a backup of the router's settings")) else {
            return
        }
        isDownloading = true
        defer { isDownloading = false }
        switch await router.read("nmc.backup", { try await $0.nmc.backup() }) {
        case .value(let data):
            backup = BackupFile(data: data)
        case .failed(let error):
            problem = Problem(
                title: String(localized: "The router didn't give a backup"),
                message: error.map { ChangeFailure($0, secretResult: true).message }
                    ?? String(localized: "Something went wrong."))
        case .hidden:
            problem = Problem(
                title: String(localized: "The router didn't give a backup"),
                message: String(localized: "This router can't save backups."))
        case .connectionLost, .cancelled:
            break
        }
    }

    /// Reads the file the user chose and checks it's a backup before asking, then restores it.
    private func restore(from url: URL) async {
        let file: Data
        do {
            file = try await BackupFile.read(url)
            _ = try InternetBox.NMC.checkedBackup(file)
        } catch {
            let message = (error as? RouterError).map { ChangeFailure($0).message } ?? error.localizedDescription
            problem = Problem(title: Self.notRestored, message: message)
            return
        }
        problem = await Self.restore(file, name: url.lastPathComponent, on: router)
    }

    /// Restores the file (`restore(_:name:)`), then says if the router didn't restart: then it didn't restore the file
    /// either. A minute after it had started, the router took a restore without restarting (08 › H28).
    static func restore(_ file: Data, name: String, on router: RouterStore) async -> Problem? {
        let before = await starts(on: router)
        switch await router.changes.perform(restore(file, name: name)) {
        case .done, .unconfirmed:
            guard let before, let after = await starts(on: router), after <= before else { return nil }
            return Problem(
                title: notRestored,
                message: String(
                    localized:
                        "The router didn't restart, though it normally does after a restore. This can happen in the first few minutes after it starts: try again in a few minutes."
                ))
        case .cancelled, .failed:
            return nil
        }
    }

    /// How many times the router has started (`nmc.reboot_info`), or nil if it can't be read.
    private static func starts(on router: RouterStore) async -> Int64? {
        let read = await router.read("nmc.reboot_info") { RebootInfo(json: try await $0.nmc.rebootInfo().body) }
        guard case .value(let info) = read else { return nil }
        return info.bootCounter
    }

    /// `nmc.restore`: it asks first, and restarts the router, which cuts every device off, this iPhone too (01 ›
    /// Safety). Then the "Restarting…" screen waits until it answers again, and everything is read again.
    static func restore(_ file: Data, name: String) -> Change<String> {
        Change(
            "nmc.restore", key: restoreKey, details: [ChangeDetail(label: String(localized: "File"), value: name)],
            cutsOff: .restart
        ) { try await $0.nmc.restore(file) }
    }
}

/// A backup file, as the router saves it: base 64 text, with the ending ".cfg", which the router's web page asks for.
struct BackupFile: FileDocument {
    static let type = UTType(filenameExtension: "cfg", conformingTo: .data) ?? .data
    static let readableContentTypes = [type]
    /// No file the router could restore is this big: a bigger one isn't read.
    static let largest = 10_000_000

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    /// e.g. "internetbox-2026-12-03.cfg".
    static func name(on date: Date = .now) -> String {
        "internetbox-\(date.formatted(.iso8601.year().month().day())).cfg"
    }

    /// A file the user chose in Files, up to `largest`.
    static func read(_ url: URL) async throws -> Data {
        try await Task.detached {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: largest + 1) ?? Data()
            guard data.count <= largest else {
                throw RouterError.invalidInput(
                    String(localized: "This file is too big to be a backup of the router's settings."))
            }
            return data
        }.value
    }
}

#Preview {
    DemoPreview(advanced: true) {
        NavigationStack {
            List {
                BackupSection()
            }
        }
    }
}
