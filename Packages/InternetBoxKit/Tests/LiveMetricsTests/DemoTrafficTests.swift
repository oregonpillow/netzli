import Foundation
import InternetBoxKit
import Synchronization
import Testing

@testable import DemoRouter
@testable import LiveMetrics

/// The demo's simulation (02 › Demo, 07 › P2.9): one set of devices behind every source, so that Live's figures add
/// up.
@Suite("Demo traffic")
struct DemoTrafficTests {
    /// A moment in whole seconds, as the router's clock and histories are.
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let phone = DemoHousehold.thisDevice
    static let visitor = "02:00:00:00:00:0F"

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar
    }()

    /// The demo at a moment that doesn't move.
    static func demo(at seconds: Double) throws -> DemoRouter {
        try DemoRouter.household(now: start, calendar: calendar, clock: { start.addingTimeInterval(seconds) })
    }

    @Test("Each device's counters grow by its speed, and never go down")
    func counters() {
        let traffic = DemoTraffic.household(start: Self.start, blocked: [])
        for device in traffic.devices {
            for rate in [device.down, device.up] {
                #expect(rate.bits(at: 0) == 0)
                var previous = -Double.infinity
                for t in stride(from: -1_800.0, through: 1_800, by: 0.7) {
                    let bits = rate.bits(at: t)
                    #expect(bits >= previous, "\(device.mac) at \(t)")
                    previous = bits
                    let step = 0.001
                    guard rate.rate(at: t) == rate.rate(at: t + step) else { continue }
                    let speed = (rate.bits(at: t + step) - bits) / step
                    #expect(abs(speed - rate.rate(at: t + step / 2)) <= 1 + speed * 1e-4, "\(device.mac) at \(t)")
                }
            }
            // Half an hour back, as far as the router's histories go, the counters are still positive.
            let then = traffic.bytes(of: device, at: Self.start.addingTimeInterval(-1_800))
            #expect(then.down > 0 && then.up > 0, "\(device.mac)")
        }
    }

    @Test("The internet's counters are the sum of the access points' and the ports'")
    func sums() async throws {
        let now = Self.start.addingTimeInterval(123.4)
        let demo = try Self.demo(at: 123.4)
        let box = InternetBox(connection: demo)
        func counters(_ name: String, _ source: CounterSource) async throws -> Counters {
            try #require(source.counters(NetDevStats(json: try await box.sysbus.netDevStats(interface: name).body)))
        }
        let internet = try await counters("veip0", .internet)
        #expect(try await counters("bridge", .bridge) == internet)
        var sum = Counters(down: 0, up: 0)
        for name in ["wl0", "wl1", "wlguest2"] {
            let counters = try await counters(name, .accessPoint)
            sum = Counters(down: sum.down + counters.down, up: sum.up + counters.up)
        }
        // A port has no counters now, only its history: the simulation's.
        let traffic = try #require(demo.traffic)
        for port in ["ETH3", "ETH4"] {
            let bytes = traffic.bytes(in: port, at: now)
            sum = Counters(down: sum.down + bytes.down, up: sum.up + bytes.up)
        }
        #expect(sum == internet)
        #expect(internet.down > internet.up)
    }

    @Test("A Wi-Fi device's history and its access point's counters count the same traffic, from opposite sides")
    func directions() async throws {
        let log = EventLogSample.list(
            in: try await InternetBox(connection: try Self.demo(at: 600)).events.log(mac: Self.phone).body)
        #expect(log.count == 100)
        let newest = try #require(log.last)
        #expect(newest.timestamp <= Self.start.addingTimeInterval(599))
        #expect(newest.timestamp > Self.start.addingTimeInterval(600 - 17))
        #expect(log.map(\.timestamp) == log.map(\.timestamp).sorted())

        // The access point's counters at the moment of the newest sample.
        let demo = try DemoRouter.household(now: Self.start, calendar: Self.calendar, clock: { newest.timestamp })
        let stations = StationStats.list(in: try await InternetBox(connection: demo).wifi.stationStats(id: 0).body)
        let station = try #require(stations.first { $0.mac == Self.phone })
        #expect(station.signalDBm == newest.signalDBm)
        let traffic = try #require(demo.traffic)
        let device = try #require(traffic.device(Self.phone))
        let before = traffic.bytes(of: device, at: traffic.connectedAt(device))
        let fromLog = CounterSource.deviceLog.counters(newest)
        let fromStation = try #require(CounterSource.station.counters(station))
        #expect(fromLog.down - before.down == fromStation.down)
        #expect(fromLog.up - before.up == fromStation.up)
    }

    @Test("Each main access point lists its devices, and wired and guest devices have no history")
    func stations() async throws {
        let box = InternetBox(connection: try Self.demo(at: 60))
        let wl0 = StationStats.list(in: try await box.wifi.stationStats(id: 0).body)
        let wl1 = StationStats.list(in: try await box.wifi.stationStats(id: 1).body)
        #expect(wl0.map(\.mac) == [Self.phone, "02:00:00:00:00:0C"])
        #expect(Set(wl1.map(\.mac)) == ["02:00:00:00:00:02", "02:00:00:00:00:06", "02:00:00:00:00:16"])
        #expect((wl0 + wl1).allSatisfy { $0.isActive && $0.downlinkRateKbps != nil && $0.standard != nil })
        let tv = EventLogSample.list(in: try await box.events.log(mac: "02:00:00:00:00:04").body)
        #expect(tv.isEmpty)
        // 08 › H11.
        #expect(EventLogSample.list(in: try await box.events.log(mac: Self.visitor).body).isEmpty)
        let port = EventLogSample.list(in: try await box.events.log(mac: "ETH4").body)
        #expect(port.count == 72)
        #expect(EventLogSample.list(in: try await box.events.log(mac: "ETH0").body).isEmpty)
    }

    @Test("The router's clock is the demo's")
    func clock() async throws {
        let body = try await InternetBox(connection: try Self.demo(at: 42.7)).sysbus.time().body
        #expect(RouterClock.date(in: body) == Self.start.addingTimeInterval(42))
    }

    @Test("An event channel sends the router's health every 5 s, and its processor every 126 s")
    func events() async throws {
        let time = Mutex(0.0)
        let demo = try DemoRouter.household(
            now: Self.start, calendar: Self.calendar,
            clock: { Self.start.addingTimeInterval(time.withLock { $0 }) },
            sleep: { duration in
                let components = duration.components
                time.withLock { $0 += Double(components.seconds) + Double(components.attoseconds) / 1e18 }
            })
        let events = InternetBox(connection: demo).events
        let opened = EventBatch(answer: try await events.openChannel(events: LiveEngine.healthEvents))
        let id = try #require(opened.channelID)
        #expect(id > 96)

        var loads: [Double] = []
        var cpu: [Date] = []
        while time.withLock({ $0 }) < 300 {
            let batch = EventBatch(answer: try await events.poll(id: id))
            for event in batch.events {
                if let load = event.systemInfo?.load1 { loads.append(load) }
                if let date = event.cpu?.all?.timestamp { cpu.append(date) }
                #expect(event.cpu?.cores.count ?? 4 == 4)
            }
        }
        #expect((59...61).contains(loads.count))
        #expect(loads.allSatisfy { (1.8...2.6).contains($0) })
        #expect(cpu.count == 2)
        #expect(zip(cpu, cpu.dropFirst()).allSatisfy { $1.timeIntervalSince($0) == 126 })

        await #expect(throws: RouterError.self) { try await events.poll(id: id + 1) }
    }

    @Test("A new channel starts with the router's health of the last 20 minutes that wasn't sent yet, since it started")
    func healthBacklog() async throws {
        let time = Mutex(0.0)
        let demo = try DemoRouter.household(
            now: Self.start, calendar: Self.calendar, clock: { Self.start.addingTimeInterval(time.withLock { $0 }) })
        let box = InternetBox(connection: demo)
        func open() async throws -> (loads: [Date], cpu: [Date]) {
            let events = EventBatch(answer: try await box.events.openChannel(events: LiveEngine.healthEvents)).events
            return (events.compactMap(\.systemInfo?.timestamp), events.compactMap { $0.cpu?.all?.timestamp })
        }
        let first = try await open()
        #expect(first.loads.count == 240)
        #expect((9...10).contains(first.cpu.count))
        #expect(first.loads.first == Self.start.addingTimeInterval(-1195) && first.loads.last == Self.start)
        #expect(zip(first.loads, first.loads.dropFirst()).allSatisfy { $1.timeIntervalSince($0) == 5 })

        // A minute later, only that minute's.
        time.withLock { $0 = 60 }
        let again = try await open()
        #expect(again.loads.first == Self.start.addingTimeInterval(5) && again.loads.count == 12)

        // After a restart, from when the router started again, 30 s later.
        try await box.nmc.reboot()
        time.withLock { $0 = 100 }
        #expect(try await open().loads == [95, 100].map { Self.start.addingTimeInterval($0) })
    }

    @Test("Live's figures on the demo add up")
    func live() async throws {
        let clock = TestClock()
        let demo = try DemoRouter.household(
            now: Self.start, calendar: Self.calendar, clock: { Self.start.addingTimeInterval(clock.seconds) },
            sleep: { try await clock.sleep(for: $0) })
        let box = InternetBox(connection: demo)
        let capabilities = try await Capabilities.probe(box)
        let engine = LiveEngine(
            box: box, capabilities: capabilities, clock: clock, now: { Self.start.addingTimeInterval(clock.seconds) })
        let stream = await engine.subscribe([
            .internet, .networks, .wifiDevices, .ports, .health,
            .device(mac: Self.phone, connection: .wifi(band: .fiveGHz, guest: false)),
            .device(mac: Self.visitor, connection: .wifi(band: .twoPointFourGHz, guest: true)),
        ])
        let listener = Task { for await _ in stream {} }
        // Internet, networks, guest networks, Wi-Fi devices, ports, ETH3's and ETH4's history, temperatures, and the
        // event poll.
        #expect(await eventually { clock.sleeping == 9 }, "\(clock.sleeping) sleeping")
        for _ in 0..<10 {
            clock.advance(by: .seconds(2))
            #expect(await eventually { clock.sleeping == 9 }, "\(clock.sleeping) sleeping")
        }
        let now = Self.start.addingTimeInterval(clock.seconds)
        let snapshot = await engine.snapshot
        #expect(snapshot.failure == nil)
        #expect(snapshot.unavailable.isEmpty)

        #expect(snapshot.internet.runs.map(\.isHistory) == [true, false])
        #expect(snapshot.internet.runs.first?.points.count == 100)
        let breakdown = snapshot.breakdown(now: now)
        #expect(breakdown.map(\.part) == [.wired, .wifi(.twoPointFourGHz), .wifi(.fiveGHz), .guest])
        #expect(breakdown.allSatisfy { $0.speed != nil })
        // The 5 GHz network's speed is its devices' speeds together: one simulation behind both.
        let fiveGHz = try #require(breakdown.first { $0.part == .wifi(.fiveGHz) }?.speed)
        let devices = snapshot.stations.values.filter { $0.accessPoint == "wl0" }
            .compactMap { $0.traffic.currentSpeed(now: now) }
        #expect(devices.count == 2)
        #expect(abs(devices.reduce(0) { $0 + $1.down } - fiveGHz.down) < 1)
        #expect(abs(devices.reduce(0) { $0 + $1.up } - fiveGHz.up) < 1)
        // The TV streams behind ETH4.
        #expect(snapshot.topUsers(now: now).first?.user == .port("ETH4"))

        let phone = try #require(snapshot.device(Self.phone))
        #expect(phone.traffic.runs.map(\.isHistory) == [true, false])
        #expect(phone.signal.points.count > 100)
        // Like the Internet Box 4, the demo keeps no log for a device on the guest Wi-Fi (08 › H11), but its access
        // point lists it (S7): the visitor's speed is its own, and alone there, the guest Wi-Fi's.
        let visitorTraffic = try #require(snapshot.device(Self.visitor)?.traffic)
        #expect(visitorTraffic.runs.map(\.isHistory) == [false])
        let list = try await box.devices.summary()
        let visitor = try #require(snapshot.speeds(of: list, now: now)[Self.visitor])
        #expect(visitor.down > visitor.up && visitor.up > 0)
        let guestWiFi = try #require(snapshot.guestSpeed(now: now))
        #expect(abs(visitor.down - guestWiFi.down) < 1 && abs(visitor.up - guestWiFi.up) < 1)
        #expect(snapshot.station(Self.visitor).map(snapshot.isOnGuestWiFi) == true)
        #expect(snapshot.topUsers(now: now).contains { $0.user == .wifi(mac: Self.visitor) })
        #expect(snapshot.load.points.count >= 4)
        #expect(snapshot.temperatures?.isEmpty == false)

        await engine.stop()
        listener.cancel()
    }
}
