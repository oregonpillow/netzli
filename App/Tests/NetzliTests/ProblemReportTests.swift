import DemoRouter
import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// Problem reports (01 › *Reporting a problem*, 02 › Problem reports): what goes in, and that nothing personal does.
@MainActor
@Suite("Problem reports")
struct ProblemReportTests {
    static let now = TestDates.tuesday(at: 12)

    static func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }

    /// MetricKit's call stack tree, as `MXCallStackTree.jsonRepresentation()` gives it: the root frame is the
    /// innermost.
    static let callStackTree = Data(
        """
        {"callStackPerThread": true, "callStacks": [
          {"threadAttributed": false, "callStackRootFrames": [
            {"binaryName": "libsystem_kernel.dylib", "offsetIntoBinaryTextSegment": 4096, "sampleCount": 1}]},
          {"threadAttributed": true, "callStackRootFrames": [
            {"binaryName": "Netzli", "binaryUUID": "70B89F27-1634-3580-A695-57CDB41D7743",
             "offsetIntoBinaryTextSegment": 1715004, "address": 4305567548, "sampleCount": 1,
             "subFrames": [
               {"binaryName": "SwiftUI", "offsetIntoBinaryTextSegment": 4509944, "sampleCount": 1}]}]}]}
        """.utf8)

    static let crash = Crash(
        date: ago(2 * 24 * 3600), build: "305", exceptionType: 1, exceptionCode: 0, signal: 11,
        callStackTree: callStackTree)

    static let capabilities = Capabilities(
        serialNumber: "SN-PLANTED-0001", model: "IB5-P-00", firmware: "15.21.34",
        line: InternetLine(kind: .fibre, linkType: "gpon", activeWANInterface: "XGS-PON", interface: "veip0"),
        accessPoints: [
            WiFiAccessPointInfo(name: "vap2g0priv", isGuest: false, radio: "wl0", band: .twoPointFourGHz),
            WiFiAccessPointInfo(name: "vap5g0priv", isGuest: false, radio: "wl1", band: .fiveGHz),
            WiFiAccessPointInfo(name: "vap6g0priv", isGuest: false, radio: "wl2", band: .sixGHz),
            WiFiAccessPointInfo(name: "vap5g0guest", isGuest: true, radio: "wl1", band: .fiveGHz),
            WiFiAccessPointInfo(name: "vap2g0guest", isGuest: true, radio: "wl0", band: .twoPointFourGHz),
        ],
        networkBands: [.fiveGHz, .twoPointFourGHz, .sixGHz], hasSixGHz: true,
        ethernetPorts: ["ETH0", "ETH1", "ETH2", "ETH3", "ETH4"], hasWireGuard: true, wlanBoxes: 0,
        missingFunctions: ["mitigation.status", "made.up"], probedAt: now)

    /// The file in a ZIP file of `ZipFile`'s: one, with its sizes in its header. (`ZipFileTests` checks those with
    /// macOS's unzip.)
    static func unzipped(_ zip: Data) throws -> (name: String, contents: Data) {
        let zip = Data(zip)
        func number<Number: FixedWidthInteger>(at offset: Int, _: Number.Type) -> Int {
            Int(Number(littleEndian: zip.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Number.self) }))
        }
        try #require(number(at: 0, UInt32.self) == 0x0403_4b50, "a ZIP file")
        let nameEnd = 30 + number(at: 26, UInt16.self)
        let start = nameEnd + number(at: 28, UInt16.self)
        let stored = Data(zip[start..<start + number(at: 18, UInt32.self)])
        let contents =
            number(at: 8, UInt16.self) == 8 ? try (stored as NSData).decompressed(using: .zlib) as Data : stored
        #expect(contents.count == number(at: 22, UInt32.self))
        return (String(decoding: zip[30..<nameEnd], as: UTF8.self), contents)
    }

    static func report(problems: [Problem] = [], crashes: [Crash] = []) -> ProblemReport {
        ProblemReport(
            netzli: .init(
                version: "1.0.0", build: "310", language: "German", advancedMode: true, livePace: .normal,
                routers: 1, isDemo: false),
            phone: .init(model: "iPhone15,2", system: "iOS 27.2", connection: .wifi, localNetwork: .allowed),
            router: .init(
                model: "IB5-P-00", firmware: "15.21.34", hardware: "1.0", reach: .name, state: "connected"),
            capabilities: capabilities, problems: problems, crashes: crashes, now: now)
    }

    static let problems: [Problem] = {
        var refused = Problem(
            .change, function: "wifi.set_enabled", kind: .refused, httpStatus: 500, codes: [196618], at: ago(3 * 3600))
        refused.last = ago(3600)
        refused.count = 3
        return [
            Problem(.read, function: "wifi.steering", kind: .unexpectedAnswer, at: ago(120)),
            refused,
            Problem(.connection, kind: .notAtHome, at: ago(30 * 3600)),
            Problem(.connection, kind: .unreachable, errorCode: -1001, at: ago(3 * 24 * 3600)),
            Problem(.read, function: "made.up", kind: .failed, at: ago(4 * 24 * 3600)),
        ]
    }()

    @Test("The report: every line, as 01's example")
    func golden() {
        let report = Self.report(problems: Self.problems, crashes: [Self.crash])
        #expect(
            report.text == """
                Netzli report
                Netzli: 1.0.0 (310), German, Advanced mode on, Live updates Normal, 1 router
                iPhone: iPhone15,2, iOS 27.2, Wi-Fi, local network allowed
                Router: IB5-P-00, firmware 15.21.34, hardware 1.0, by its name, HTTPS, connected
                Internet: fibre (gpon, XGS-PON)
                Has: 2.4, 5 and 6 GHz; guest Wi-Fi on 2.4 and 5 GHz; 5 Ethernet ports; WireGuard; no WLAN-Box
                Doesn't have: mitigation.status
                Went wrong:
                - 2 min ago: read wifi.steering: unexpected answer
                - 1 h ago, 3 times: change wifi.set_enabled: refused, HTTP 500, router error 196618
                - yesterday: connection: not at home
                - 3 days ago: connection: unreachable, error -1001
                - 4 days ago: read: failed
                Crashed: 2 days ago, build 305: EXC_BAD_ACCESS (SIGSEGV)
                  Netzli +0x1a2b3c
                  SwiftUI +0x44d0f8
                """)
        #expect(!report.text.contains("SN-PLANTED"), "not the serial number")
        #expect(report.isTestedModel == true, "the Internet-Box 5 Pro is Netzli's test router (00)")
        var older = report
        older.router?.model = "SG2-NP-00"
        #expect(older.isTestedModel == false, "the Internet-Box 2 hasn't been tested in full: Report how it goes")
    }

    @Test("With an alert on: which, whether iOS lets Netzli check, and the checks of the last 7 days")
    func alerts() {
        var report = Self.report()
        func line() -> String { report.text.components(separatedBy: "\n")[2] }
        report.alerts = .init(
            kinds: [.newDevice, .restarted], refresh: .on,
            checks: [
                .init(date: Self.ago(8 * 24 * 3600), reached: true),
                .init(date: Self.ago(26 * 3600), reached: false),
                .init(date: Self.ago(5 * 3600), reached: true),
                .init(date: Self.ago(2 * 3600), reached: true),
            ])
        #expect(
            line()
                == "Alerts: newDevice, restarted; background refresh on; 3 checks in the last 7 days, 2 reached the router, last: 2 h ago"
        )
        #expect(report.text.components(separatedBy: "\n")[1].hasPrefix("Netzli: "))
        report.alerts = .init(kinds: [.publicAddress], refresh: .lowPowerMode, checks: [])
        #expect(
            line() == "Alerts: publicAddress; background refresh off in Low Power Mode; no checks in the last 7 days")
        report.alerts = .init(
            kinds: [.ipConflict], refresh: .off, checks: [.init(date: Self.ago(30), reached: false)])
        #expect(
            line()
                == "Alerts: ipConflict; background refresh off; 1 check in the last 7 days, 0 reached the router, last: just now"
        )
    }

    @Test("The iPad app on a Mac names the Mac and macOS, not the iPad that macOS makes it see")
    func mac() {
        var report = Self.report()
        report.phone = .init(
            model: "Mac15,7", system: "macOS 26.7.5", connection: .wired, localNetwork: .allowed, isMac: true)
        #expect(report.text.contains("\nMac (iPad app): Mac15,7, macOS 26.7.5, wired, local network allowed\n"))
    }

    @Test("Without a router, with nothing wrong, in the demo")
    func otherStates() {
        var report = Self.report()
        report.router = nil
        report.capabilities = nil
        report.phone.localNetwork = .denied
        #expect(
            report.text == """
                Netzli report
                Netzli: 1.0.0 (310), German, Advanced mode on, Live updates Normal, 1 router
                iPhone: iPhone15,2, iOS 27.2, Wi-Fi, local network not allowed
                Router: none yet
                Went wrong: nothing in the last 7 days
                """)
        #expect(report.isTestedModel == nil)

        report.router = .init(
            model: "IB4-00", firmware: "15.21.36", hardware: "4.3", reach: .publicAddress, isPlainHTTP: true,
            hasOwnPort: true, isPinned: true, state: "not at home")
        #expect(
            report.text.contains(
                "Router: IB4-00, firmware 15.21.36, hardware 4.3, at a public address, plain HTTP, its own port, a certificate the user trusts, not at home"
            ))
        #expect(report.isTestedModel == true)

        report.router?.reach = .demo
        report.router?.state = ConnectionState.demo.reportName
        report.netzli.isDemo = true
        #expect(report.text.contains("Router: IB4-00, firmware 15.21.36, hardware 4.3, in the demo\n"))
        #expect(report.text.contains("1 router, demo\n"))
        #expect(report.isTestedModel == nil, "the demo doesn't ask how it goes")
    }

    @Test("GitHub's forms, filled in, and an address GitHub takes")
    func issueAddress() throws {
        let report = Self.report(problems: Self.problems, crashes: [Self.crash])
        let url = report.issueURL()
        #expect(
            url.absoluteString.hasPrefix(
                "https://github.com/oregonpillow/netzli/issues/new?template=bug.yml&report=Netzli%20report%0A"))
        #expect(url.absoluteString.contains("Netzli%20%2B0x1a2b3c"), "a plus isn't a space")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "report" }?.value == report.text)

        let router = report.issueURL(howItGoes: true)
        let routerItems = try #require(URLComponents(url: router, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(routerItems.first { $0.name == "template" }?.value == "router.yml")
        #expect(routerItems.first { $0.name == "title" }?.value == "Netzli on Internet-Box 5 Pro (IB5-P-00)")
        #expect(
            ProblemReport.ideaURL.absoluteString
                == "https://github.com/oregonpillow/netzli/issues/new?template=idea.yml")

        // So many problems that they don't all fit: the oldest go first.
        let many = (0..<30).map { index in
            Problem(
                .change, function: "wifi.set_network", kind: .refused, httpStatus: 500,
                codes: Array(repeating: 196_618, count: 40), at: Self.ago(Double(index) * 60 + 30))
        }
        let long = Self.report(problems: many, crashes: [Self.crash])
        let longURL = long.issueURL()
        #expect(longURL.absoluteString.count <= ProblemReport.longestAddress)
        let text = try #require(
            URLComponents(url: longURL, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "report" }?
                .value)
        #expect(text.contains("- just now: change wifi.set_network"), "the newest stays")
        #expect(text.contains("older problems, left out to fit"))
        #expect(text.contains("Crashed: "))
        #expect(long.text.contains("- and 10 older problems, left out to fit"), "at most 20")
    }

    @Test("Only tokens from the router and the system: versions, models, binaries")
    func tokens() {
        #expect(ReportValue.token("15.21.36") == "15.21.36")
        #expect(ReportValue.token("iPhone15,2") == "iPhone15,2")
        #expect(ReportValue.token("libswift_Concurrency.dylib") == "libswift_Concurrency.dylib")
        #expect(ReportValue.token("Anna's iPhone") == nil)
        #expect(ReportValue.token("") == nil)
        #expect(ReportValue.token(String(repeating: "a", count: 33)) == nil)
        #expect(ReportValue.language("de") == "German")
        #expect(ReportValue.language("fr") == "French")

        #expect(ProblemReport.Router.Reach(try! RouterAddress("internetbox.swisscom.ch"), isDemo: false) == .name)
        #expect(ProblemReport.Router.Reach(try! RouterAddress("192.168.1.1"), isDemo: false) == .privateAddress)
        #expect(ProblemReport.Router.Reach(try! RouterAddress("10.0.0.138:8443"), isDemo: false) == .privateAddress)
        #expect(ProblemReport.Router.Reach(try! RouterAddress("169.254.1.1"), isDemo: false) == .linkLocalAddress)
        #expect(ProblemReport.Router.Reach(try! RouterAddress("[fe80::1]"), isDemo: false) == .linkLocalAddress)
        #expect(ProblemReport.Router.Reach(try! RouterAddress("[fd00::1]"), isDemo: false) == .privateAddress)
        #expect(ProblemReport.Router.Reach(try! RouterAddress("203.0.113.7"), isDemo: false) == .publicAddress)
        #expect(ProblemReport.Router.Reach(try! RouterAddress("[2001:db8::1]"), isDemo: false) == .publicAddress)
        #expect(ProblemReport.Router.Reach(try! RouterAddress("home.example.org"), isDemo: false) == .hostName)
        #expect(ProblemReport.Router.Reach(.standard, isDemo: true) == .demo)
    }

    // MARK: - The problems

    @Test("A problem keeps the error's kind, numbers and function, not its text")
    func problemFromError() throws {
        let planted = "Annas iPhone 192.168.1.20"
        let refused = RouterError.rejected(
            httpStatus: 500, reasons: [RouterReason(code: 196618, description: planted, info: planted)])
        let problem = try #require(Problem(.change, function: "devices.rename", error: refused, at: Self.now))
        #expect(problem.kind == .refused)
        #expect(problem.httpStatus == 500)
        #expect(problem.codes == [196618])
        #expect(problem.function == "devices.rename")
        let saved = String(decoding: try JSONEncoder.storage.encode(problem), as: UTF8.self)
        #expect(!saved.contains("Annas"), "\(saved)")
        #expect(!saved.contains("192.168"), "\(saved)")

        for error: RouterError in [
            .invalidInput(planted), .unexpectedAnswer("Not JSON: \(planted)"), .certificate(planted),
        ] {
            let problem = try #require(Problem(.read, function: "wifi.ssid", error: error, at: Self.now))
            let saved = String(decoding: try JSONEncoder.storage.encode(problem), as: UTF8.self)
            #expect(!saved.contains("Annas"), "\(saved)")
        }
        let timeout = try #require(
            Problem(.read, error: RouterError.unreachable(underlying: URLError(.timedOut)), at: Self.now))
        #expect(timeout.kind == .unreachable)
        #expect(timeout.errorCode == -1001)
        #expect(Problem(.read, error: CancellationError(), at: Self.now) == nil, "a cancelled read isn't a problem")
        #expect(Problem(.read, function: "devices.made_up", kind: .failed, at: Self.now).function == nil)
    }

    @Test("The problem log: the same within an hour counts, 7 days, 100 at most, kept in a file")
    func problemLog() throws {
        let test = TestStorage()
        defer { test.remove() }
        let log = ProblemLog(url: test.storage.problemsURL)
        var clock = Self.ago(10 * 24 * 3600)
        log.clock = { clock }
        log.note(.connection, .notAtHome)
        clock = Self.ago(2 * 3600)
        log.note(.read, function: "wifi.status", .unexpectedAnswer)
        #expect(log.problems.count == 1, "older than 7 days goes")
        clock = Self.ago(3600 + 60)
        log.note(.read, function: "wifi.status", .unexpectedAnswer)
        clock = Self.ago(60)
        log.note(.read, function: "wifi.status", .unexpectedAnswer)
        clock = Self.ago(30)
        log.note(.read, function: "wifi.ssid", .unexpectedAnswer)
        log.note(.read, error: CancellationError())
        #expect(log.problems.map(\.count) == [2, 1, 1], "\(log.problems)")
        #expect(log.recent(now: Self.now).map(\.function) == ["wifi.ssid", "wifi.status", "wifi.status"])

        let again = ProblemLog(url: test.storage.problemsURL)
        #expect(again.problems == log.problems, "kept in a file")

        for index in 0..<150 {
            clock = Self.ago(Double(150 - index))
            log.note(Problem(.read, function: "wifi.status", kind: .refused, httpStatus: 500 + index, at: clock))
        }
        #expect(log.problems.count == ProblemLog.limit)
        #expect(log.problems.last?.httpStatus == 649, "the newest stay")
    }

    // MARK: - Crashes

    @Test("A crash from MetricKit: its kind and the crashed thread's frames, not its message")
    func crash() {
        let crash = Self.crash
        #expect(crash.exception == "EXC_BAD_ACCESS")
        #expect(crash.signal == "SIGSEGV")
        #expect(
            crash.frames == [.init(binary: "Netzli", offset: 1_715_004), .init(binary: "SwiftUI", offset: 4_509_944)])
        #expect(Crash.frames(in: Data("not JSON".utf8)).isEmpty)
        #expect(
            Crash(
                date: Self.now, build: "a build's name", exceptionType: 99, exceptionCode: nil, signal: nil,
                callStackTree: nil
            ).build == nil)
        #expect(Crash.exceptionName(99) == "exception 99")
    }

    @Test("The crash log keeps the last 3 crashes of 7 days")
    func crashLog() {
        let test = TestStorage()
        defer { test.remove() }
        let log = CrashLog(url: test.storage.crashesURL)
        let crashes = [1, 3, 5, 8, 2].map { days in
            Crash(
                date: Self.ago(Double(days) * 24 * 3600), build: "30\(days)", exceptionType: 10, exceptionCode: nil,
                signal: 6, callStackTree: nil)
        }
        log.add(crashes, now: Self.now)
        #expect(log.recent(now: Self.now).map(\.build) == ["301", "302", "303"])
        #expect(CrashLog(url: test.storage.crashesURL).crashes.count == 3, "kept in a file")

        var report = Self.report(crashes: log.recent(now: Self.now))
        report.capabilities = nil
        #expect(
            report.text.hasSuffix("Crashed: yesterday, build 301: EXC_CRASH (SIGABRT)\n  and 2 more crashes this week"),
            "\(report.text)")
    }

    // MARK: - The app

    @Test("A report from the demo: its failures, and nothing of the household's")
    func demoHousehold() async throws {
        let test = TestStorage()
        defer { test.remove() }
        let app = AppModel(
            storage: test.storage, launch: LaunchOptions(arguments: ["Netzli", "-demoFail", "getWANStatus"]))
        await app.enterDemo()
        let router = try #require(app.router)
        await router.refresh()
        await router.more.loadRemoteAccess()
        await router.more.loadNetwork()

        let report = ProblemReport.current(app, now: .now)
        let text = report.text
        #expect(text.contains("Router: IB4-00, firmware "), "\(text)")
        #expect(text.contains("read nmc.wan_status: refused, HTTP 500"), "\(text)")
        #expect(app.problems.problems.isEmpty, "the demo's problems stay in the demo")

        var personal: Set<String> = [router.profile.serialNumber]
        for device in router.devices.all {
            personal.formUnion([device.name, device.mac, device.ip].compactMap { $0 })
            personal.formUnion(device.ipv6Addresses ?? [])
        }
        for network in router.wifi.summary.value?.networks ?? [] {
            personal.formUnion([network.ssid, network.password].compactMap { $0 })
        }
        #expect(personal.count > 30)
        for value in personal where value.count >= 3 {
            #expect(!text.contains(value), "\(value) is in the report")
        }
    }

    @Test("The router's answers: a file from the demo's router, without the household, deleted when it's done")
    func answersFile() async throws {
        let test = TestStorage()
        defer { test.remove() }
        let app = AppModel(storage: test.storage, launch: LaunchOptions(arguments: ["Netzli"]))
        await app.enterDemo()
        let router = try #require(app.router)
        await router.refresh()

        let folder = URL.temporaryDirectory.appending(path: "\(test.name).report", directoryHint: .isDirectory)
        let answers = RouterAnswersFile(folder: folder)
        answers.start(router)
        guard case .asking(0, let total) = answers.state else {
            Issue.record("\(answers.state)")
            return
        }
        #expect(total > 40)
        await answers.finished()
        guard case .ready(let url, let bytes) = answers.state else {
            Issue.record("\(answers.state)")
            return
        }
        #expect(url.lastPathComponent.hasPrefix("netzli-IB4-00-"), "\(url.lastPathComponent)")
        #expect(url.pathExtension == "zip", "GitHub's iPhone app adds a .zip, but not a .json")
        let zip = try Data(contentsOf: url)
        #expect(zip.count == bytes)
        let (name, data) = try Self.unzipped(zip)
        #expect(name == url.deletingPathExtension().lastPathComponent + ".json")
        #expect(data.count > 5 * zip.count, "compressed")
        let file = try Fixture(data: data)
        #expect(file.recordedBy?.hasPrefix("Netzli ") == true)
        #expect(file.entries.count >= total - 5)

        let text = String(decoding: data, as: UTF8.self)
        // The demo's MAC and IPv6 addresses and serial number are stand-ins already, as in the fixtures: in the file, the
        // same stand-ins can stand for other things (`ReportFileTests` plants real-looking ones). Its names and private
        // IPv4 addresses are the household's.
        var personal: Set<String> = []
        for device in router.devices.all {
            personal.formUnion([device.name, device.ip].compactMap { $0 })
        }
        for network in router.wifi.summary.value?.networks ?? [] {
            personal.formUnion([network.ssid, network.password].compactMap { $0 })
        }
        #expect(personal.count > 20)
        for value in personal where value.count >= 3 {
            let word = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: value) + "(?![\\p{L}\\p{N}])"
            #expect(text.range(of: word, options: .regularExpression) == nil, "\(value) is in the file")
        }
        #expect(!text.contains("192.168."))

        answers.stop()
        #expect(answers.state == .idle)
        #expect(!FileManager.default.fileExists(atPath: folder.path()))
    }
}
