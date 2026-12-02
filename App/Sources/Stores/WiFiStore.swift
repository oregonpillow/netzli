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
        async let timer = router.read("wifi.activation_timer") {
            GuestNetwork.secondsLeft(in: try await $0.wifi.activationTimer().body)
        }
        async let schedule = router.read("scheduler.wifi_schedule") {
            Schedule.single(in: try await $0.scheduler.wifiSchedule().body)
        }
        let results = await (summary, guest, timer, schedule)
        self.summary.apply(results.0)
        self.guest.apply(results.1)
        guestTimer.apply(results.2)
        self.schedule.apply(results.3)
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
