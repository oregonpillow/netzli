import Foundation
import InternetBoxKit
import MetricKit
import os

/// A crash, for problem reports (02 › Problem reports), from the diagnostics iOS hands the app at the next launch
/// (MetricKit). Only values of a known kind: not the exception's message, which can hold data.
struct Crash: Codable, Hashable, Sendable {
    struct Frame: Codable, Hashable, Sendable {
        /// e.g. "Netzli" or "SwiftUI".
        var binary: String
        /// Into the binary's text segment: the build's symbols say where that is in the code.
        var offset: UInt64
    }

    static let framesKept = 12

    var date: Date
    /// The build number, e.g. "305".
    var build: String?
    /// e.g. "EXC_BREAKPOINT".
    var exception: String?
    var exceptionCode: Int?
    /// e.g. "SIGTRAP".
    var signal: String?
    /// The crashed thread's frames, the innermost first.
    var frames: [Frame]

    init(
        date: Date, build: String?, exceptionType: Int?, exceptionCode: Int?, signal: Int?, callStackTree: Data?
    ) {
        self.date = date
        self.build = build.flatMap(ReportValue.token)
        exception = exceptionType.map(Self.exceptionName)
        self.exceptionCode = exceptionCode
        self.signal = signal.map(Self.signalName)
        frames = callStackTree.map(Self.frames(in:)) ?? []
    }

    /// The crashed thread's frames in MetricKit's call stack tree (`MXCallStackTree.jsonRepresentation()`): its root
    /// frame is the innermost, and each frame's first sub-frame the one that called it.
    static func frames(in callStackTree: Data) -> [Frame] {
        guard let tree = try? JSONValue(data: callStackTree), let stacks = tree["callStacks"]?.arrayValue else {
            return []
        }
        let stack = stacks.first { $0["threadAttributed"]?.boolValue == true } ?? stacks.first
        var frame = stack?["callStackRootFrames"]?.arrayValue?.first
        var frames: [Frame] = []
        while let current = frame, frames.count < framesKept {
            let binary = current["binaryName"]?.stringValue.flatMap(ReportValue.token) ?? "?"
            let offset = current["offsetIntoBinaryTextSegment"]?.intValue.flatMap(UInt64.init(exactly:)) ?? 0
            frames.append(Frame(binary: binary, offset: offset))
            frame = current["subFrames"]?.arrayValue?.first
        }
        return frames
    }

    /// The Mach exception's name (`mach/exception_types.h`).
    static func exceptionName(_ type: Int) -> String {
        let names = [
            1: "EXC_BAD_ACCESS", 2: "EXC_BAD_INSTRUCTION", 3: "EXC_ARITHMETIC", 4: "EXC_EMULATION",
            5: "EXC_SOFTWARE", 6: "EXC_BREAKPOINT", 7: "EXC_SYSCALL", 8: "EXC_MACH_SYSCALL", 9: "EXC_RPC_ALERT",
            10: "EXC_CRASH", 11: "EXC_RESOURCE", 12: "EXC_GUARD", 13: "EXC_CORPSE_NOTIFY",
        ]
        return names[type] ?? "exception \(type)"
    }

    static func signalName(_ number: Int) -> String {
        let names = [
            1: "SIGHUP", 2: "SIGINT", 3: "SIGQUIT", 4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 7: "SIGEMT", 8: "SIGFPE",
            9: "SIGKILL", 10: "SIGBUS", 11: "SIGSEGV", 12: "SIGSYS", 13: "SIGPIPE", 14: "SIGALRM", 15: "SIGTERM",
        ]
        return names[number] ?? "signal \(number)"
    }
}

/// Netzli's crashes of the last 7 days, at most 3, for problem reports (02 › Problem reports). iOS hands them over at
/// the next launch; they're kept in a small file, and nothing is sent.
@MainActor
final class CrashLog {
    private static let logger = Logger(subsystem: "netzli", category: "crashes")
    static let keptFor: TimeInterval = 7 * 24 * 3600
    static let limit = 3

    /// The oldest first.
    private(set) var crashes: [Crash]
    private let url: URL?
    private var subscriber: CrashSubscriber?

    /// - Parameter url: the file they're kept in; nil to keep them in memory only.
    init(url: URL?) {
        self.url = url
        crashes =
            url.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder.storage.decode([Crash].self, from: $0) } ?? []
    }

    /// Asks iOS for the crashes' diagnostics, from now on.
    func start() {
        guard subscriber == nil else { return }
        let subscriber = CrashSubscriber { [weak self] found in
            Task { @MainActor in self?.add(found) }
        }
        self.subscriber = subscriber
        MXMetricManager.shared.add(subscriber)
    }

    func add(_ found: [Crash], now: Date = .now) {
        guard !found.isEmpty else { return }
        crashes = Array(
            (crashes + found)
                .filter { now.timeIntervalSince($0.date) <= Self.keptFor }
                .sorted { $0.date < $1.date }
                .suffix(Self.limit))
        Self.logger.notice("Netzli crashed: \(found.count, privacy: .public) crashes handed over")
        save()
    }

    /// The crashes of the last 7 days, the newest first.
    func recent(now: Date) -> [Crash] {
        crashes.filter { now.timeIntervalSince($0.date) <= Self.keptFor }.sorted { $0.date > $1.date }
    }

    private func save() {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder.storage.encode(crashes).write(
                to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Self.logger.error("Can't keep the crashes: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Takes MetricKit's diagnostics, on a queue of its own, and keeps only the crashes' values of a known kind.
private final class CrashSubscriber: NSObject, MXMetricManagerSubscriber, Sendable {
    private let found: @Sendable ([Crash]) -> Void

    init(found: @escaping @Sendable ([Crash]) -> Void) {
        self.found = found
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let crashes = payloads.flatMap { payload in
            (payload.crashDiagnostics ?? []).map { crash in
                Crash(
                    date: payload.timeStampEnd, build: crash.metaData.applicationBuildVersion,
                    exceptionType: crash.exceptionType?.intValue, exceptionCode: crash.exceptionCode?.intValue,
                    signal: crash.signal?.intValue, callStackTree: crash.callStackTree.jsonRepresentation())
            }
        }
        found(crashes)
    }
}
