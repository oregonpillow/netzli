# 04 · Live metrics

What the router can tell about its traffic and health right now, and how the app turns that into live speeds. Everything marked ✅ was checked on an Internet Box 4 (firmware 15.21.36) on 2026-11-22.

## In short

The phone can't collect data in the background, but it doesn't need to for the recent past: **the router keeps the last 15 to 25 minutes itself.** So Live shows charts as soon as it opens, then extends them while it stays open.

| What | Detail | History on the router | Live |
| --- | --- | --- | --- |
| Internet traffic (↓/↑) | every 10 s | ✅ 100 samples ≈ 16.5 min | ✅ counters, poll every 1–2 s |
| Each Ethernet port | every 15 s | ✅ 72 samples ≈ 18 min | only as the history updates: every 15 s |
| Each Wi-Fi device (traffic + signal) | every 15 s | ✅ 100 samples ≈ 25 min | ✅ station counters, poll every 2–5 s |
| Each Wi-Fi network (main, guest) and band | — | — | ✅ counters, poll every 2–5 s |
| Router CPU, load, memory | every 5 s | — | ✅ pushed by the router (event channel) |
| Temperatures, Wi-Fi radio load and noise, fibre signal | — | — | ✅ poll every 15–30 s |
| Data used by each Wi-Fi device (day, week, month) | slow | totals | — |

Not possible: the traffic of each wired device when several share a port; traffic by app or by connection; anything older than the router's buffers (*Not possible*).

## Sources

| # | Source | Call | Gives | Auth |
| --- | --- | --- | --- | --- |
| S1 | Internet history | `/ws` `Devices.Device.HGW:getEventLog` `{"type": "network_xt"}` (`devices.network_xt`) | 100 samples, every 10 s: counters of `veip0` (and `brmptcp`, ignore it) | yes |
| S2 | Internet counters | `/sysbus/NeMo/Intf/veip0:getNetDevStats` (`sysbus.net_dev_stats`) | bytes, packets, errors and drops since the router started | yes ✅ (08 › H3) |
| S3 | Wi-Fi network counters | `/sysbus/NeMo/Intf/<ap>:getNetDevStats` for each access point: `wl0`, `wl1`, `wlguest2`, … | the same, for each access point | yes |
| S4 | Home network counters | `/sysbus/NeMo/Intf/bridge:getNetDevStats` | the same, for the bridge | yes |
| S5 | Port history | `/ws` `Devices.Device.ETH<n>:getEventLog` `{"type": "network"}` (`events.log("ETH<n>")`) | 72 samples, every 15 s: the port's counters. Empty for ports without a link. | yes |
| S6 | Wi-Fi device history | `/ws` `Devices.Device.<MAC>:getEventLog` `{"type": "network"}` (`events.log(mac)`) | 100 samples, every 15 s: counters plus `SignalStrength`, `SignalNoiseRatio`, `Noise`. None for devices on the guest Wi-Fi (08 › H11) | yes |
| S7 | Wi-Fi devices now | `/sysbus/NeMo/Intf/wl<n>:getStationStats` (`wifi.station_stats(id)`, which takes the access point's name since pyinternetbox 0.4.0), for each main access point; not the guest ones yet (*Guest Wi-Fi*) | every connected device on that access point: counters, link rates, signal, MCS, standard, how long connected | yes |
| S8 | Router health | event channel: `Devices.Device.HGW` `sysinfo` (with `data: {"types": "sysinfo"}`) and `cpu` | sysinfo every 5 s; cpu now and then (08 › H6) | yes |
| S9 | Device events | event channel: `Devices.Device` `wifi_device_updated`, `eth_device_updated` | a device's entry when it changes, e.g. connects | yes |
| S10 | Temperatures | `/sysbus/Temperature/Sensor:get` (`temperature.sensor`) | each sensor's `Value` (°C) and `Status` | yes |
| S11 | Wi-Fi radios | `/sysbus/NeMo/Intf/wifi<n>_bcm:get` (`wifi.radio`) | channel, `ChannelLoad` %, `Interference` %, `Noise` dBm | yes |
| S12 | Fibre | `/sysbus/NeMo/Intf/veip0:get` (`sysbus.veip`) | optical power received and sent, line rates | **no** |
| S13 | Usage totals | `Devices:get`, each device's `Bandwidth`: `Last1Day`, `Last1Week`, `Last1Month` | Rx/Tx bytes. **Wi-Fi devices only** ✅; the router updates them about every 10 minutes ✅ (08 › H8) | yes |
| S14 | Ports' devices | `Devices.Device.ETH<n>:get` with `flags: full_links` (`lan.ethernet_port`) | link speed, duplex, and `LLinks`: the MAC addresses behind the port | yes |

The Ethernet ports have **no live counters** for the admin account: `NeMo/Intf/eth<n>:getNetDevStats` answers 401 "Permission denied". Their history (S5) is the only source, so wired speeds update every 15 s.

Now and then a sample of S1 has an empty entry for the interface (`"veip0": {}`, 1 of 100 in the recorded history): skip it, so its neighbours make a pair 20 s apart.

S13's three totals change together, about every 10 minutes. Twice, an hour apart, `Last1Day` of the devices connected for days fell to about half for 10 minutes, then came back (08 › H8). Usage shows the totals as the router gives them.

Access points, radios and ports differ between models: take their names from the capabilities (02), never from this table.

## Directions

The sources count from different sides. **The device's event log (S6) and the Wi-Fi station stats (S7) count in opposite directions**: for the same phone, S6's `RxBytes` equals S7's `TxBytes` (✅ checked on three devices). The app shows two directions everywhere: **↓ download**, towards the devices at home, and **↑ upload**, away from them.

| Source | ↓ download | ↑ upload | Point of view |
| --- | --- | --- | --- |
| S1, S2 internet (`veip0`) | `RxBytes` | `TxBytes` | the router's internet interface |
| S3 Wi-Fi access points | `TxBytes` | `RxBytes` | the router, sending to Wi-Fi devices ✅ (wl0: Tx 11.1 GB, Rx 0.3 GB) |
| S4 bridge | `TxBytes` | `RxBytes` | the router, towards the home network ✅ (while nearly all traffic was wired: ↓ 1.31 and ↑ 1.66 Mbit/s, against the internet's 1.20 and 1.69); it leaves part of the traffic out (08 › H9) |
| S5 Ethernet ports | `TxBytes` | `RxBytes` | the router's port ✅ (ETH3, a single streaming device: Tx 11.8 GB, Rx 0.5 GB) |
| S6 Wi-Fi device log | `RxBytes` | `TxBytes` | **the device** ✅ |
| S7 station stats | `TxBytes` | `RxBytes` | the router's access point ✅ |
| S13 usage totals | `RxBytes` | `TxBytes` | **the device**, like S6 ✅ (a device that had joined that day: `Last1Day` had 448.8 MB in `RxBytes`, its S6 449.0 MB) |
| WireGuard clients (`wireguard.client_status`, More › *Remote access*) | `SentBytes` | `ReceivedBytes` | the router's VPN server, sending to the device ✅ (an iPhone through the VPN: ↓ grew during a download, ↑ during an upload, 08 › H17) |

Put this table in code as one mapping (`CounterSource` in `LiveMetrics`), with a test for each row.

## Examples

Abbreviated, personal data replaced.

```jsonc
// S1: devices.network_xt → status: [ … 100 of these, oldest first ]
{"veip0": {"RxPackets": 302965932, "TxPackets": 345799971, "RxBytes": 317888727580, "TxBytes": 354207027368},
 "brmptcp": {"RxPackets": 0, "TxPackets": 3850, "RxBytes": 0, "TxBytes": 1143450},
 "Timestamp": "2026-11-22T16:38:18Z"}

// S2, S3, S4: getNetDevStats → status
{"RxPackets": 303269532, "TxPackets": 346688881, "RxBytes": 317964233932, "TxBytes": 355119424565,
 "RxErrors": 0, "TxErrors": 0, "RxDropped": 2, "TxDropped": 10, "Multicast": 16456, "Collisions": 0, …}

// S5: events.log("ETH3") → status: [ … 72 of these ]
{"RxPackets": 2057315, "TxPackets": 10022198, "RxBytes": 518592323, "TxBytes": 11760827160,
 "Timestamp": "2026-11-22T16:36:54Z"}

// S6: events.log(<MAC>) → status: [ … 100 of these ]
{"TxPackets": 167869, "RxPackets": 998797, "TxBytes": 45788798, "RxBytes": 1563039931,
 "SignalStrength": -49, "SignalNoiseRatio": 36, "Noise": -85, "Timestamp": "2026-11-22T16:29:39Z"}

// S7: wifi.station_stats → status: [ one per connected device ], some of ~100 fields
{"MACAddress": "AA:BB:CC:DD:EE:01", "Active": true, "AuthenticationState": true,
 "TxBytes": 1647969000, "RxBytes": 49130407,
 "LastDataDownlinkRate": 600440, "LastDataUplinkRate": 143380,      // kbit/s: 600 and 143 Mbit/s
 "SignalStrength": -43, "SignalNoiseRatio": 41, "Noise": -84,
 "OperatingStandard": "ax", "LinkBandwidth": "80MHz", "DownlinkMCS": 11,
 "MaxDownlinkRateSupported": 433333, "PowerSave": true,
 "ConnectionDuration": 29648, "AssociationTime": "2026-11-22T08:39:48.978382Z", …}

// S8: sysinfo event → data.object.attributes.HGW, every 5 s
{"Timestamp": "2026-11-22T16:56:09Z", "uptime": 247301,
 "loadaverage_1min": 156992, "loadaverage_5min": 150336, "loadaverage_15min": 150176,   // ÷ 65536: 2.40, 2.29, 2.29
 "totalram": 1001700000, "freeram": 323548000, "sharedram": 5256000,
 "bufferram": 40004000, "cachedram": 125024000, "totalswap": 0, "procs": 303, "mem_unit": 1}

// S8: cpu event → data.object.attributes.HGW: "cpu" for all cores, then "cpu0", "cpu1", …
{"cpu":  {"Timestamp": "2026-11-22T17:08:39Z", "User": 2, "Nice": 0, "System": 2, "Idle": 96, "IOwait": 0,
          "Irq": 0, "Softirq": 0, "Steal": 0, "Guest": 0, "Guest_nice": 0, "Total": 4},   // percent; Total = busy
 "cpu0": {…}}

// S9: eth_device_updated → data.object.attributes.<MAC>: the device's entry, like in Devices:get
{"Key": "AA:BB:CC:DD:EE:02", "Name": "nas", "DeviceType": "computer", "Active": true, "LastConnection": "…", …}
```

## From counters to speeds

All sources give **counters** that only grow. A speed is the difference between two samples:

```text
speed (bit/s) = (bytes₂ − bytes₁) × 8 / (t₂ − t₁)
```

- **Time of a live sample** (S2, S3, S7): halfway between sending the request and receiving the answer. Take it twice: from `ContinuousClock`, for computing speeds (it never jumps), and from the wall clock (`Date`), for drawing the chart and joining it with the router's history. On a 2 s interval, a request's latency changes the result by a few percent at most.
- **Time of a history sample** (S1, S5, S6): the router's `Timestamp`, to the second. The interval is nominally 10 or 15 s: when the difference is within ±1 s of that, use the nominal interval, so that timestamps rounded to the second don't make the chart jagged.
- **Counter resets**: a smaller value than before means the router restarted, or the device reconnected (S7's counters start again when a device reconnects; S6's don't ✅: 08 › H10). Drop that pair; the next pair is fine again.
- **Gaps**: a pair more than 3 intervals apart (a missed poll, the app paused) gives no speed: draw a gap.
- **The first sample** of a series gives no speed yet. Where there's no history (S3, S4, S7), the second comes 2 s later (*The engine*, *First speeds*).
- **The figure shown**: the average of the last 3 speeds (WAN: 6 s at 2 s), so it doesn't jump around. Charts show every point. Until the live samples give a speed, it's the history's. It's gone when its newest speed is older than 3 intervals, so a figure never stays up after polling stopped.
- **Units**: below 1 Mbit/s in kbit/s, from 1 000 Mbit/s in Gbit/s; three significant digits, rounded before choosing the unit (999.6 kbit/s is 1 Mbit/s), and whole numbers below 1 kbit/s, so an idle device shows 0 kbit/s (`BitRate` in `LiveMetrics`). Totals in MB or GB (D12).

**History and live on one chart.** The router's history (S1) has router times, live samples (S2) phone times. Measure the offset once per session: `sysbus.time()` (the router's clock) against the phone's clock. Then draw the router's samples at router time + offset. Keep the live samples after the last history sample, and don't compute a speed across the join: S1 and S2 read the same `veip0` counters, but at different moments.

In code (`Series` in `LiveMetrics`), a series is made of **runs**: the router's history, or the phone's samples since polling last started. Speeds are worked out within a run only. History read again fills only what the series doesn't cover yet: a log read again (S5, S6 on guest Wi-Fi, Home's S1) continues its run, and coming back to the app, the history adds what happened while it was away, after the samples it had.

## The engine

`LiveEngine`, an actor in the package's `LiveMetrics` target (02 › *Repository layout*), collects everything above. Screens subscribe to the topics they show and get updates as an `AsyncStream` of `LiveSnapshot`s, which hold every series:

```swift
public enum LiveTopic: Hashable, Sendable {
    case internet            // S1 once, then S2
    case internetHistory     // S1 every 30 s, for Home
    case networks            // S3 (+ S4)
    case guestNetwork        // S3 of the guest access points only
    case wifiDevices         // S7 for every main access point
    case ports               // S14 for every port, S5 for those with a link
    case device(mac: String, connection: DeviceConnection)
                             // Wi-Fi: S6 once, then S7; guest Wi-Fi: S6 every 15 s; wired: its port's S5
    case health              // S8 (event channel), S10
    case radios              // S11
    case fibre               // S12
}

public actor LiveEngine {
    public init(box: InternetBox, capabilities: Capabilities, pace: LivePace = .normal,
                clock: some Clock<Duration> = ContinuousClock(),                    // test clocks in tests
                now: @escaping @Sendable () -> Date = { Date() })
    public func subscribe(_ topics: Set<LiveTopic>) -> AsyncStream<LiveSnapshot>   // ends when the caller cancels
    public func setPace(_ pace: LivePace)                                           // .gentle, .normal, .fast
}
```

- **Only what's watched is polled.** Each topic counts its subscribers; the first starts its loop, the last stops it. Leaving a screen, the app going to the background or the phone locking stops everything (scene phase). The event channel stops being polled, and the router closes it about 10 s later (08 › H7): pyinternetbox has no call to close one.
- **History first**: a topic that has history (S1, S5, S6) loads it at once, so charts are full when the screen opens. Live samples come after it: S2 starts once S1 is in, and S7 adds a device's samples once its S6 is in, so that the history fills the time before them (*History and live on one chart*). A history that fails for another reason than a lost connection is left out, and the live samples start without it.
- **First speeds**: S3, S4 and S7 have no history, so their first speed needs a second read. Their topics read again 2 s after the first time, then at the pace, so the breakdown and the Wi-Fi devices' speeds show about 2 s after a screen opens, rather than after a whole interval of 5 or 10 s. The same each time a topic starts again, e.g. coming back to Live.
- **History again**: S5, and S6 for guest devices, have no live counters, so their topic reads the whole log again every 15 s and keeps the samples newer than the last one. That's 72 or 100 small samples. pyinternetbox's `events.log` sends only `type`; asking for fewer samples (`since` and `until`, listed in its `docs/API_MAP.md`) would need pyinternetbox first (AGENTS), so it isn't in v1.
- **Buffers**: each series keeps up to 30 minutes in memory, also after its topic's last subscriber left, so coming back shows it at once. Nothing is stored on disk.
- **Shared requests**: one request serves every topic that needs it (S7 serves `wifiDevices` and `device`, and S3 of the guest access points serves `networks` and `guestNetwork`).
- **Limits**: requests go through the connection's limit of 3 at a time (02). A slow answer delays the next poll rather than stacking polls up. The event poll waits outside the limit, with its own timeout (03 › *Event channels*).
- **Errors**: a failed poll is retried with backoff (2, 4, 8 … up to 30 s). A 404 or 401 "Permission denied" removes that source for the session and hides what depends on it. Where one read covers several items (S3, S7, S11, S14), an item failing alone is only logged, so the others keep their pace. A refused password or a certificate that fails stops reading until the app has connected again (01 › *Connection states*); a lost connection goes to the banner too. The session ends when nothing is watched: the next one measures the clock offset again and tries the removed sources again.
- **Event channel**: polled again as soon as it answers. Any failed poll, e.g. HTTP 500 for a channel that's gone (also after a new login, 08 › H7), opens a new channel at once, then with the backoff if that fails too.

### Paces

| Topic | Gentle | Normal (default) | Fast |
| --- | --- | --- | --- |
| `internet` (S2) | 5 s | 2 s | 1 s |
| `networks`, `guestNetwork` (S3) | 10 s | 5 s | 5 s |
| `wifiDevices` (S7), `device` | 10 s | 5 s | 2 s |
| `ports` (S5) | 15 s | 15 s | 15 s (the router's detail) |
| `ports` (S14) | 60 s | 60 s | 60 s |
| `internetHistory` (S1, Home) | 30 s | 30 s | 30 s |
| `health` | push (5 s) + S10 every 60 s | push + 30 s | push + 30 s |
| `radios` (S11) | 30 s | 15 s | 15 s |
| `fibre` (S12) | 60 s | 30 s | 30 s |

On the Normal pace, Live › Now makes about 2.2 requests a second on an Internet Box 4: S2 0.5/s, S3 and S4 for 3 access points and the bridge 0.8/s, S7 for 2 access points 0.4/s, S5 for 2 ports 0.13/s, S14 for 5 ports 0.08/s, S10 0.03/s, and the event poll 0.2/s, as a `sysinfo` event answers it every 5 s (08 › H6). Advanced mode adds S11 for 2 radios, 0.13/s. On *Fast* it made 3.3 a second (08 › H5).

**Home** doesn't poll S2: its small chart reloads S1 every 30 s, which is enough for a 16-minute chart.

## What each view uses

| View (01) | Sources |
| --- | --- |
| Home › Internet now | S1, every 30 s |
| Home › Router | S8, S10 |
| Live › Internet | S1, then S2 |
| Live › Breakdown | Wired: the sum of S5 over the ports. Wi-Fi 2.4/5/6: S3 of the main access points on each band. Guest: S3 of the guest access points. |
| Live › Top devices | Wi-Fi: S7 (main networks only: *Guest Wi-Fi*). Wired: S5 for each port, named after the device when it's alone on the port (S14). A device alone on the guest Wi-Fi: S3 of the guest access points. |
| Live › Router health | S8, S10 |
| Live › Wi-Fi radios (A) | S11 |
| Wi-Fi › a radio (A) | S11, every 30 s on *Gentle* and 15 s otherwise (`LivePace.radiosInterval`), while the screen is on show: its *Now* and, when Live has read the radio after the screen did, its channel and width (`WiFiStore.takeLive`). |
| Live › Usage | S13 |
| Live › a band | S7 of the band's main access points; S3 for the band's total |
| Device › Now | Wi-Fi: S6 (history), then S7 (live) for speed and signal. Guest Wi-Fi: S6 every 15 s, and S3 of the guest access points if it's alone there. Wired: S5 of its port, if it's alone on it. |
| Device › Data used | S13 |
| Devices › list | Wi-Fi: S7. Wired: S5 of its port, if it's alone on it (S14). Guest Wi-Fi: S3 of the guest access points, if it's alone there. |
| Ports, Port | S5, S14 |
| Internet › Fibre | S12 |

## Guest Wi-Fi

Until pyinternetbox 0.4.0, `wifi.station_stats(id)` only reached the main access points (`wl<n>`), not the guest ones (`wlguest2` on the tested box). It takes an access point's name now, and so does the kit (`stationStats(accessPoint:)`), but the app doesn't read the guest ones yet: their live speeds are a step of their own after P4 (07, the owner's choice on 2026-12-01). Until then:

- The breakdown's *Guest* row works: S3 (`sysbus.net_dev_stats`) takes any interface name.
- Guest devices aren't in *Top devices*, except a device alone on the guest Wi-Fi (below).
- A guest device's screen reads its event log (S6) again every 15 s. The Internet Box 4 keeps none for guest devices: its log is an empty list (08 › H11). So the screen says "The router keeps no speeds for this device on the guest Wi-Fi.", and shows the signal from the device list. No link rates or live signal.
- **A device alone on the guest Wi-Fi**: the guest access points' traffic (S3) is its own, as a port's is a wired device's when it's alone there (*Wired devices*). Its screen, the device list and *Top devices* show it as the device's speed, and the screen says "The guest Wi-Fi's traffic, from the router, every 5 s. It's the only device there." Those screens watch `guestNetwork`, which reads S3 of the guest access points only (Live › Now reads them with `networks`). S3 has no history, so the chart starts when the app started reading it. On a router that keeps a log for guest devices, the screen shows the log instead.
  - *Alone* means the only connected device on the guest Wi-Fi in the device list (`DeviceList.aloneOnGuestWiFi`), as the app last loaded it: at launch, back in the foreground, on another network, or after pull to refresh. A device that joins in between counts from the next load.
  - With nobody on it, the guest access point sent about 1 KB a minute and received nothing (2026-11-30, IB4-00, 15.21.36): that's all S3 adds to the device's own traffic.

Live speeds for each guest device need S7 for the guest access points, which the engine, the screens and the demo don't read yet. The kit can (above): that step comes after P4 (07).

## Wired devices

The router counts traffic **by port**, not by wired device (no `Bandwidth` field and no event log for wired devices ✅). So:

- A port with **one** active device behind it: the port's traffic *is* the device's. Show it on the device and name the port row after it.
- A port with **several** (a switch, or a WLAN-Box): show the port, "ETH4 · 9 devices", and list the devices without speeds. Say once, plainly: "The router measures traffic per port, not per wired device."
- Devices on a WLAN-Box connected by cable show as wired, behind that port. Their Wi-Fi data is on the WLAN-Box, which the app can't read yet (pyinternetbox's MISSING_ENDPOINTS: `SSW:execAPI`).

## DSL lines

S1 to S12 were checked on fibre. On DSL (Internet Box 3, 5) the internet interface isn't `veip0`, so the capabilities find it (02 › *Capabilities*, `InternetLine`):

- **The kind of line** from `nmc.wan_status`'s `LinkType`: `gpon` on the Internet Box 4's fibre. Names with `pon`, and `sfp`, are fibre; names with `dsl` are DSL; names starting with `eth` are a line through the WAN port. The DSL and Ethernet names are a guess until H12.
- **The interface**: one that S1's samples have (their keys, without `Timestamp` and `brmptcp`) and that `sysbus.mibs` lists as an internet interface (its `wan` section), preferring one in the section of the line's kind (`gpon` or `sfp`, `dslline` or `dsl`, `eth`). Without one: any sampled interface in `wan`, then the `wan` interface of the line's kind, then any sampled one. On the Internet Box 4, `wan` has `eth5` (the WAN port) and `veip0`, `gpon` has `veip0`, and S1 samples `veip0`.
- `nmc.status`'s `ActiveWANInterface` is a label, not an interface's name: `XGS-PON` on the Internet Box 4.

Hide *Fibre* on other lines. Check all this on a DSL box (08 › H12).

## Load on the router

The router has a small processor (load average around 2.1 to 2.3 when idle, on the tested box). Before v1: leave Live open on *Fast* for 10 minutes and compare S8's load and CPU with Live closed. Goal: at most +0.3 load and +5 points of CPU. If it's more, slow the paces down. Write the result in 08 › H5. *Done on 2026-11-24 on the Internet Box 4: +0.30 load, most of it from a device's upload at the time, and +4.6 points of CPU, so the paces stay.*

## Not possible

- **The traffic of each wired device** sharing a port.
- **Traffic by app, website or connection.** The router's connection list (`Conntrack`) needs the `superadmin` account.
- **Anything older than the router's buffers** (16 to 25 minutes), and **anything while the app is closed**. For weeks of history there's pyinternetbox's Prometheus exporter: mention it in *About*, don't rebuild it.
- **Wi-Fi details of devices on a WLAN-Box**, for now.
- **Live speeds of each guest Wi-Fi device**, until the step after P4, unless it's alone on the guest Wi-Fi (*Guest Wi-Fi*).
