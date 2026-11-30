import Foundation
import InternetBoxKit
import Testing

@testable import LiveMetrics

/// 04 › The engine.
@Suite("Live engine")
struct EngineTests {
    static let start = Date(timeIntervalSinceReferenceDate: 816_000_000)
    static let phone = "AA:BB:CC:DD:EE:01"
    static let laptop = "AA:BB:CC:DD:EE:02"
    static let visitor = "AA:BB:CC:DD:EE:0F"

    static let capabilities = Capabilities(
        serialNumber: "SN0000000001", model: "IB4-00", firmware: "15.21.36",
        line: InternetLine(kind: .fibre, linkType: "gpon", activeWANInterface: "XGS-PON", interface: "veip0"),
        accessPoints: [
            WiFiAccessPointInfo(name: "wl0", isGuest: false, radio: "wifi0_bcm", band: .fiveGHz),
            WiFiAccessPointInfo(name: "wl1", isGuest: false, radio: "wifi1_bcm", band: .twoPointFourGHz),
            WiFiAccessPointInfo(name: "wlguest2", isGuest: true, radio: "wifi1_bcm", band: .twoPointFourGHz),
        ],
        networkBands: [.twoPointFourGHz, .fiveGHz], hasSixGHz: false,
        ethernetPorts: ["ETH0", "ETH1", "ETH2", "ETH3", "ETH4"], hasWireGuard: false, wlanBoxes: 0,
        missingFunctions: [], probedAt: start)

    static func date(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    /// An engine on a fake router that answers every live read, with a test clock that also moves the wall clock.
    struct Setup {
        let router = FakeRouter()
        /// Keeps every request the engine makes, with its outcome.
        let recording: RecordingConnection
        let clock = TestClock()
        let engine: LiveEngine

        init(pace: LivePace = .normal) async {
            let clock = clock
            recording = RecordingConnection(router)
            engine = LiveEngine(
                box: InternetBox(connection: recording), capabilities: EngineTests.capabilities, pace: pace,
                clock: clock, now: { EngineTests.date(clock.seconds) })
            await router.answerLiveReads(clock: clock)
        }

        /// Subscribes, and keeps listening until the returned task is cancelled.
        func watch(_ topics: Set<LiveTopic>) async -> Task<Void, Never> {
            let stream = await engine.subscribe(topics)
            return Task {
                for await _ in stream {}
            }
        }

        /// Waits until this many jobs wait for the clock.
        func settle(sleeping count: Int) async {
            #expect(await eventually { clock.sleeping == count }, "\(clock.sleeping) sleeping, not \(count)")
        }

        /// Moves the clock on, then waits until this many jobs wait for it again.
        func advance(_ seconds: Int, thenSleeping count: Int) async {
            clock.advance(by: .seconds(seconds))
            await settle(sleeping: count)
        }

        func count(_ key: String) async -> Int { await router.count(key) }
    }

    @Test("The internet's history comes first, then its counters at the pace")
    func internet() async throws {
        let setup = await Setup()
        let watcher = await setup.watch([.internet])
        await setup.settle(sleeping: 1)
        #expect(
            await setup.router.keys == [
                "Time:getTime", "Devices.Device.HGW:getEventLog", "NeMo/Intf/veip0:getNetDevStats",
            ])
        var internet = await setup.engine.snapshot.internet
        #expect(internet.runs.map(\.isHistory) == [true, false])
        #expect(internet.runs[0].points.count == 100)
        #expect(internet.runs[0].points.last?.date == Self.date(-5))
        // Until the phone's samples give a speed, it's the history's.
        #expect(internet.currentSpeed(now: Self.date(0)) == Speed(down: 100_000_000, up: 10_000_000))

        await setup.advance(2, thenSleeping: 1)
        internet = await setup.engine.snapshot.internet
        #expect(internet.runs.last?.points.map(\.date) == [Self.date(0), Self.date(2)])
        #expect(internet.speeds().last == SpeedPoint(date: Self.date(2), value: Self.internetSpeed, segment: 1))
        #expect(await setup.count("Devices.Device.HGW:getEventLog") == 1)
        watcher.cancel()
    }

    static let internetSpeed = Speed(down: 100_000_000, up: 10_000_000)

    @Test("Nothing is read after the last subscriber leaves")
    func stops() async throws {
        let setup = await Setup()
        let first = await setup.watch([.internet, .networks, .wifiDevices, .health])
        let second = await setup.watch([.ports, .radios, .fibre, .internet])
        // Internet, networks, guest networks, Wi-Fi devices, temperatures, ports, ETH3's and ETH4's history, radios,
        // fibre.
        await setup.settle(sleeping: 10)
        #expect(await eventually { await setup.router.isPolling })
        first.cancel()
        // The second subscriber still watches the internet.
        #expect(await eventually { await setup.engine.runningJobs.count == 6 })
        await setup.engine.stopped()
        await setup.settle(sleeping: 6)

        second.cancel()
        #expect(await eventually { await setup.engine.runningJobs.isEmpty })
        await setup.engine.stopped()
        #expect(setup.clock.sleeping == 0)
        #expect(await !setup.router.isPolling)
        let requests = await setup.recording.entries.count
        let calls = await setup.router.calls.count
        #expect(requests == calls)
        for _ in 0..<12 { setup.clock.advance(by: .seconds(10)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await setup.recording.entries.count == requests)
        #expect(await setup.router.calls.count == calls)
    }

    @Test("Stopping ends every subscription, and returns once nothing is read")
    func stopAll() async throws {
        let setup = await Setup()
        let stream = await setup.engine.subscribe([.internet, .networks, .health])
        let listener = Task {
            var count = 0
            for await _ in stream { count += 1 }
            return count
        }
        await setup.settle(sleeping: 4)
        #expect(await eventually { await setup.router.isPolling })

        await setup.engine.stop()
        #expect(await listener.value > 1)
        #expect(await setup.engine.runningJobs.isEmpty)
        #expect(setup.clock.sleeping == 0)
        let requests = await setup.recording.entries.count
        for _ in 0..<12 { setup.clock.advance(by: .seconds(10)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await setup.recording.entries.count == requests)
    }

    @Test("One read of the devices on each access point serves every screen")
    func sharedStations() async throws {
        let setup = await Setup()
        let list = await setup.watch([.wifiDevices])
        // A device screen, with the MAC address as the app may write it.
        let device = await setup.watch([
            .device(mac: Self.phone.lowercased(), connection: .wifi(band: .fiveGHz, guest: false))
        ])
        await setup.settle(sleeping: 1)
        #expect(await eventually { await setup.engine.snapshot.device(Self.phone) != nil })
        #expect(await setup.count("NeMo/Intf/wl0:getStationStats") == 1)
        #expect(await setup.count("NeMo/Intf/wl1:getStationStats") == 1)
        // Not on guest access points (04 › Guest Wi-Fi).
        #expect(await setup.router.keys.allSatisfy { !$0.contains("wlguest") })

        for _ in 0..<3 { await setup.advance(5, thenSleeping: 1) }
        #expect(await setup.count("NeMo/Intf/wl0:getStationStats") == 4)
        #expect(await setup.count("Devices.Device.\(Self.phone):getEventLog") == 1)
        let snapshot = await setup.engine.snapshot
        let now = Self.date(15)
        #expect(snapshot.station(Self.phone)?.traffic.currentSpeed(now: now) == Speed(down: 40_000_000, up: 4_000_000))
        #expect(snapshot.station(Self.phone)?.band == .fiveGHz)
        #expect(snapshot.station(Self.laptop)?.accessPoint == "wl1")
        // Not active: it moved to another access point.
        #expect(snapshot.station("AA:BB:CC:DD:EE:03") == nil)

        // The device: its history, then the access point's samples.
        let phone = try #require(snapshot.device(Self.phone))
        #expect(phone.traffic.runs.map(\.isHistory) == [true, false])
        #expect(phone.traffic.runs[0].points.count == 100)
        #expect(phone.traffic.currentSpeed(now: now) == Speed(down: 40_000_000, up: 4_000_000))
        #expect(phone.signal.runs.first?.points.last?.value == -55)
        #expect(phone.signal.current(now: now) == -50)
        // Only watched devices are kept as devices.
        #expect(snapshot.device(Self.laptop) == nil)
        list.cancel()
        device.cancel()
    }

    @Test("A source that's gone stops being read, and the others go on")
    func goneSource() async throws {
        let setup = await Setup()
        await setup.router.fail("NeMo/Intf/wlguest2:getNetDevStats", with: .notAvailable("HTTP 404"))
        let watcher = await setup.watch([.networks])
        await setup.settle(sleeping: 2)
        #expect(await setup.engine.snapshot.unavailable == [.interface("wlguest2")])
        // The guest access points' job has nothing left to read: it ends.
        await setup.advance(5, thenSleeping: 1)
        #expect(await setup.count("NeMo/Intf/wl0:getNetDevStats") == 2)
        #expect(await setup.count("NeMo/Intf/bridge:getNetDevStats") == 2)
        #expect(await setup.count("NeMo/Intf/wlguest2:getNetDevStats") == 1)
        let snapshot = await setup.engine.snapshot
        #expect(snapshot.interfaces["wl0"]?.currentSpeed(now: Self.date(5)) == Speed(down: 50_000_000, up: 5_000_000))
        #expect(snapshot.failure == nil)
        watcher.cancel()
    }

    @Test("Failures are tried again after 2, 4, 8, 16, then 30 s")
    func backoff() async throws {
        #expect((1...6).map(LiveEngine.backoff) == [2, 4, 8, 16, 30, 30])

        let setup = await Setup()
        let unreachable = RouterError.unreachable(underlying: URLError(.timedOut))
        await setup.router.fail("NeMo/Intf/veip0:getNetDevStats", with: unreachable)
        let watcher = await setup.watch([.internet])
        await setup.settle(sleeping: 1)
        #expect(await setup.engine.snapshot.failure != nil)
        var deadlines: [Double] = [setup.clock.deadlines.first ?? 0]
        for wait in [2, 4, 8, 16, 30] {
            await setup.advance(wait, thenSleeping: 1)
            deadlines.append(setup.clock.deadlines.first ?? 0)
        }
        #expect(deadlines == [2, 6, 14, 30, 60, 90])
        // The history was read once, before the first try.
        #expect(await setup.count("Devices.Device.HGW:getEventLog") == 1)

        await setup.router.answerInternetCounters(clock: setup.clock)
        await setup.advance(30, thenSleeping: 1)
        #expect(setup.clock.deadlines == [92])
        #expect(await setup.engine.snapshot.failure == nil)
        watcher.cancel()
    }

    @Test("A refused password stops reading")
    func wrongPassword() async throws {
        let setup = await Setup()
        await setup.router.fail("NeMo/Intf/veip0:getNetDevStats", with: .wrongPassword)
        let watcher = await setup.watch([.internet])
        #expect(await eventually { await setup.engine.snapshot.failure != nil })
        await setup.settle(sleeping: 0)
        setup.clock.advance(by: .seconds(60))
        try await Task.sleep(for: .milliseconds(20))
        #expect(await setup.count("NeMo/Intf/veip0:getNetDevStats") == 1)
        guard case .wrongPassword = await setup.engine.snapshot.failure else {
            Issue.record("Not a wrong password")
            return
        }
        watcher.cancel()
    }

    @Test("The pace sets how often the engine reads, from the next wait on")
    func pace() async throws {
        let setup = await Setup()
        let watcher = await setup.watch([.internet, .wifiDevices])
        await setup.settle(sleeping: 2)
        // Past the devices' second read, 2 s after the first (`firstSpeeds`).
        await setup.advance(2, thenSleeping: 2)
        #expect(setup.clock.deadlines == [4, 7])
        await setup.engine.setPace(.fast)
        await setup.advance(2, thenSleeping: 2)
        #expect(setup.clock.deadlines == [5, 7])
        await setup.engine.setPace(.gentle)
        await setup.advance(1, thenSleeping: 2)
        #expect(setup.clock.deadlines == [7, 10])
        #expect(await setup.engine.snapshot.pace == .gentle)
        watcher.cancel()
    }

    @Test("Counters without history are read again after 2 s, then at the pace, so that their first speed comes soon")
    func firstSpeeds() async throws {
        let setup = await Setup()
        let watcher = await setup.watch([.internet, .networks, .wifiDevices])
        await setup.settle(sleeping: 4)
        #expect(setup.clock.deadlines == [2, 2, 2, 2])
        await setup.advance(2, thenSleeping: 4)
        #expect(setup.clock.deadlines == [4, 7, 7, 7])
        #expect(await setup.count("NeMo/Intf/wl0:getNetDevStats") == 2)
        #expect(await setup.count("NeMo/Intf/wlguest2:getNetDevStats") == 2)
        #expect(await setup.count("NeMo/Intf/wl0:getStationStats") == 2)
        let snapshot = await setup.engine.snapshot
        let now = Self.date(2)
        #expect(snapshot.interfaces["wl0"]?.currentSpeed(now: now) == Speed(down: 50_000_000, up: 5_000_000))
        #expect(snapshot.station(Self.phone)?.traffic.currentSpeed(now: now) == Speed(down: 40_000_000, up: 4_000_000))
        await setup.advance(5, thenSleeping: 4)
        #expect(setup.clock.deadlines == [9, 12, 12, 12])
        watcher.cancel()
    }

    @Test("The router's health comes through an event channel, opened again when a poll fails")
    func health() async throws {
        let setup = await Setup()
        let watcher = await setup.watch([.health])
        await setup.settle(sleeping: 1)
        #expect(await eventually { await setup.router.isPolling })
        #expect(await setup.engine.snapshot.temperatures?.first?.celsius == 54)

        await setup.router.push([Self.sysinfoEvent(at: 0)])
        #expect(await eventually { await setup.engine.snapshot.systemInfo != nil })
        var snapshot = await setup.engine.snapshot
        #expect(snapshot.load.latest?.value == 156_992.0 / 65536)
        #expect(snapshot.memory.latest?.value ?? 0 > 0.5)

        // A failed poll: a new channel at once, without waiting.
        await setup.router.failPolls(1)
        #expect(await eventually { await setup.count("eventmanager:open_channel") == 2 })
        #expect(await eventually { await setup.router.isPolling })
        await setup.router.push([Self.cpuEvent(at: 3, busy: 85)])
        #expect(await eventually { await setup.engine.snapshot.cpu != nil })
        snapshot = await setup.engine.snapshot
        #expect(snapshot.cpuBusy.latest?.value == 85)
        #expect(snapshot.isBusy(now: Self.date(3)))

        // Failing again: a new channel at once, then after 2 s.
        await setup.router.failPolls(2)
        await setup.settle(sleeping: 2)
        #expect(await setup.count("eventmanager:open_channel") == 3)
        setup.clock.advance(by: .seconds(2))
        #expect(await eventually { await setup.count("eventmanager:open_channel") == 4 })
        #expect(await eventually { await setup.router.isPolling })
        watcher.cancel()
    }

    @Test("Ports with a link have their history read, and add up to the wired part")
    func ports() async throws {
        let setup = await Setup()
        let watcher = await setup.watch([.ports, .networks])
        // S14, S3 of the main and of the guest access points, then ETH3's and ETH4's history.
        await setup.settle(sleeping: 5)
        #expect(await setup.count("Devices.Device.ETH0:getEventLog") == 0)
        var snapshot = await setup.engine.snapshot
        #expect(snapshot.ports["ETH3"]?.status?.macs == ["AA:BB:CC:DD:EE:10"])
        #expect(snapshot.ports["ETH4"]?.status?.macs.count == 3)
        #expect(snapshot.ports["ETH3"]?.traffic.points.count == 72)

        await setup.advance(5, thenSleeping: 5)
        await setup.advance(5, thenSleeping: 5)
        await setup.advance(5, thenSleeping: 5)
        #expect(await setup.count("Devices.Device.ETH3:getEventLog") == 2)
        snapshot = await setup.engine.snapshot
        // Read again, the log continues its run.
        #expect(snapshot.ports["ETH3"]?.traffic.runs.count == 1)
        #expect(snapshot.ports["ETH3"]?.traffic.points.count == 73)
        let breakdown = snapshot.breakdown(now: Self.date(15))
        #expect(breakdown.map(\.part) == [.wired, .wifi(.twoPointFourGHz), .wifi(.fiveGHz), .guest])
        #expect(breakdown.map(\.speed?.down) == [25_000_000, 10_000_000, 50_000_000, 1_000_000])
        let users = snapshot.topUsers(now: Self.date(15))
        #expect(users.map(\.user) == [.port("ETH3"), .port("ETH4")])
        watcher.cancel()
    }

    @Test("A device on guest Wi-Fi has its history read every 15 s")
    func guestDevice() async throws {
        let setup = await Setup()
        let watcher = await setup.watch([.device(mac: Self.visitor, connection: .wifi(band: nil, guest: true))])
        await setup.settle(sleeping: 1)
        await setup.advance(15, thenSleeping: 1)
        #expect(await setup.count("Devices.Device.\(Self.visitor):getEventLog") == 2)
        #expect(await setup.count("NeMo/Intf/wl0:getStationStats") == 0)
        let traffic = try #require(await setup.engine.snapshot.device(Self.visitor)?.traffic)
        #expect(traffic.runs.count == 1)
        #expect(traffic.currentSpeed(now: Self.date(15)) == Speed(down: 2_000_000, up: 200_000))
        #expect(await !setup.engine.snapshot.hasNoSamples(Self.visitor))
        watcher.cancel()
    }

    @Test("A guest device whose log is empty, or gone, has no samples (08 › H11)")
    func guestDeviceWithoutHistory() async throws {
        let setup = await Setup()
        await setup.router.answer("Devices.Device.\(Self.visitor):getEventLog", status: [])
        // Not read yet.
        #expect(await !setup.engine.snapshot.hasNoSamples(Self.visitor))
        let watcher = await setup.watch([.device(mac: Self.visitor, connection: .wifi(band: nil, guest: true))])
        await setup.settle(sleeping: 1)
        #expect(await setup.engine.snapshot.hasNoSamples(Self.visitor))
        // Read again every 15 s, in case the router starts a log.
        await setup.advance(15, thenSleeping: 1)
        #expect(await setup.count("Devices.Device.\(Self.visitor):getEventLog") == 2)
        // The device left: the router has no log for it any more, and it's no longer read.
        await setup.router.fail("Devices.Device.\(Self.visitor):getEventLog", with: .notAvailable("HTTP 404"))
        setup.clock.advance(by: .seconds(15))
        #expect(await eventually { await setup.engine.snapshot.unavailable == [.deviceHistory(Self.visitor)] })
        #expect(await setup.engine.snapshot.hasNoSamples(Self.visitor))
        #expect(setup.clock.sleeping == 0)
        watcher.cancel()
    }

    @Test("A wired device's traffic is its port's")
    func wiredDevice() async throws {
        let setup = await Setup()
        let watcher = await setup.watch([.device(mac: "aa:bb:cc:dd:ee:10", connection: .ethernet(port: "eth3"))])
        await setup.settle(sleeping: 1)
        #expect(await setup.engine.runningJobs == [.portHistory("ETH3")])
        #expect(await setup.engine.snapshot.ports["ETH3"]?.traffic.points.count == 72)
        watcher.cancel()
    }

    @Test("The guest network: only its access points' counters, at the pace, one read for every screen")
    func guestNetwork() async throws {
        let setup = await Setup()
        // The screen of a device alone on the guest Wi-Fi.
        let device = await setup.watch([
            .device(mac: Self.visitor, connection: .wifi(band: nil, guest: true)), .guestNetwork,
        ])
        await setup.settle(sleeping: 2)
        #expect(await setup.engine.runningJobs == [.guestDeviceHistory(Self.visitor), .guestNetworks])
        #expect(await setup.count("NeMo/Intf/wlguest2:getNetDevStats") == 1)
        #expect(await setup.router.keys.allSatisfy { !$0.contains("wl0") && !$0.contains("bridge") })
        // Read again after 2 s, so that a speed comes soon, then at the pace.
        await setup.advance(2, thenSleeping: 2)
        #expect(setup.clock.deadlines == [7, 15])
        var snapshot = await setup.engine.snapshot
        let speed = Speed(down: 1_000_000, up: 100_000)
        #expect(snapshot.guestSpeed(now: Self.date(2)) == speed)
        // From its first samples to now.
        #expect(snapshot.guestSpeeds(now: Self.date(2), step: 5).map(\.date) == [Self.date(0), Self.date(2)])
        #expect(snapshot.guestSpeeds(now: Self.date(2), step: 5).allSatisfy { $0.value == speed })

        // Live reads every access point: one read of the guest ones serves both screens.
        let live = await setup.watch([.networks])
        await setup.settle(sleeping: 3)
        await setup.advance(5, thenSleeping: 3)
        #expect(await setup.count("NeMo/Intf/wlguest2:getNetDevStats") == 3)
        #expect(await setup.count("NeMo/Intf/wl0:getNetDevStats") == 2)
        live.cancel()
        #expect(await eventually { await setup.engine.runningJobs.count == 2 })
        snapshot = await setup.engine.snapshot
        #expect(snapshot.guestSpeed(now: Self.date(7)) == speed)
        // In Top devices only when the app says who's alone on the guest Wi-Fi.
        #expect(snapshot.topUsers(now: Self.date(7)).isEmpty)
        #expect(
            snapshot.topUsers(now: Self.date(7), aloneOnGuestWiFi: Self.visitor.lowercased()).map(\.user)
                == [.guest(mac: Self.visitor)])
        device.cancel()
    }
}

// MARK: - The fake router's answers

extension EngineTests {
    static let base: Int64 = 100_000_000_000

    /// A counter at `seconds`, growing by `mbps` Mbit/s.
    static func bytes(_ seconds: Double, mbps: Double) -> JSONValue {
        .int(base + Int64((mbps * 1_000_000 / 8 * seconds).rounded()))
    }

    /// The times of a history's samples, oldest first: every `interval` s, the newest at least a second before
    /// `now`.
    static func sampleTimes(now: Double, interval: Double, count: Int) -> [Double] {
        let newest = ((now - 1 + 5) / interval).rounded(.down) * interval - 5
        return (0..<count).reversed().map { newest - Double($0) * interval }
    }

    static func timestamp(_ seconds: Double) -> JSONValue {
        .string(date(seconds).formatted(.iso8601))
    }

    static func sysinfoEvent(at seconds: Double) -> JSONValue {
        let router: JSONValue = [
            "Timestamp": timestamp(seconds), "loadaverage_1min": 156_992, "loadaverage_5min": 150_336,
            "totalram": 1_001_700_000, "freeram": 323_548_000, "bufferram": 40_004_000, "cachedram": 125_024_000,
            "mem_unit": 1,
        ]
        return [
            "data": ["handler": "Devices.Device.HGW", "object": ["reason": "sysinfo", "attributes": ["HGW": router]]]
        ]
    }

    static func cpuEvent(at seconds: Double, busy: Int) -> JSONValue {
        let all: JSONValue = ["Timestamp": timestamp(seconds), "Total": .int(Int64(busy))]
        return [
            "data": [
                "handler": "Devices.Device.HGW", "object": ["reason": "cpu", "attributes": ["HGW": ["cpu": all]]],
            ]
        ]
    }
}

extension FakeRouter {
    /// Answers every read Live makes, with counters that grow at steady speeds.
    func answerLiveReads(clock: TestClock) {
        typealias T = EngineTests
        on("Time:getTime") { _ in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'Z"
            return ["status": true, "data": ["time": .string(formatter.string(from: T.date(clock.seconds)))]]
        }
        // S1: the internet's history, 100 Mbit/s down and 10 up.
        on("Devices.Device.HGW:getEventLog") { _ in
            let samples = T.sampleTimes(now: clock.seconds, interval: 10, count: 100).map { time -> JSONValue in
                [
                    "veip0": ["RxBytes": T.bytes(time, mbps: 100), "TxBytes": T.bytes(time, mbps: 10)],
                    "brmptcp": ["RxBytes": 0, "TxBytes": 1_143_450], "Timestamp": T.timestamp(time),
                ]
            }
            return ["status": .array(samples)]
        }
        answerInternetCounters(clock: clock)
        // S3 and S4: what the router sends is the download.
        for (name, mbps) in [("wl0", 50.0), ("wl1", 10), ("wlguest2", 1), ("bridge", 100)] {
            on("NeMo/Intf/\(name):getNetDevStats") { _ in
                [
                    "status": [
                        "RxBytes": T.bytes(clock.seconds, mbps: mbps / 10),
                        "TxBytes": T.bytes(clock.seconds, mbps: mbps),
                    ]
                ]
            }
        }
        // S7.
        on("NeMo/Intf/wl0:getStationStats") { _ in
            let phone: JSONValue = [
                "MACAddress": .string(T.phone), "Active": true, "TxBytes": T.bytes(clock.seconds, mbps: 40),
                "RxBytes": T.bytes(clock.seconds, mbps: 4), "SignalStrength": -50, "LastDataDownlinkRate": 600_440,
            ]
            return ["status": [phone]]
        }
        on("NeMo/Intf/wl1:getStationStats") { _ in
            let laptop: JSONValue = [
                "MACAddress": .string(T.laptop), "Active": true, "TxBytes": T.bytes(clock.seconds, mbps: 1),
                "RxBytes": T.bytes(clock.seconds, mbps: 0.1), "SignalStrength": -60,
            ]
            let moved: JSONValue = ["MACAddress": "AA:BB:CC:DD:EE:03", "Active": false, "TxBytes": 1, "RxBytes": 1]
            return ["status": [laptop, moved]]
        }
        // S6: from the device's side, what it received is the download.
        for (mac, mbps) in [(T.phone, 40.0), (T.visitor, 2)] {
            on("Devices.Device.\(mac):getEventLog") { _ in
                let samples = T.sampleTimes(now: clock.seconds, interval: 15, count: 100).map { time -> JSONValue in
                    [
                        "RxBytes": T.bytes(time, mbps: mbps), "TxBytes": T.bytes(time, mbps: mbps / 10),
                        "SignalStrength": -55, "Timestamp": T.timestamp(time),
                    ]
                }
                return ["status": .array(samples)]
            }
        }
        // S14 and S5: ETH3 has one device, ETH4 three; the others have no link.
        for port in 0...4 {
            let macs: [JSONValue] =
                switch port {
                case 3: [["Key": "aa:bb:cc:dd:ee:10", "Type": "ethernet"]]
                case 4: ["AA:BB:CC:DD:EE:11", "AA:BB:CC:DD:EE:12", "AA:BB:CC:DD:EE:13"].map { ["Key": .string($0)] }
                default: []
                }
            let up = !macs.isEmpty
            answer(
                "Devices.Device.ETH\(port):get",
                status: [
                    "Key": .string("ETH\(port)"), "NetDevState": up ? "up" : "down", "CurrentBitRate": up ? 1000 : 0,
                    "CurrentDuplexMode": up ? "Full" : "", "LLinks": .array(macs),
                ])
            let mbps = port == 3 ? 20.0 : 5
            on("Devices.Device.ETH\(port):getEventLog") { _ in
                guard up else { return ["status": []] }
                let samples = T.sampleTimes(now: clock.seconds, interval: 15, count: 72).map { time -> JSONValue in
                    [
                        "RxBytes": T.bytes(time, mbps: mbps / 10), "TxBytes": T.bytes(time, mbps: mbps),
                        "Timestamp": T.timestamp(time),
                    ]
                }
                return ["status": .array(samples)]
            }
        }
        answer("Temperature/Sensor:get", status: ["cpu": ["Enable": true, "Status": "Enabled", "Value": 54]])
        for radio in [0, 1] {
            answer("NeMo/Intf/wifi\(radio)_bcm:get", status: ["Channel": 36, "ChannelLoad": 20, "Noise": -90])
        }
        answer("NeMo/Intf/veip0:get", status: ["Enable": true, "SignalRxPower": -17_471, "PonMode": "XGS-PON"])
    }

    /// S2: 100 Mbit/s down and 10 up.
    func answerInternetCounters(clock: TestClock) {
        on("NeMo/Intf/veip0:getNetDevStats") { _ in
            [
                "status": [
                    "RxBytes": EngineTests.bytes(clock.seconds, mbps: 100),
                    "TxBytes": EngineTests.bytes(clock.seconds, mbps: 10),
                ]
            ]
        }
    }
}
