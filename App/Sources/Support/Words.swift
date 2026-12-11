import Foundation
import InternetBoxKit
import LiveMetrics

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

    /// A network card's bands, one a line: "5 GHz, channel 36", or "6 GHz, off" while its access point is down, e.g.
    /// while that band or the Wi-Fi is off (01 › Wi-Fi).
    static func bands(_ card: [WiFiNetwork]) -> String {
        card.map { network in
            let band = network.band.map(band) ?? String(localized: "Wi-Fi")
            guard network.isUp else { return String(localized: "\(band), off") }
            guard let channel = network.channel, channel > 0 else { return band }
            return String(localized: "\(band), channel \(channel)")
        }.joined(separator: "\n")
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

    /// A speed now, e.g. "85.2 Mbit/s", "640 kbit/s" or "0 kbit/s" (04 › From counters to speeds, *Units*).
    static func speed(_ bitsPerSecond: Double) -> String {
        let rate = BitRate(bitsPerSecond: bitsPerSecond)
        let number = rate.number()
        switch rate.unit {
        case .kbps: return String(localized: "\(number) kbit/s")
        case .mbps: return String(localized: "\(number) Mbit/s")
        case .gbps: return String(localized: "\(number) Gbit/s")
        }
    }

    /// A speed's unit alone, for large figures: "kbit/s", "Mbit/s" or "Gbit/s".
    static func unit(_ unit: BitRate.Unit) -> String {
        switch unit {
        case .kbps: String(localized: "kbit/s")
        case .mbps: String(localized: "Mbit/s")
        case .gbps: String(localized: "Gbit/s")
        }
    }

    /// A speed on a chart's axis: "0" without a unit at the bottom, and "0.5 kbit/s" where a speed now would be
    /// rounded to "1 kbit/s".
    static func axisSpeed(_ bitsPerSecond: Double) -> String {
        guard bitsPerSecond > 0 else { return 0.formatted() }
        guard bitsPerSecond < 1000 else { return speed(bitsPerSecond) }
        let number = (bitsPerSecond / 1000).formatted(.number.precision(.significantDigits(1...2)))
        return String(localized: "\(number) kbit/s")
    }

    /// "↓ 12.3 Mbit/s ↑ 1.2 Mbit/s".
    static func speeds(_ speed: Speed) -> String {
        "↓ \(Words.speed(speed.down)) ↑ \(Words.speed(speed.up))"
    }

    /// For VoiceOver: "Download 12.3 Mbit/s, upload 1.2 Mbit/s".
    static func spokenSpeeds(_ speed: Speed) -> String {
        String(localized: "Download \(Words.speed(speed.down)), upload \(Words.speed(speed.up))")
    }

    /// A speed test's speed, from Mbit/s, e.g. "8.01 Gbit/s".
    static func speed(mbps: Double) -> String {
        speed(mbps * 1_000_000)
    }

    /// A ping, e.g. "1.5 ms" or "12 ms".
    static func milliseconds(_ value: Double) -> String {
        Measurement(value: value, unit: UnitDuration.milliseconds)
            .formatted(
                .measurement(
                    width: .abbreviated, usage: .asProvided,
                    numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    /// A speed test's result: "↓ 8.01 Gbit/s ↑ 7.66 Gbit/s · Ping 1.5 ms", with "–" for what it doesn't have.
    static func speedTest(_ result: SpeedTestResult) -> String {
        let down = result.downloadMbps.map(speed(mbps:)) ?? "–"
        let up = result.uploadMbps.map(speed(mbps:)) ?? "–"
        let ping = result.pingMs.map(milliseconds) ?? "–"
        return String(localized: "↓ \(down) ↑ \(up) · Ping \(ping)")
    }

    /// For VoiceOver: "download 8.01 Gbit/s, upload 7.66 Gbit/s, ping 1.5 ms", with what it has.
    static func spokenSpeedTest(_ result: SpeedTestResult) -> String {
        var parts: [String] = []
        if let down = result.downloadMbps { parts.append(String(localized: "download \(speed(mbps: down))")) }
        if let up = result.uploadMbps { parts.append(String(localized: "upload \(speed(mbps: up))")) }
        if let ping = result.pingMs { parts.append(String(localized: "ping \(milliseconds(ping))")) }
        return parts.joined(separator: ", ")
    }

    /// "↓ 1.4 GB ↑ 210 MB".
    static func amounts(_ amount: UsageTotals.Amount) -> String {
        let counters = CounterSource.usageTotals.counters(amount)
        return "↓ \(bytes(counters.down)) ↑ \(bytes(counters.up))"
    }

    /// For VoiceOver: "Downloaded 1.4 GB, uploaded 210 MB".
    static func spokenAmounts(_ amount: UsageTotals.Amount) -> String {
        let counters = CounterSource.usageTotals.counters(amount)
        return String(localized: "Downloaded \(bytes(counters.down)), uploaded \(bytes(counters.up))")
    }

    /// A part of Live's breakdown: "Wired", "Wi-Fi 5 GHz" or "Guest Wi-Fi".
    static func part(_ part: LiveSnapshot.Part) -> String {
        switch part {
        case .wired: String(localized: "Wired")
        case .wifi(let band): String(localized: "Wi-Fi \(Words.band(band))")
        case .guest: String(localized: "Guest Wi-Fi")
        }
    }

    /// How often Live reads (01 › Settings, *Live updates*): "Gentle", "Normal" or "Fast".
    static func pace(_ pace: LivePace) -> String {
        switch pace {
        case .gentle: String(localized: "Gentle")
        case .normal: String(localized: "Normal")
        case .fast: String(localized: "Fast")
        }
    }

    /// How fresh a live figure is: "Live · every 2 s".
    static func liveEvery(_ seconds: Double) -> String {
        String(localized: "Live · every \(Int(seconds.rounded())) s")
    }

    /// A port's link: "1 Gbit/s, full duplex", or its speed alone.
    static func portLink(_ port: EthernetPortStatus) -> String? {
        guard port.isUp, let mbps = port.bitRateMbps, mbps > 0 else { return nil }
        let rate = bitRate(kbps: mbps * 1000)
        switch port.duplex?.lowercased() {
        case "full": return String(localized: "\(rate), full duplex")
        case "half": return String(localized: "\(rate), half duplex")
        default: return rate
        }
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

    /// The router's load average, e.g. "2.41".
    static func load(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }

    static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }

    // MARK: - Wi-Fi radios

    /// A channel width as the router writes it, in words: "20 MHz" for "20MHz", "Automatic" for "Auto". An Internet
    /// Box 5 Pro writes which of the two 320 MHz channel layouts on 6 GHz it uses too: "320 MHz" for "320MHz-1".
    static func channelWidth(_ width: String) -> String {
        if width == "Auto" { return automatic }
        guard let unit = width.range(of: "MHz"), let mhz = Int(width[..<unit.lowerBound]),
            width[unit.upperBound...].allSatisfy({ $0 == "-" || $0.isNumber })
        else { return width }
        return megahertz(Int64(mhz))
    }

    static func megahertz(_ value: Int64) -> String {
        String(localized: "\(value) MHz")
    }

    /// "Automatic", or the channel, e.g. "36".
    static func channel(_ channel: WiFiChannel) -> String {
        switch channel {
        case .automatic: automatic
        case .number(let number): String(number)
        }
    }

    private static var automatic: String {
        String(localized: "Automatic", comment: "A Wi-Fi channel, or channel width, that the router chooses")
    }

    /// A radio's channel, and who chooses it: "52, automatic" or "13, set by hand".
    static func radioChannel(_ radio: RadioStatus) -> String? {
        guard let channel = radio.channel, channel > 0 else { return nil }
        switch radio.isAutoChannel {
        case true?: return String(localized: "\(channel), automatic", comment: "A Wi-Fi channel the router chooses")
        case false?: return String(localized: "\(channel), set by hand")
        case nil: return String(channel)
        }
    }

    /// The width a radio uses, and whether the router chooses it: "160 MHz, automatic" or "20 MHz".
    static func radioWidth(_ radio: RadioStatus) -> String? {
        guard let width = radio.channelWidth.map(channelWidth) else { return nil }
        guard radio.channelWidthSetting == "Auto", radio.channelWidth != "Auto" else { return width }
        return String(localized: "\(width), automatic", comment: "A Wi-Fi channel width the router chooses")
    }

    /// A radio in a row: "Channel 52, automatic · 160 MHz".
    static func radio(_ radio: RadioStatus) -> String {
        var parts: [String] = []
        if let channel = radioChannel(radio) { parts.append(String(localized: "Channel \(channel)")) }
        if let width = radio.channelWidth.map(channelWidth) { parts.append(width) }
        return parts.joined(separator: " · ")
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

    static func onOff(_ on: Bool) -> String {
        on ? String(localized: "On") : String(localized: "Off")
    }

    /// What a change is doing, under its control, while it takes a while (01 › Safety).
    static func changePhase(_ phase: ChangeCoordinator.Phase) -> String? {
        switch phase {
        case .waiting: String(localized: "Waiting…")
        case .reconnecting: String(localized: "Reconnecting…")
        case .restarting: String(localized: "Restarting…")
        case .sending, .checking: nil
        }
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

    /// "Monday", in the user's language.
    static func dayName(_ day: Weekday, calendar: Calendar = .current) -> String {
        calendar.weekdaySymbols[day.calendarWeekday - 1]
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

    /// When a device's schedule blocks, on its own (01 › Devices, *Internet blocking*): "Sun–Thu, 21:00–07:00",
    /// "Every night, 21:00–07:00", or "Always" for all week, as *Block internet* blocks without a schedule of its own.
    static func blockedTimes(_ summary: ScheduleSummary, calendar: Calendar = .current) -> String {
        guard summary != .allWeek else { return String(localized: "Always") }
        let words = schedule(summary, calendar: calendar)
        return words.prefix(1).localizedUppercase + words.dropFirst()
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

    /// A day's time limit, for picking one: "1 hr, 30 min", or "No limit" for the whole day.
    static func dailyLimit(_ limit: Int) -> String {
        limit >= TimeLimit.wholeDay ? String(localized: "No limit") : minutes(limit)
    }

    // MARK: - Fixed IP addresses

    /// A network with its prefix, e.g. "192.168.1.0/24".
    static func network(_ network: LocalNetwork) -> String {
        "\(network.networkAddress)/\(network.prefixLength)"
    }

    /// Why an address can't be a device's fixed IP address (01 › Devices). `name` gives the name of the device with
    /// this MAC address, if it's known.
    static func fixedAddressProblem(
        _ problem: FixedAddressProblem, network: LocalNetwork, isGuest: Bool, name: (String) -> String?
    ) -> String {
        switch problem {
        case .notAnAddress:
            let example = IPv4Address(network.networkAddress.value + 20)
            return String(localized: "Enter an address like \(example.description).")
        case .outsideNetwork:
            return isGuest
                ? String(localized: "That address isn't on the guest network, \(Self.network(network)).")
                : String(localized: "That address isn't on the home network, \(Self.network(network)).")
        case .networkAddress:
            return String(localized: "No device can have that address.")
        case .routerAddress:
            return String(localized: "That's the router's own address.")
        case .taken(let mac):
            guard let name = name(mac) else {
                return String(localized: "That's already another device's fixed IP address.")
            }
            return String(localized: "That's already the fixed IP address of \(name).")
        }
    }

    // MARK: - Security

    /// The firewall's mode, as the router's web page names it (01 › Security (A)).
    static func firewallMode(_ mode: FirewallMode) -> String {
        switch mode {
        case .off: String(localized: "Off")
        case .standard: String(localized: "Standard")
        case .strict: String(localized: "Strict")
        }
    }

    /// What a firewall mode lets in, in a line: the router's web page's words, plainer (03).
    static func firewallModeNote(_ mode: FirewallMode) -> String {
        switch mode {
        case .off: String(localized: "The internet can reach your devices over IPv6. Not recommended.")
        case .standard:
            String(localized: "The internet can reach your devices over IPv6, except for some common services.")
        case .strict: String(localized: "Over IPv6, only your devices can start connections.")
        }
    }

    /// "TCP", "UDP" or "TCP and UDP".
    static func portProtocol(_ portProtocol: InternetBox.Firewall.PortProtocol) -> String {
        switch portProtocol {
        case .tcp: "TCP"
        case .udp: "UDP"
        case .both: String(localized: "TCP and UDP")
        }
    }

    /// What a port forwarding rule forwards, and where: "TCP 25565 → Raspberry Pi", or "TCP 54180 → NAS, port 8096"
    /// when the port on the device is another. Without the device, on its own screen: "TCP 25565", or
    /// "TCP 54180 → port 8096".
    static func forwarding(_ rule: PortForwardingRule, to device: String?) -> String {
        let external = rule.externalPort ?? "–"
        let ports = rule.portProtocol.map { "\(portProtocol($0)) \(external)" } ?? external
        let port = rule.internalPort.flatMap { $0 == external ? nil : $0 }
        switch (device, port) {
        case (let device?, let port?): return String(localized: "\(ports) → \(device), port \(port)")
        case (let device?, nil): return "\(ports) → \(device)"
        case (nil, let port?): return String(localized: "\(ports) → port \(port)")
        case (nil, nil): return ports
        }
    }

    /// Why a new port forwarding rule can't have this name (01 › Security (A)).
    static func portForwardingNameProblem(_ problem: PortForwardingNameProblem, name: String) -> String {
        switch problem {
        case .characters: String(localized: "Up to 40 letters, digits, spaces or symbols, without accents or emoji.")
        case .taken: String(localized: "There's already a rule named “\(name)”.")
        }
    }

    /// Why a rule's public port, or its port on the device, can't be saved (01 › Security (A)).
    static func portProblem(_ problem: PortForwardingDraft.PortProblem) -> String {
        switch problem {
        case .notAPort: String(localized: "Enter a port such as 25565, or a range such as 8000-8010.")
        case .outOfRange: String(localized: "Ports go from 1 to 65535.")
        case .backwards: String(localized: "A range goes from the lower port to the higher one, e.g. 8000-8010.")
        case .reserved:
            String(localized: "The router keeps port \(String(PortForwardingRule.reservedPort)) for itself.")
        case .taken(let name): String(localized: "The rule “\(name)” forwards this port already.")
        case .range: String(localized: "A range goes to one port on the device, or to the same range.")
        }
    }

    // MARK: - Wi-Fi

    /// A rule of the checklist for a new Wi-Fi password (01 › Wi-Fi, *Edit network*).
    static func passwordRule(_ rule: WiFiPasswordRule) -> String {
        switch rule {
        case .length: String(localized: "12 to 63 characters")
        case .lowercase: String(localized: "A lower-case letter")
        case .uppercase: String(localized: "An upper-case letter")
        case .digit: String(localized: "A digit")
        case .symbol: String(localized: "A symbol, such as - or !")
        case .plainCharacters: String(localized: "No accents or emoji")
        }
    }

    /// What's wrong with a network's new name, or with its name and password together (01 › Wi-Fi, *Edit network*).
    static func networkNameProblem(_ problem: NetworkEdit.NameProblem, isGuest: Bool) -> String {
        switch problem {
        case .rule(.characters):
            String(localized: "Use 2 to 32 letters, digits, spaces or symbols, without accents or emoji.")
        case .rule(.spaceAtEnd):
            String(localized: "The name can't start or end with a space.")
        case .otherNetwork:
            isGuest
                ? String(localized: "The home network has this name. Choose another one.")
                : String(localized: "The guest network has this name. Choose another one.")
        case .otherBand(let band?):
            String(
                localized:
                    "The \(Words.band(band)) network has this name with another password. Use the same password, or another name."
            )
        case .otherBand(nil):
            String(
                localized:
                    "Another band has this name with another password. Use the same password, or another name.")
        }
    }

    /// Why a new Wi-Fi password can't be saved, besides the checklist's rules: the other network has it.
    static func networkPasswordTaken(isGuest: Bool) -> String {
        isGuest
            ? String(localized: "The home network has this password. Choose another one.")
            : String(localized: "The guest network has this password. Choose another one.")
    }

    /// When the guest Wi-Fi turns off by itself: "After 3 hours", "After 1 day", "After 40 minutes", or "Stays on". Its
    /// timer counts down: the time left, to the nearest hour, or in minutes under an hour (08 › H25).
    static func guestTimer(seconds: Int) -> String {
        guard seconds > 0 else { return String(localized: "Stays on") }
        let minutes = (seconds + 59) / 60
        guard minutes >= 60 else { return String(localized: "After \(minutes) minutes") }
        let hours = (seconds + 1800) / 3600
        guard hours % 24 != 0 else { return String(localized: "After \(hours / 24) days") }
        return String(localized: "After \(hours) hours")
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

    /// For a router reached over plain HTTP, e.g. an Internet Box 2, which refuses HTTPS (02 › Discovery).
    static var unencrypted: String {
        String(
            localized:
                "This router doesn't encrypt its connection: your password and settings cross your home network unencrypted, as they do on its web page."
        )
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

    /// What a device's schedule does now (01 › Devices, *Internet blocking*): "Blocked now, until 07:00", "Allowed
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
