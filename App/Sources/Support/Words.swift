import Foundation
import InternetBoxKit

/// The app's words for what the router says (AGENTS › *Writing for users*): units, signal words, times, schedules and
/// time limits.
enum Words {
    // MARK: - Signal and units

    /// "Excellent", "Good", "Fair" or "Weak" (08 › Q5).
    static func signal(_ quality: SignalQuality) -> String {
        switch quality {
        case .excellent: String(localized: "Excellent")
        case .good: String(localized: "Good")
        case .fair: String(localized: "Fair")
        case .weak: String(localized: "Weak")
        }
    }

    /// The fibre's received power in a word (08 › Q4).
    static func fibre(_ signal: FibreSignal) -> String {
        switch signal {
        case .tooStrong: String(localized: "Too strong")
        case .good: String(localized: "Good")
        case .fair: String(localized: "Fair")
        case .weak: String(localized: "Weak")
        }
    }

    /// "2.4 GHz", "5 GHz" or "6 GHz".
    static func band(_ band: WiFiBand) -> String {
        switch band {
        case .twoPointFourGHz: String(localized: "2.4 GHz")
        case .fiveGHz: String(localized: "5 GHz")
        case .sixGHz: String(localized: "6 GHz")
        }
    }

    /// "Wi-Fi 6" for "ax"; the standard's name for older ones, e.g. "802.11g".
    static func wifiStandard(_ device: DeviceSummary) -> String? {
        if let generation = device.wifiGeneration { return String(localized: "Wi-Fi \(generation)") }
        return device.wifiStandard.map { "802.11\($0)" }
    }

    /// Amounts in MB or GB, decimal.
    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .decimal))
    }

    /// A rate in Mbit/s or Gbit/s, from kbit/s.
    static func bitRate(kbps: Int64) -> String {
        let value = Double(kbps)
        let style = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))
        if value >= 1_000_000 { return String(localized: "\((value / 1_000_000).formatted(style)) Gbit/s") }
        return String(localized: "\((value / 1000).formatted(style)) Mbit/s")
    }

    /// e.g. "-17.5 dBm".
    static func dBm(_ value: Double) -> String {
        String(localized: "\(value.formatted(.number.precision(.fractionLength(1)))) dBm")
    }

    static func dBm(_ value: Int64) -> String {
        String(localized: "\(value) dBm")
    }

    static func celsius(_ value: Double) -> String {
        Measurement(value: value, unit: UnitTemperature.celsius)
            .formatted(
                .measurement(
                    width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }

    // MARK: - Times

    /// A length of time in its largest unit, e.g. "3 days" or "20 minutes".
    static func duration(_ seconds: TimeInterval, width: Duration.UnitsFormatStyle.UnitWidth = .wide) -> String {
        Duration.seconds(max(0, seconds))
            .formatted(.units(allowed: [.days, .hours, .minutes], width: width, maximumUnitCount: 1))
    }

    /// Minutes as hours and minutes, e.g. "2 hr" or "1 hr, 30 min".
    static func minutes(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    /// e.g. "2 days ago".
    static func ago(_ date: Date, now: Date = .now) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }

    /// A text with `^[…](inflect: true)` in it, inflected, e.g. "1 device" or "3 devices".
    static func inflected(_ text: String.LocalizationValue) -> String {
        String(AttributedString(localized: text).characters)
    }

    static func onOff(_ on: Bool) -> String {
        on ? String(localized: "On") : String(localized: "Off")
    }

    /// A time of day, e.g. "21:00", from minutes after midnight; 1440 is midnight.
    static func time(minutes: Int, calendar: Calendar = .current) -> String {
        var parts = DateComponents()
        parts.year = 2001
        parts.month = 1
        parts.day = 1
        parts.hour = (minutes / 60) % 24
        parts.minute = minutes % 60
        let date = calendar.date(from: parts) ?? .now
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar))
    }

    /// "Mon" for Monday, in the user's language.
    static func day(_ day: Weekday, calendar: Calendar = .current) -> String {
        calendar.shortWeekdaySymbols[day.calendarWeekday - 1]
    }

    /// "Tue 14:02", or "14:02" today; within 6 days before or after `now`, else with the date.
    static func dayAndTime(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        if abs(now.timeIntervalSince(date)) < 6 * 86_400 {
            return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: - Devices

    /// How a device is connected, for its row: "Wi-Fi 5 GHz · Excellent signal", "Ethernet · ETH3", "Guest Wi-Fi",
    /// or "Offline · seen 2 days ago".
    static func connection(of device: DeviceSummary, now: Date = .now) -> String {
        guard device.isConnected else {
            guard let seen = device.lastConnectionDate else { return String(localized: "Offline") }
            return String(localized: "Offline · seen \(ago(seen, now: now))")
        }
        switch device.connection {
        case .ethernet(let port):
            return String(localized: "Ethernet · \(port)")
        case .wifi(_, guest: true):
            return String(localized: "Guest Wi-Fi")
        case .wifi(let band, guest: false):
            let network = band.map { String(localized: "Wi-Fi \(Words.band($0))") } ?? String(localized: "Wi-Fi")
            guard let quality = device.signalQuality else { return network }
            return String(localized: "\(network) · \(signal(quality)) signal")
        case .other(let interface):
            return interface
        case nil:
            return String(localized: "Connected")
        }
    }

    /// The network a device is on, e.g. "Wi-Fi 5 GHz", "the guest Wi-Fi" or "ETH3".
    static func link(of device: DeviceSummary) -> String? {
        switch device.connection {
        case .ethernet(let port): return String(localized: "Ethernet (\(port))")
        case .wifi(let band, let guest):
            let name = guest ? String(localized: "Guest Wi-Fi") : String(localized: "Wi-Fi")
            return band.map { "\(name) \(Words.band($0))" } ?? name
        case .other(let interface): return interface
        case nil: return nil
        }
    }

    // MARK: - Schedules and time limits

    /// A schedule's blocked times: "Sun–Thu, 21:00–07:00", "every night, 21:00–07:00" or "all week".
    static func schedule(_ summary: ScheduleSummary, calendar: Calendar = .current) -> String {
        switch summary {
        case .nothing:
            return String(localized: "never")
        case .allWeek:
            return String(localized: "all week")
        case .parts(let parts):
            return parts.map { part(of: $0, calendar: calendar) }.formatted(.list(type: .and, width: .short))
        }
    }

    static func part(of part: ScheduleSummary.Part, calendar: Calendar) -> String {
        let start = time(minutes: part.start, calendar: calendar)
        let end = time(minutes: part.end, calendar: calendar)
        if let endDay = part.endDay, let first = part.days.first {
            return "\(day(first, calendar: calendar)) \(start) – \(day(endDay, calendar: calendar)) \(end)"
        }
        let days: String
        if part.days.count == 7 {
            days = part.endsNextDay ? String(localized: "every night") : String(localized: "every day")
        } else {
            days = Weekday.runs(of: Set(part.days)).map { run in
                run.count == 1
                    ? day(run.first, calendar: calendar)
                    : "\(day(run.first, calendar: calendar))–\(day(run.last, calendar: calendar))"
            }.formatted(.list(type: .and, width: .narrow))
        }
        return "\(days), \(start)–\(end)"
    }

    /// "2 hr on weekdays, 4 hr at weekends", "1 hr every day" or "No time limit".
    static func timeLimit(_ summary: TimeLimitSummary) -> String {
        switch summary {
        case .noLimit:
            return String(localized: "No time limit")
        case .everyDay(let limit):
            return String(localized: "\(minutes(limit)) every day")
        case .weekdaysAndWeekend(let weekdays, let weekend):
            return String(localized: "\(minutes(weekdays)) on weekdays, \(minutes(weekend)) at weekends")
        case .perDay(let days):
            return zip(Weekday.allCases, days).map { "\(day($0)) \(minutes($1))" }
                .formatted(.list(type: .and, width: .narrow))
        }
    }

    /// Today's use: "45 min used, 1 hr, 15 min left" or "Used up today".
    static func timeUse(_ use: TimeLimitUse) -> String? {
        if use.isUsedUp { return String(localized: "Used up today") }
        guard let consumed = use.consumedMinutes else { return nil }
        guard let left = use.leftMinutes else { return String(localized: "\(minutes(consumed)) used today") }
        return String(localized: "\(minutes(consumed)) used today, \(minutes(left)) left")
    }

    // MARK: - The router

    /// Why the router started: "After a power cut", "Restarted from WebUI", …
    static func cause(_ cause: BootRecord.Cause) -> String? {
        switch cause {
        case .powerCut: String(localized: "After a power cut")
        case .restart(let by?): String(localized: "Restarted from \(by)")
        case .restart(nil): String(localized: "Restarted")
        case .firmwareUpdate: String(localized: "After a firmware update")
        case .watchdog: String(localized: "It restarted by itself")
        case .unknown: nil
        }
    }

    /// "Internet-Box 4", or the model as the router names it.
    static func model(_ modelName: String?) -> String {
        RouterModelName.display(modelName) ?? String(localized: "Internet-Box")
    }

    /// A temperature sensor's name: "Processor" for "cpu", "Wi-Fi 5 GHz" for an access point's radio, e.g. "wl0", as
    /// the capabilities name its band; otherwise as the router names it.
    static func sensor(_ name: String, capabilities: Capabilities?) -> String {
        switch name.lowercased() {
        case "cpu": return String(localized: "Processor")
        case "eth10g": return String(localized: "10 Gbit/s Ethernet port")
        case "orientationsensor": return String(localized: "Orientation sensor")
        default:
            guard let band = capabilities?.accessPoints.first(where: { $0.name == name })?.band else { return name }
            return String(localized: "Wi-Fi \(Words.band(band))")
        }
    }

    /// How warm the router is: "Normal" or "Hot" (08 › Q7).
    static func temperatureLevel(_ level: TemperatureLevel) -> String {
        switch level {
        case .normal: String(localized: "Normal")
        case .hot: String(localized: "Hot")
        }
    }

    /// What a device's schedule does now (01 › Devices, *Internet access*): "Blocked now, until 07:00", "Allowed
    /// now", or an override's words.
    static func scheduleNow(_ schedule: Schedule, now: Date = .now, calendar: Calendar = .current) -> String {
        switch schedule.override {
        case .allow: return String(localized: "Allowed until you choose Follow the schedule")
        case .block: return String(localized: "Blocked until you choose Follow the schedule")
        case .allowUntilNextChange: return String(localized: "Allowed until the schedule next blocks")
        case .blockUntilNextChange: return String(localized: "Blocked until the schedule next allows")
        case .none: break
        }
        let blocked = schedule.isBlockingNow
        let seconds = WeekTime.seconds(of: now, calendar: calendar)
        guard let change = schedule.nextChange(after: seconds),
            let until = WeekTime.date(at: change, after: now, calendar: calendar)
        else { return blocked ? String(localized: "Blocked now") : String(localized: "Allowed now") }
        let time = dayAndTime(until, now: now, calendar: calendar)
        return blocked
            ? String(localized: "Blocked now, until \(time)") : String(localized: "Allowed now, until \(time)")
    }

    /// "Fibre" for `gpon`, "DSL" for a DSL line, otherwise as the router names it.
    static func line(_ wan: WANStatus?, capabilities: Capabilities?) -> String? {
        switch capabilities?.line.kind ?? InternetLine.kind(linkType: wan?.linkType) {
        case .fibre: return String(localized: "Fibre")
        case .dsl: return String(localized: "DSL")
        case .ethernet: return String(localized: "Ethernet")
        case .unknown: return wan?.linkType.flatMap { $0.isEmpty ? nil : $0 }
        }
    }
}
