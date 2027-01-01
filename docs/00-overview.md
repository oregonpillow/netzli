# 00 · Overview

## Goal

Make the router understandable and manageable from the phone, for everyone in a household who looks after the network, without a computer, a browser or the router's web interface. And show what the network is doing right now: who's using the internet, how fast, over which connection.

pyinternetbox showed that the router's own API can do all of this. This app brings the everyday part of it to the iPhone, with a handful of advanced settings.

## Who it's for

- **The household admin**: wants to know whether the internet is working, who's connected, how to give a guest the Wi-Fi, and how to stop the kids' tablets at bedtime. Never opens Advanced mode.
- **The enthusiast**: runs a NAS or a Pi-hole, forwards ports, uses WireGuard, wants to see Wi-Fi channels and the fibre signal. Turns Advanced mode on and keeps it on.

## Not goals

- **Long-term history** (days, weeks). The phone can't collect it in the background, and the router keeps 15 to 25 minutes only. pyinternetbox's Prometheus exporter and Grafana dashboards already do this; the app can mention them for those who want it.
- **Notifications in real time**, e.g. "a new device joined". They'd need something running at home around the clock. Best-effort alerts when the app opens, or during background refreshes, are possible (P7, 06).
- **Everything pyinternetbox does.** The app has the everyday features and a handful of advanced ones (D3). The rest, e.g. telephony, custom firewall rules, static routes and the router's logs, stays with pyinternetbox and the router's web page. 05 names every function that's left out.
- **Siri.** *Dropped on 2026-11-23*: no Siri phrases or spoken answers (08 › Q9). Shortcuts and automations are what matters (06).
- **Widgets and Control Center controls.** *Dropped on 2026-11-23*: not worth what they add to build and test (a second program, the widget extension, that shares data and the password with the app). The app's actions can still go on the Action button, or in Control Center through Shortcuts (06).
- **A Mac app of its own.** *Dropped on 2027-01-01* (owner): "our simple router utility app is not one of them", an app that gains from what only a Mac has. A Mac app would be a second platform to build, test, have reviewed and release each time. Macs with Apple silicon run the iPad app instead, from the same App Store page.
- **Remote access without a VPN.** The router can only be reached on the home network; away from home, the app works through the router's WireGuard VPN, which it helps to set up.
- **Changing what pyinternetbox leaves out on purpose**: factory reset, the admin password, the router's own address and DHCP range, web UI upgrades. A mistake there locks people out of their router.
- **Other routers** than Swisscom's Internet Boxes (and Wingo's, which are the same boxes).

## Decisions

Made while planning, on 2026-11-22. To change one, change it here and in the docs it affects.

| # | Decision | Why |
| --- | --- | --- |
| D1 | A **native Swift and SwiftUI** app. pyinternetbox's Python isn't used in the app. | Python on iOS means bundling an interpreter: large, awkward to build, and no help with Shortcuts or the Keychain. pyinternetbox's value is its knowledge of the router, which this spec carries over; the HTTP part is small. A web app in a native shell (e.g. Capacitor) can't check the router's certificate when it's reached by IP address (02 › *TLS*), and can't do Shortcuts well. |
| D2 | **Open source (MIT) and on the App Store.** | Like pyinternetbox. The App Store needs a demo mode (App Review has no Internet Box), a privacy policy and a name without Swisscom's trademarks. |
| D3 | **v1 has the everyday features and a handful of advanced ones**, not everything pyinternetbox does. The advanced ones are behind an **Advanced mode** switch, off by default: Wi-Fi channels and the nearby networks, band steering, DNS servers for devices, the firewall level, UPnP, port forwarding and DMZ, and backups. Everything else, including telephony, is left out. Live metrics are in full (04). *Changed on 2026-11-22: the first plan was everything pyinternetbox does.* | A smaller app is quicker to build and test, and easier to keep in step with pyinternetbox. Few households still use a landline, and the rest of the long tail is rarely needed; pyinternetbox and the router's web page cover it. Everyday users aren't overwhelmed, and enthusiasts get the settings they change most. 05 sorts every function into Everyday, Advanced, Internal or Left out, so a left-out function can be added later. |
| D4 | **Local only.** The app talks straight to the router, at home or through the router's WireGuard VPN. No servers, no accounts, no analytics. | Private by design, nothing to run or pay for, and simple to explain in the App Store's privacy section ("Data Not Collected"). |
| D5 | After v1: **Shortcuts** (actions and automations), **alerts** (new devices, restarts), **iPad**. *Changed on 2026-11-23: Siri, widgets and Control Center were dropped (Not goals). Changed on 2026-12-06: German, French and Italian come with v1 (08). Changed on 2027-01-01: no Mac app of its own (Not goals).* | Asked for. v1's code leaves room for them, e.g. text in string catalogs from day one, and storage and the router client usable outside the screens. |
| D6 | **No third-party dependencies** unless a written reason is added here. | URLSession, Swift Charts, CoreImage (QR codes), Security (Keychain, TLS), App Intents, BackgroundTasks, UserNotifications and MetricKit (crashes, for problem reports) cover everything, with the system's libresolv for the DNS servers in discovery (02). Fewer things to keep up to date and review. The website is built with Zensical, as pyinternetbox's documentation is: a tool that turns its Markdown into pages with search and dark mode, not part of the app (08, 2026-12-10). |
| D7 | **Minimum iOS 18.** Built with the current Xcode and SDK. | Nearly every iPhone in use runs it, and it has the SwiftUI and App Intents features the app needs. Raised only when a feature needs a newer API (08 › Q8). |
| D8 | The router client is a **Swift package, `InternetBoxKit`**, separate from the app, and it also runs on macOS. | The app and its Shortcuts actions use it. On a Mac it can be tested against a real router with `swift test`, and a small command-line tool lets you check endpoints without the simulator. |
| D9 | The Xcode project is **generated with XcodeGen** from `project.yml`. | A short text file instead of a large `.pbxproj`: easy to review, and easy for an AI to change correctly. |
| D10 | **pyinternetbox is the reference.** The Swift requests must match its payloads, which is checked with golden files exported from pyinternetbox (02 › *Testing*). | Its knowledge was hard to win. Matching it mechanically keeps the two projects in step. |
| D11 | The app and the project are called **Netzli**, Swiss German for "little network" (08 › Q1). The repository is `netzli`. *Changed on 2026-11-23: first the working name `ibox-ios`, then pybox.* | Neither "Swisscom" nor "Internet-Box" may appear in the App Store name: they're Swisscom's. Nor may Apple's trademarks, e.g. "Swift". "Works with the Swisscom Internet-Box" can go in the description. |
| D12 | **Units**: speeds in bits per second (Mbit/s), amounts in bytes (MB, GB), decimal (1 GB = 10⁹ bytes). | How internet speeds are sold and how phones count data. |
| D13 | **Problem reports are written on the iPhone and posted by the person**, on GitHub, where the code is (01 › *Reporting a problem*). The app keeps what went wrong and its crashes (MetricKit) on the iPhone, and makes a report of chosen fields from them, with nothing about the home; and, if asked, a file of the router's answers, with personal data replaced. *Added on 2026-12-29, before 1.0 (owner).* | People can give what's needed in a few taps, without looking anything up. No server, so D4 holds, and so does "Data Not Collected": Apple counts what an app sends off the iPhone, and Netzli sends nothing. GitHub needs an account, as any issue does; the owner already works there, and the forms, labels and triage keep the work small (02 › *Issues and contributions*). |

## Supported routers

Every Internet Box runs SoftAtHome's software, with the same API, so Netzli is made for all of them. Newest first:

| Model | Reports itself as | Supported | Tested | Firmware tested |
| --- | --- | :---: | :---: | --- |
| Internet Box 5 Pro | `IB5-P-00` | ✅ | ✅ | 15.21.34 |
| Internet Box 5 | | ✅ | ➖ | |
| Internet Box 4 | `IB4-00` | ✅ | ✅ | 15.21.36 |
| Internet Box 3 | | ✅ | ➖ | |
| Internet Box 2 | `SG2-NP-00` | ✅ | 🟡 | 14.40.10 |
| Wingo's boxes | | ❓ | ➖ | |

- ✅ **Yes.** *Supported*: Netzli is made for it. *Tested*: Netzli has been used on one, to read and to change settings.
- 🟡 **In part.** Netzli has been used on one, but not for everything: see below.
- ➖ **Not yet.** Nobody has tried Netzli on one. It's expected to work, as it runs the same software.
- ❓ **Unknown.** It may need changes in Netzli.

*Reports itself as* is the router's `ProductClass` (`devices.info`), for the models seen so far. The hardware of each is on pyinternetbox's [models page](https://oregonpillow.github.io/pyinternetbox/reference/models/).

The app doesn't assume a model. It finds out what the router has (bands, guest access points, fibre or DSL, WireGuard, WLAN-Boxes) and shows only what's there: 02 › *Capabilities*. What differs:

- **Internet Box 5 Pro**: Netzli's test router since December 2026, used with it every day, to read and to change settings, and with pyinternetbox's tests. Fibre; 2.4, 5 and 6 GHz (Wi-Fi 7), with radios and access points of other names (`rad6g0`, `vap6g0priv`). Its 6 GHz network has settings of its own, and its Wi-Fi switch takes `TempEnable` (03 › *Quirks to keep*).
- **Internet Box 5**: Wi-Fi 7 on 2.4 and 5 GHz. Copper (DSL) or fibre: the internet interface differs (04 › *DSL lines*).
- **Internet Box 4**: Netzli's first test router, which most of this specification's measurements come from. Fibre (`veip0`), 2.4 and 5 GHz, a 10 Gbit/s port (`ETH4`).
- **Internet Box 3**: copper (DSL) or fibre: the internet interface differs (04 › *DSL lines*).
- **Internet Box 2**: tested with Netzli's onboarding and reads, though not on every screen. Plain HTTP only: the app finds it over HTTP and says the connection isn't encrypted (02 › *Discovery*, *Plain HTTP*). No LEDs, temperatures, WireGuard or fibre port; ports `ETH0` to `ETH3`; `wifi0_bcm` is 2.4 GHz (03 › *Base*).
- **Wingo's boxes**: the Internet Box 3 and 4, with Wingo's firmware. Login, the certificate and the default host name need checking (08 › H13).

## Glossary

| Term | Meaning |
| --- | --- |
| **Router** | The Internet Box. The UI says "router" or "Internet-Box". |
| **Session, context ID** | What login returns. Sent with every request until it ends (after 10 minutes without requests, a restart or a logout). |
| **sysbus, `/ws`** | The two ways to call the router's functions (03 › *Requests*). |
| **NeMo, interface** | The router's network interfaces: `veip0` (fibre), `bridge` (home network), `wl0`/`wl1` (Wi-Fi access points), `wlguest2` (guest Wi-Fi), `wifi0_bcm` (a radio), `ETH0` to `ETH4` (ports). An Internet Box 5 Pro's are `vap5g0priv`, `vap2g0guest` and `rad5g0`. |
| **MIBs** | Groups of an interface's settings, e.g. `wlanvap` (access points) and `wlanradio` (radios). |
| **Access point, radio** | A radio (`wifi0_bcm`) serves one band. Access points (`wl0`, `wlguest2`) are the networks on it: main and guest share the radio. |
| **Station** | A device connected to a Wi-Fi access point. |
| **Event log** | Recent history the router keeps: traffic of the internet connection, of each port and each Wi-Fi device (04). |
| **Event channel** | A subscription to the router's live events, read by long polling (03). |
| **ToD schedule** | "Time of Day": when a device's internet access is blocked (*Internet blocking*, 01). |
| **MST** | "Max Surf Time": a device's daily internet time limit. |
| **DMZ, port forwarding** | Ways to let the internet reach a device at home (firewall). |
| **WLAN-Box** | Swisscom's Wi-Fi extenders (mesh). |
| **Everyday, Advanced** | The two levels of the app's UI (D3). |
| **Left out** | pyinternetbox functions the app doesn't have (D3, 05). |
| **Disruptive** | A change that cuts the internet or Wi-Fi for others, e.g. a restart. pyinternetbox labels those methods `@disruptive`. |
