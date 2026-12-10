import Foundation
import InternetBoxKit

/// The Wi-Fi and guest networks (01 › Wi-Fi). The passwords are only in memory: the snapshot leaves them out.
@MainActor
@Observable
final class WiFiStore {
    @ObservationIgnored weak var router: RouterStore?

    var summary: Loaded<WiFiSummary>
    var guest: Loaded<GuestNetwork>
    /// The seconds left until the guest Wi-Fi turns off by itself, 0 if it stays on (`wifi.activation_timer`).
    var guestTimer: Loaded<Int>
    /// The Wi-Fi schedule: when Wi-Fi is off. nil when there's none.
    var schedule: Loaded<Schedule?>
    /// (A) Each radio's channel, width and load, by the radio's name, e.g. "wifi0_bcm" on an Internet Box 4 or "rad6g0"
    /// on an Internet Box 5 Pro (`wifi.radio`). Read for the
    /// Advanced section and after a change; while the radio screen is on show, Live's reads come in too (`takeLive`).
    var radios = Loaded<[String: RadioStatus]>()
    /// (A) Whether band steering is on (`wifi.steering`).
    var steering = Loaded<BandSteering>()
    /// (A) The networks around the router, from each band's last scan (`wifi.scan`).
    var neighbours: [WiFiBand: Loaded<[NeighbourNetwork]>] = [:]

    init(snapshot: Snapshot?) {
        summary = Loaded(snapshot?.wifi)
        guest = Loaded(snapshot?.guest)
        guestTimer = Loaded(snapshot?.guestTimerSeconds)
        schedule = Loaded(snapshot?.wifiSchedule)
    }

    func refresh() async {
        guard let router else { return }
        summary.start()
        guest.start()
        async let summary = router.read("wifi.summary") { try await $0.wifi.summary() }
        async let guest = router.read("wifi.guest") { GuestNetwork(json: try await $0.wifi.guest().body) }
        async let timer = router.read("wifi.activation_timer") { try await $0.wifi.guestSecondsLeft() }
        async let schedule = router.read("scheduler.wifi_schedule") {
            Schedule.single(in: try await $0.scheduler.wifiSchedule().body)
        }
        let results = await (summary, guest, timer, schedule)
        self.summary.apply(results.0)
        self.guest.apply(results.1)
        guestTimer.apply(results.2)
        self.schedule.apply(results.3)
    }

    // MARK: - Radios (A)

    /// The radios and band steering, for the Advanced section.
    func loadAdvanced() async {
        async let radios: Void = loadRadios()
        async let steering: Void = loadSteering()
        _ = await (radios, steering)
    }

    /// Reads every radio of the main Wi-Fi.
    func loadRadios() async {
        guard let router else { return }
        let names = radioNames
        radios.start()
        radios.apply(
            await router.read("wifi.radio") { box in
                var radios: [String: RadioStatus] = [:]
                for name in names {
                    radios[name] = RadioStatus(json: try await box.wifi.radio(name).body)
                }
                return radios
            })
    }

    func loadSteering() async {
        guard let router else { return }
        steering.start()
        steering.apply(await router.read("wifi.steering") { BandSteering(json: try await $0.wifi.steering().body) })
    }

    /// Scans for the networks around the router on a band. It changes nothing.
    func scan(_ band: WiFiBand) async {
        guard let router, let name = radioName(for: band) else { return }
        neighbours[band, default: Loaded()].start()
        let result = await router.read("wifi.scan") { NeighbourNetwork.list(in: try await $0.wifi.scan(name).body) }
        neighbours[band, default: Loaded()].apply(result)
    }

    /// A radio as Live read it, while the radio screen is on show: it came after the store's own read.
    func takeLive(_ radio: RadioStatus, named name: String, at date: Date = .now) {
        guard radios.value?[name] != radio else { return }
        var all = radios.value ?? [:]
        all[name] = radio
        radios.value = all
        radios.updated = date
        if radios.didFail { radios.phase = .idle }
    }

    /// The main Wi-Fi's radios, e.g. "wifi0_bcm" and "wifi1_bcm" on an Internet Box 4, from the router's capabilities.
    var radioNames: [String] {
        let accessPoints = router?.capabilities?.accessPoints ?? []
        return Set(accessPoints.filter { !$0.isGuest }.compactMap(\.radio)).sorted()
    }

    /// The radio of a band of the main Wi-Fi, e.g. "wifi0_bcm" for 5 GHz.
    func radioName(for band: WiFiBand) -> String? {
        router?.capabilities?.accessPoints.first { !$0.isGuest && $0.band == band }?.radio
    }

    /// The bands that have a radio, e.g. 2.4 and 5 GHz.
    var radioBands: [WiFiBand] {
        WiFiBand.allCases.filter { radioName(for: $0) != nil }
    }

    func radio(for band: WiFiBand) -> RadioStatus? {
        radioName(for: band).flatMap { radios.value?[$0] }
    }

    /// Whether band steering can be turned on: the 2.4 and 5 GHz networks have the same name and password, as the
    /// router needs (wifi.py: set_steering_enabled). True when a band is missing, or the passwords aren't known yet:
    /// the router then says whether it works.
    var bandsSuitSteering: Bool {
        let low = homeNetworks.last { $0.band == .twoPointFourGHz }
        let high = homeNetworks.last { $0.band == .fiveGHz }
        guard let low, let high else { return true }
        return low.ssid == high.ssid && low.password == high.password
    }

    /// The home network's bands, e.g. 5 GHz and 2.4 GHz.
    var homeNetworks: [WiFiNetwork] { (summary.value?.networks ?? []).filter { !$0.isGuest } }
    var guestNetworks: [WiFiNetwork] { (summary.value?.networks ?? []).filter(\.isGuest) }

    /// The home network's bands as cards: one when they share their name and password, else one for each band
    /// (01 › Wi-Fi).
    var homeCards: [[WiFiNetwork]] { Self.cards(homeNetworks) }
    var guestCards: [[WiFiNetwork]] { Self.cards(guestNetworks) }

    static func cards(_ networks: [WiFiNetwork]) -> [[WiFiNetwork]] {
        guard let first = networks.first else { return [] }
        let same = networks.allSatisfy {
            $0.ssid == first.ssid && $0.password == first.password && $0.encryption == first.encryption
        }
        return same ? [networks] : networks.map { [$0] }
    }

    /// Whether Wi-Fi is on.
    var isOn: Bool? { summary.value?.enabled }
    /// Whether the guest Wi-Fi is on.
    var isGuestOn: Bool? { guest.value?.isEnabled }

    /// Whether an access point of the Wi-Fi, or of the guest Wi-Fi, is up, or nil without any. They follow the
    /// switches a few seconds later, on an Internet Box 5 Pro only once it has answered (03 › *Quirks to keep*).
    func isUp(guest: Bool) -> Bool? {
        let networks = summary.value?.networks.filter { $0.isGuest == guest } ?? []
        return networks.isEmpty ? nil : networks.contains(where: \.isUp)
    }

    /// Whether the Wi-Fi schedule has Wi-Fi off now, and until when.
    func offBySchedule(now: Date = .now) -> (off: Bool, until: Date?) {
        guard let schedule = schedule.value ?? nil, schedule.isBlockingNow else { return (false, nil) }
        let seconds = WeekTime.seconds(of: now)
        let until = schedule.nextChange(after: seconds).flatMap { WeekTime.date(at: $0, after: now) }
        return (true, until)
    }

    func addToSnapshot(_ snapshot: inout Snapshot) {
        snapshot.wifi = summary.cached
        snapshot.guest = guest.cached
        snapshot.guestTimerSeconds = guestTimer.cached
        snapshot.wifiSchedule = schedule.cached
    }
}
