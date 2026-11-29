import Foundation

/// How fast something downloads or uploads over time, in bits per second (02 › Demo): a sum of simple patterns whose
/// totals have a closed form. So the demo's counters are exact at any moment, now or in the router's history, and
/// never go down.
struct DemoRate: Sendable {
    enum Pattern: Sendable {
        /// Always the same.
        case steady(Double)
        /// Around `mean`, up and down by `swing` times the mean, once every `period` seconds.
        case wave(mean: Double, swing: Double, period: Double, phase: Double = 0)
        /// `rate` for `length` seconds once every `period` seconds, from `start` seconds into each period.
        case bursts(rate: Double, length: Double, period: Double, start: Double = 0)
    }

    var patterns: [Pattern]

    init(_ patterns: Pattern...) {
        self.patterns = patterns
    }

    /// Bits per second, `t` seconds after the demo started.
    func rate(at t: Double) -> Double {
        patterns.reduce(0) { total, pattern in
            switch pattern {
            case .steady(let rate):
                return total + rate
            case .wave(let mean, let swing, let period, let phase):
                return total + mean * (1 + swing * sin(2 * .pi * t / period + phase))
            case .bursts(let rate, let length, let period, let start):
                return total + (Self.remainder(t - start, period) < length ? rate : 0)
            }
        }
    }

    /// Bits sent from the demo's start until `t` seconds after it; negative for a moment before the start.
    func bits(at t: Double) -> Double {
        patterns.reduce(0) { total, pattern in
            switch pattern {
            case .steady(let rate):
                return total + rate * t
            case .wave(let mean, let swing, let period, let phase):
                let k = 2 * .pi / period
                return total + mean * t - mean * swing / k * (cos(k * t + phase) - cos(phase))
            case .bursts(let rate, let length, let period, let start):
                let time = Self.burstTime(t, length, period, start) - Self.burstTime(0, length, period, start)
                return total + rate * time
            }
        }
    }

    /// Seconds of bursts until `t`, counted from the burst at `start`.
    static func burstTime(_ t: Double, _ length: Double, _ period: Double, _ start: Double) -> Double {
        let elapsed = t - start
        return (elapsed / period).rounded(.down) * length + min(remainder(elapsed, period), length)
    }

    /// The remainder of `value` divided by `divisor`, from 0 up to the divisor, also for negative values.
    static func remainder(_ value: Double, _ divisor: Double) -> Double {
        let remainder = value.truncatingRemainder(dividingBy: divisor)
        return remainder < 0 ? remainder + divisor : remainder
    }
}

/// The Müllers' traffic (01 › Demo mode, 02 › Demo): where each device is connected and how fast it downloads and
/// uploads. Every counter the demo answers with comes from here: a device's, its access point's or port's, and the
/// internet's are sums of the same devices, so Live's figures add up.
struct DemoTraffic: Sendable {
    struct Device: Sendable {
        var mac: String
        /// Its access point, e.g. "wl0", or its port, e.g. "ETH4".
        var place: String
        var down: DemoRate
        var up: DemoRate
        /// Bytes downloaded and uploaded since the router started, when the demo started.
        var downloaded: Double
        var uploaded: Double
        /// On Wi-Fi: how long it had been connected to its access point when the demo started, in seconds.
        var connected: Double = 0
        /// On Wi-Fi: its signal, in dBm.
        var signal: Double = 0

        var isOnWiFi: Bool { place.hasPrefix("wl") }
        var isOnGuestWiFi: Bool { place.hasPrefix("wlguest") }
    }

    /// When the demo started: the counters are worked out from there.
    let start: Date
    let devices: [Device]

    func seconds(_ date: Date) -> Double {
        date.timeIntervalSince(start)
    }

    /// A device's bytes since the router started, from the device's side: what it downloaded and uploaded.
    func bytes(of device: Device, at date: Date) -> (down: Int64, up: Int64) {
        let t = seconds(date)
        return (
            Int64((device.downloaded + device.down.bits(at: t) / 8).rounded(.down)),
            Int64((device.uploaded + device.up.bits(at: t) / 8).rounded(.down))
        )
    }

    /// The bytes of the devices in a place, e.g. "wl0" or "ETH4", or of every device for nil.
    func bytes(in place: String?, at date: Date) -> (down: Int64, up: Int64) {
        devices.filter { place == nil || $0.place == place }.reduce((Int64(0), Int64(0))) { total, device in
            let bytes = bytes(of: device, at: date)
            return (total.0 + bytes.down, total.1 + bytes.up)
        }
    }

    /// A Wi-Fi device's bytes since it connected to its access point (S7).
    func bytesSinceConnecting(_ device: Device, at date: Date) -> (down: Int64, up: Int64) {
        let now = bytes(of: device, at: date)
        let then = bytes(of: device, at: connectedAt(device))
        return (now.down - then.down, now.up - then.up)
    }

    func connectedAt(_ device: Device) -> Date {
        start.addingTimeInterval(-device.connected)
    }

    /// A Wi-Fi device's signal: within 3 dB of its usual one, which is what the device list shows, changing slowly.
    func signal(of device: Device, at date: Date) -> Int64 {
        let phase = Double(device.mac.unicodeScalars.reduce(0) { $0 + Int($1.value) })
        return Int64((device.signal + 3 * sin(2 * .pi * seconds(date) / 290 + phase)).rounded())
    }

    func device(_ mac: String) -> Device? {
        devices.first { $0.mac == mac.uppercased() }
    }
}

extension DemoTraffic {
    /// The household's traffic from `start`: a TV streaming, a laptop downloading in bursts, a NAS uploading a backup
    /// now and then, phones and tablets mostly idle with small spikes, and the blocked devices nearly silent.
    ///
    /// - Parameter blocked: the devices blocked at the start, by a schedule or a used-up time limit.
    static func household(start: Date, blocked: Set<String>) -> DemoTraffic {
        let hour = 3600.0
        let gb = 1e9
        func idle(_ mac: String, _ down: DemoRate, _ up: DemoRate) -> (DemoRate, DemoRate) {
            blocked.contains(mac) ? (DemoRate(.steady(1_500)), DemoRate(.steady(800))) : (down, up)
        }
        func wifi(
            _ mac: String, _ place: String, _ rates: (DemoRate, DemoRate), downloaded: Double, uploaded: Double,
            connected: Double, signal: Double
        ) -> Device {
            Device(
                mac: mac, place: place, down: rates.0, up: rates.1, downloaded: downloaded, uploaded: uploaded,
                connected: connected, signal: signal)
        }
        func wired(
            _ mac: String, _ place: String, _ down: DemoRate, _ up: DemoRate, _ downloaded: Double,
            _ uploaded: Double
        ) -> Device {
            Device(mac: mac, place: place, down: down, up: up, downloaded: downloaded, uploaded: uploaded)
        }
        return DemoTraffic(
            start: start,
            devices: [
                // Anna's iPhone, this iPhone: idle, with small spikes.
                wifi(
                    "02:00:00:00:00:07", "wl0",
                    idle(
                        "02:00:00:00:00:07",
                        DemoRate(
                            .wave(mean: 180_000, swing: 0.5, period: 23),
                            .bursts(rate: 6_000_000, length: 6, period: 97, start: 20)),
                        DemoRate(
                            .wave(mean: 60_000, swing: 0.4, period: 29),
                            .bursts(rate: 1_200_000, length: 4, period: 97, start: 21))),
                    downloaded: 4.2 * gb, uploaded: 0.6 * gb, connected: 1_788, signal: -60),
                // Noah's iPad: videos.
                wifi(
                    "02:00:00:00:00:0C", "wl0",
                    idle(
                        "02:00:00:00:00:0C", DemoRate(.wave(mean: 6_000_000, swing: 0.4, period: 31, phase: 1)),
                        DemoRate(.steady(180_000))),
                    downloaded: 9.8 * gb, uploaded: 0.4 * gb, connected: 5 * hour, signal: -63),
                // The Switch, blocked all week, and Lena's iPad, whose hour is used up.
                wifi(
                    "02:00:00:00:00:02", "wl1",
                    idle("02:00:00:00:00:02", DemoRate(.steady(1_500)), DemoRate(.steady(800))),
                    downloaded: 0.9 * gb, uploaded: 0.3 * gb, connected: 338_439, signal: -36),
                wifi(
                    "02:00:00:00:00:06", "wl1",
                    idle("02:00:00:00:00:06", DemoRate(.steady(3_000)), DemoRate(.steady(1_500))),
                    downloaded: 3.1 * gb, uploaded: 0.2 * gb, connected: 202_589, signal: -21),
                wifi(
                    "02:00:00:00:00:16", "wl1", (DemoRate(.steady(2_500)), DemoRate(.steady(1_800))),
                    downloaded: 2_250_000, uploaded: 1_620_000, connected: 2 * hour, signal: -58),
                // The visitor's phone, on guest Wi-Fi.
                wifi(
                    "02:00:00:00:00:0F", "wlguest2",
                    (
                        DemoRate(
                            .wave(mean: 1_800_000, swing: 0.6, period: 27, phase: 2),
                            .bursts(rate: 9_000_000, length: 5, period: 75, start: 40)),
                        DemoRate(.wave(mean: 220_000, swing: 0.5, period: 33))
                    ),
                    downloaded: 0.9 * gb, uploaded: 0.08 * gb, connected: 50 * 60, signal: -64),
                // The Sonos Arc, alone on ETH3: music.
                wired(
                    "02:00:00:00:00:10", "ETH3", DemoRate(.wave(mean: 320_000, swing: 0.1, period: 45)),
                    DemoRate(.steady(25_000)), 13.8 * gb, 0.4 * gb),
                // Behind the switch on ETH4.
                wired(
                    "02:00:00:00:00:04", "ETH4", DemoRate(.wave(mean: 15_000_000, swing: 0.12, period: 37)),
                    DemoRate(.steady(250_000)), 96 * gb, 1.9 * gb),
                wired(
                    "02:00:00:00:00:09", "ETH4",
                    DemoRate(.steady(400_000), .bursts(rate: 180_000_000, length: 25, period: 240, start: 30)),
                    DemoRate(.steady(120_000), .bursts(rate: 4_000_000, length: 25, period: 240, start: 30)),
                    31 * gb, 4.4 * gb),
                wired(
                    "02:00:00:00:00:0A", "ETH4", DemoRate(.wave(mean: 300_000, swing: 0.3, period: 41)),
                    DemoRate(.steady(40_000)), 18 * gb, 0.5 * gb),
                wired(
                    "02:00:00:00:00:0D", "ETH4", DemoRate(.steady(2_000)), DemoRate(.steady(1_000)), 0.04 * gb,
                    0.02 * gb),
                wired(
                    "02:00:00:00:00:0E", "ETH4", DemoRate(.wave(mean: 60_000, swing: 0.5, period: 17)),
                    DemoRate(.wave(mean: 45_000, swing: 0.5, period: 19)), 1.6 * gb, 1.2 * gb),
                wired(
                    "02:00:00:00:00:11", "ETH4", DemoRate(.steady(500)), DemoRate(.steady(500)), 0.01 * gb, 0.01 * gb),
                wired(
                    "02:00:00:00:00:13", "ETH4", DemoRate(.steady(8_000)), DemoRate(.steady(6_000)), 0.3 * gb, 0.2 * gb),
                // The NAS uploads a backup now and then.
                wired(
                    "02:00:00:00:00:14", "ETH4", DemoRate(.steady(150_000)),
                    DemoRate(.steady(100_000), .bursts(rate: 35_000_000, length: 90, period: 600, start: 200)),
                    2.9 * gb, 21 * gb),
            ])
    }
}
