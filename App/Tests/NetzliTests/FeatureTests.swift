import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// Home's alerts (01 › Home, *Alerts*).
@Suite("Home alerts")
struct HomeAlertTests {
    static let now = TestDates.tuesday(at: 12)
    static let devices = [
        DeviceSummary.sample("02:00:00:00:00:02", name: "Nintendo Switch"),
        DeviceSummary.sample("02:00:00:00:00:06", name: "Lena's iPad"),
    ]

    static var everything: HomeAlert.Facts {
        var facts = HomeAlert.Facts()
        facts.conflicts = [IPConflict(address: "192.168.0.20", devices: ["02:00:00:00:00:06", "02:00:00:00:00:99"])]
        facts.uptime = 3600
        facts.bootHistory = [
            BootRecord(number: 32, json: ["ShutdownReason": "WebUI"]),
            BootRecord(number: 33, json: ["BootReason": "NMC"]),
        ]
        facts.wifiOffUntil = .some(now.addingTimeInterval(3600))
        facts.devices = devices
        facts.blocked = ["02:00:00:00:00:02", "02:00:00:00:00:77"]
        facts.fibre = FibreLine(json: ["SignalRxPower": -28_000])
        return facts
    }

    @Test("Most important first: conflicts, a restart, Wi-Fi off, blocked devices, a weak fibre signal")
    func order() throws {
        let alerts = HomeAlert.list(Self.everything, now: Self.now)
        #expect(
            alerts.map(\.kind) == [.conflict(address: "192.168.0.20"), .restarted, .wifiOff, .blocked, .weakFibre])

        let conflict = alerts[0]
        #expect(conflict.title == "Devices use the same IP address")
        #expect(conflict.detail?.contains("Lena's iPad") == true, "devices by their names")
        #expect(conflict.detail?.contains("02:00:00:00:00:99") == true, "unknown devices by their MAC addresses")
        #expect(conflict.detail?.hasSuffix("use 192.168.0.20.") == true)
        #expect(alerts[1].detail == "Restarted from WebUI")
        #expect(alerts[2].title.hasPrefix("Wi-Fi is off until "))
        #expect(alerts[3].title == "1 device blocked now", "a blocked device that isn't in the list doesn't count")
        #expect(alerts[3].detail == "Nintendo Switch")
        #expect(alerts[4].detail?.contains("-28.0 dBm") == true)
    }

    @Test("Nothing to say: no alerts")
    func none() {
        var facts = HomeAlert.Facts()
        facts.uptime = HomeAlert.restartShownFor
        facts.devices = Self.devices
        facts.fibre = FibreLine(json: ["SignalRxPower": -17_500])
        #expect(HomeAlert.list(facts, now: Self.now).isEmpty)
    }

    @Test("Conflicts only while the router looks for them; a missing setting counts as on")
    func conflictDetection() {
        var facts = HomeAlert.Facts()
        facts.conflicts = [IPConflict(address: "192.168.0.20", devices: [])]
        #expect(HomeAlert.list(facts, now: Self.now).first?.detail == "192.168.0.20")
        facts.conflictDetection = false
        #expect(HomeAlert.list(facts, now: Self.now).isEmpty)
    }

    @Test("Wi-Fi off by its schedule, without a known end")
    func wifiOff() {
        var facts = HomeAlert.Facts()
        facts.wifiOffUntil = .some(nil)
        #expect(HomeAlert.list(facts, now: Self.now).map(\.title) == ["Wi-Fi is off"])
    }
}

/// The app's words for schedules (01 › Devices, *Internet blocking*).
@Suite("Words")
struct WordsTests {
    static let calendar = TestDates.calendar

    /// Blocked every night from 21:00 to 07:00, split at Sunday midnight as the router keeps it.
    static func nightly(value: String?, override: String? = nil, temporary: Bool = false) -> Schedule {
        var periods = (0..<6).map { day in
            Schedule.Period(begin: day * WeekTime.day + 21 * 3600, end: day * WeekTime.day + 31 * 3600)
        }
        periods.append(Schedule.Period(begin: 6 * WeekTime.day + 21 * 3600, end: WeekTime.week))
        periods.append(Schedule.Period(begin: 0, end: 7 * 3600))
        return Schedule(
            id: "02:00:00:00:00:06", isEnabled: true, periods: periods, value: value, overrideState: override,
            temporaryOverride: temporary)
    }

    @Test("Blocked or allowed now, and until when")
    func scheduleNow() {
        let night = TestDates.tuesday(at: 23)
        let morning = Self.calendar.date(byAdding: .hour, value: 8, to: night)!
        #expect(
            Words.scheduleNow(Self.nightly(value: "Disable"), now: night, calendar: Self.calendar)
                == "Blocked now, until \(Words.dayAndTime(morning, now: night, calendar: Self.calendar))")

        let noon = TestDates.tuesday(at: 12)
        let evening = TestDates.tuesday(at: 21)
        let allowed = Words.scheduleNow(Self.nightly(value: "Enable"), now: noon, calendar: Self.calendar)
        #expect(allowed == "Allowed now, until \(Words.dayAndTime(evening, now: noon, calendar: Self.calendar))")
        #expect(!allowed.contains("Tue"), "today: only the time")
    }

    @Test("A schedule that never changes, or is off")
    func never() {
        let allWeek = Schedule(
            id: "02:00:00:00:00:02", isEnabled: true, periods: [Schedule.Period(begin: 0, end: WeekTime.week)],
            value: "Disable")
        #expect(Words.scheduleNow(allWeek, now: TestDates.tuesday(at: 12), calendar: Self.calendar) == "Blocked now")
        let off = Schedule(id: "02:00:00:00:00:02", isEnabled: false, periods: [], value: "Unsynchronized")
        #expect(Words.scheduleNow(off, now: TestDates.tuesday(at: 12), calendar: Self.calendar) == "Allowed now")
    }

    @Test("When a schedule blocks, on its own: its times, with a capital, or Always for all week")
    func blockedTimes() {
        let nightly = Self.nightly(value: nil).summary
        let words = Words.schedule(nightly, calendar: Self.calendar)
        #expect(words.hasPrefix("every night, "))
        #expect(Words.blockedTimes(nightly, calendar: Self.calendar) == "E" + words.dropFirst())
        let schoolNights = Schedule(id: nil, isEnabled: true, periods: WeekGrid(.schoolNights).periods).summary
        let school = Words.blockedTimes(schoolNights, calendar: Self.calendar)
        #expect(school.hasPrefix("Sun–Thu, ") && school == Words.schedule(schoolNights, calendar: Self.calendar))
        #expect(Words.blockedTimes(.allWeek) == "Always")
        #expect(Words.blockedTimes(.nothing) == "Never")
    }

    @Test("Overrides say until when they last")
    func overrides() {
        let now = TestDates.tuesday(at: 12)
        let cases: [(Schedule, String)] = [
            (Self.nightly(value: "Enable", override: "Enable"), "Allowed until you choose Follow the schedule"),
            (Self.nightly(value: "Disable", override: "Disable"), "Blocked until you choose Follow the schedule"),
            (Self.nightly(value: "Enable", temporary: true), "Allowed until the schedule next blocks"),
            (Self.nightly(value: "Disable", temporary: true), "Blocked until the schedule next allows"),
        ]
        for (schedule, words) in cases {
            #expect(Words.scheduleNow(schedule, now: now, calendar: Self.calendar) == words)
        }
    }

    @Test("Units: decimal amounts, rates in Mbit/s or Gbit/s")
    func units() {
        #expect(Words.bitRate(kbps: 940_000) == "940 Mbit/s")
        #expect(Words.bitRate(kbps: 10_000_000) == "10 Gbit/s")
        #expect(Words.bytes(1_240_000_000) == "1.24 GB")
    }
}

/// More › Internet blocking (01): devices with a schedule or a daily time limit, in *On* and *Off*.
@Suite("Internet blocking")
struct BlockingTests {
    static func limit(_ mac: String, minutes: Int, isOn: Bool = true, left: Int? = nil) -> DeviceTimeLimit {
        let days = Weekday.allCases.map { ($0.routerKey, JSONValue.int(Int64(minutes))) }
        return DeviceTimeLimit(
            limit: TimeLimit(json: [
                "enable": .bool(isOn), "subject": .string("MAC:\(mac)"),
                "allowedTime": .object(Dictionary(uniqueKeysWithValues: days)),
            ]),
            use: left.map { left in
                TimeLimitUse(json: [
                    "enable": .bool(isOn), "consumed": .int(Int64(minutes - left)), "left": .int(Int64(left)),
                ])
            })
    }

    static let allWeek = [Schedule.Period(begin: 0, end: WeekTime.week)]
    static let nights = WeekGrid(.everyNight).periods

    @Test("Devices with blocked times or a limit below a day, by name")
    func list() {
        let blocking = Schedule(
            id: "02:00:00:00:00:0a", isEnabled: true, periods: [Schedule.Period(begin: 0, end: 3600)])
        let empty = Schedule(id: "02:00:00:00:00:0B", isEnabled: true, periods: [])
        let devices = [
            DeviceSummary.sample("02:00:00:00:00:0A", name: "Zoe's phone"),
            DeviceSummary.sample("02:00:00:00:00:0C", name: "anna's laptop"),
        ]
        let limits = [
            "02:00:00:00:00:0C": Self.limit("02:00:00:00:00:0C", minutes: 60),
            "02:00:00:00:00:0D": Self.limit("02:00:00:00:00:0D", minutes: 120),
            "02:00:00:00:00:0E": Self.limit("02:00:00:00:00:0E", minutes: TimeLimit.wholeDay),
        ]
        let list = DeviceBlocking.list(devices: devices, schedules: [blocking, empty], limits: limits)
        #expect(list.map(\.mac) == ["02:00:00:00:00:0D", "02:00:00:00:00:0C", "02:00:00:00:00:0A"])
        #expect(list.map(\.name) == ["02:00:00:00:00:0D", "anna's laptop", "Zoe's phone"])
        #expect(list[2].schedule == blocking, "MAC addresses in any case")
        #expect(list[1].limit?.limit?.hasLimit == true)
    }

    @Test("Block internet counts only while it's on, other schedules also when they're off")
    func blockInternetOff() {
        let unblocked = Schedule(id: "02:00:00:00:00:0A", isEnabled: false, periods: Self.allWeek)
        let blocked = Schedule(id: "02:00:00:00:00:0B", isEnabled: true, periods: Self.allWeek)
        let paused = Schedule(
            id: "02:00:00:00:00:0C", isEnabled: false, periods: [Schedule.Period(begin: 0, end: 3600)])
        let limited = Schedule(id: "02:00:00:00:00:0D", isEnabled: false, periods: Self.allWeek)
        let limits = ["02:00:00:00:00:0D": Self.limit("02:00:00:00:00:0D", minutes: 60)]
        let list = DeviceBlocking.list(
            devices: [], schedules: [unblocked, blocked, paused, limited], limits: limits)
        #expect(list.map(\.mac) == ["02:00:00:00:00:0B", "02:00:00:00:00:0C", "02:00:00:00:00:0D"])
        #expect(list[2].schedule == nil, "its time limit only")
    }

    @Test("On while its schedule or its time limit is on; blocked now by its schedule or a used-up time limit")
    func onAndBlocked() {
        let mac = "02:00:00:00:00:0A"
        let blocking = Schedule(id: mac, isEnabled: true, periods: Self.nights, value: "Disable")
        let allowing = Schedule(id: mac, isEnabled: true, periods: Self.nights, value: "Enable")
        let off = Schedule(id: mac, isEnabled: false, periods: Self.nights, value: "Enable")
        let cases: [(DeviceBlocking, isOn: Bool, isBlocked: Bool)] = [
            (DeviceBlocking(mac: mac, schedule: blocking), true, true),
            (DeviceBlocking(mac: mac, schedule: allowing), true, false),
            (DeviceBlocking(mac: mac, schedule: off), false, false),
            (DeviceBlocking(mac: mac, schedule: off, limit: Self.limit(mac, minutes: 60, left: 0)), true, true),
            (DeviceBlocking(mac: mac, limit: Self.limit(mac, minutes: 60, left: 15)), true, false),
            (DeviceBlocking(mac: mac, schedule: off, limit: Self.limit(mac, minutes: 60, isOn: false)), false, false),
        ]
        for (blocking, isOn, isBlocked) in cases {
            #expect(blocking.isOn == isOn)
            #expect(blocking.isBlockedNow == isBlocked)
        }
    }

    @Test("A row says when it blocks, an override and the time limit: in On what's on, in Off what's kept")
    func lines() {
        let mac = "02:00:00:00:00:0A"
        let always = Schedule(id: mac, isEnabled: true, periods: Self.allWeek, value: "Disable")
        #expect(DeviceBlocking(mac: mac, schedule: always).lines == ["Always"])
        let allowed = Schedule(
            id: mac, isEnabled: true, periods: Self.allWeek, value: "Enable", overrideState: "Enable")
        #expect(
            DeviceBlocking(mac: mac, schedule: allowed).lines == [
                "Always", "Allowed until you choose Follow the schedule",
            ])

        let nights = Schedule(id: mac, isEnabled: true, periods: Self.nights, value: "Enable")
        let times = Words.blockedTimes(nights.summary)
        #expect(times.hasPrefix("Every night"))
        let hour = Self.limit(mac, minutes: 60, left: 15)
        let limitWords = "Time limit: \(Words.timeLimit(.everyDay(minutes: 60)))"
        let use = Words.timeUse(hour.use!)!
        #expect(DeviceBlocking(mac: mac, schedule: nights, limit: hour).lines == [times, limitWords, use])

        var limitOff = hour
        limitOff.limit?.isEnabled = false
        #expect(DeviceBlocking(mac: mac, schedule: nights, limit: limitOff).lines == [times], "On: what's on")
        var scheduleOff = nights
        scheduleOff.isEnabled = false
        #expect(DeviceBlocking(mac: mac, schedule: scheduleOff, limit: hour).lines == [limitWords, use])
        #expect(
            DeviceBlocking(mac: mac, schedule: scheduleOff, limit: limitOff).lines == [times, limitWords],
            "Off: what's kept, without today's use")
    }

    @Test("The device screen's footer: what Block internet blocks, and that it turns a time limit on and off")
    @MainActor
    func footer() {
        let hour = Self.limit("02:00:00:00:00:0A", minutes: 60).limit
        let none = Self.limit("02:00:00:00:00:0A", minutes: TimeLimit.wholeDay).limit
        let always = "Blocks this device's internet until you turn this off."
        let times = "Blocks this device's internet at the schedule's times."
        let limit = " It also turns the daily time limit on and off."
        #expect(BlockingSection.footer(ownSchedule: false, timeLimit: nil) == always)
        #expect(BlockingSection.footer(ownSchedule: false, timeLimit: none) == always, "1440 minutes is no limit")
        #expect(BlockingSection.footer(ownSchedule: false, timeLimit: hour) == always + limit)
        #expect(BlockingSection.footer(ownSchedule: true, timeLimit: nil) == times)
        #expect(BlockingSection.footer(ownSchedule: true, timeLimit: hour) == times + limit)
    }
}

/// Onboarding's last step (01 › Onboarding).
@MainActor
@Suite("Onboarding")
struct OnboardingTests {
    @Test("A new router is named after its model, or Home when it doesn't say")
    func suggestedName() {
        func found(_ model: JSONValue?) -> FoundRouter {
            var json: [String: JSONValue] = ["SerialNumber": "SN1"]
            json["ModelName"] = model
            return FoundRouter(address: .standard, info: DeviceInfo(json: .object(json)))
        }
        #expect(OnboardingModel.suggestedName(for: found("IB5-P-00")) == "Internet-Box 5 Pro")
        #expect(OnboardingModel.suggestedName(for: found("IB4-00")) == "Internet-Box 4")
        #expect(OnboardingModel.suggestedName(for: found(nil)) == RouterProfile.defaultName)
        #expect(OnboardingModel.suggestedName(for: nil) == RouterProfile.defaultName)
    }
}
