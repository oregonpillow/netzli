# 08 · Open questions

Decisions for the project's owner, things to check on a router or an iPhone, and risks. When something is settled, write the answer here with the date, and change the docs it affects.

## Decisions

The owner answered Q1 to Q9 on 2026-11-23. To change one, change it here, with the date, and in the docs it affects.

| # | Question | Decision | Notes, and what's left to do |
| --- | --- | --- | --- |
| Q1 | **The App Store name** | **Netzli**, also the project's name (D11) | Swiss German for "little network". Chosen on 2026-11-23 instead of *pybox*, which hints at Python and is already used, and *swiftbox*: Swift is Apple's trademark, and Apple's guidelines don't allow its trademarks in product names. A quick web search found nothing else called Netzli. Before P5, check the name in App Store Connect, which needs a unique one, and in the trademark registers (Swissreg, EUIPO). Create the app record early to hold it. If the exact name is taken, the store name can be longer, e.g. "Netzli: Home Network", while the name under the icon stays "Netzli". |
| Q2 | **Developer account and identifiers** | The owner's **personal** (individual) account | The App Store shows the account holder's name as the seller. The bundle ID is still to choose, before P5; it can't change after release. Proposal: `io.github.oregonpillow.netzli`, after pyinternetbox's docs site. Placeholders until then (07 › P0.1). |
| Q3 | **Your employer** | Fine. Commits will use a personal email. | Set `git config user.email` in this repository **before the first commit**: commits keep the address they were made with. |
| Q4 | **Fibre signal words** | As proposed | For the received optical power: "Good" from −8 to −24 dBm, "Fair" from −24 to −27 dBm, "Weak" below −27 dBm (Home alert), "Too strong" above −8 dBm. XGS-PON receivers work to about −28 dBm; the tested box receives −17.6 dBm. The web interface shows the value as it is (`SFP_RxPower / 1e3` and "dBm" in its code), without colours or limits (checked on 2026-11-24), so these words stand. |
| Q5 | **Wi-Fi signal words** | As proposed | "Excellent" from −55 dBm up, "Good" to −67, "Fair" to −75, "Weak" below −75 dBm. |
| Q6 | **Price** | As proposed | Free, without in-app purchases, like pyinternetbox. |
| Q7 | **Router health words** | As proposed | "Busy" when the CPU is above 80 % for a minute; "Hot" when thermal mitigation is on (`mitigation.status` isn't `Disabled`) or a sensor is above 85 °C, otherwise "Normal". The tested box shows 37 to 59 °C at rest. |
| Q8 | **Minimum iOS** | **iOS 18** for now (D7) | Check again at the start of P6: iOS 27's `LongRunningIntent` would make the speed test action simpler (06 › *Speed test*). |
| Q9 | **Advanced actions in Shortcuts** | They **refuse to run while Advanced mode is off**, with "Turn on Advanced mode in the app to use this." And **no Siri**: Shortcuts and automations are a must, Siri isn't. | 06 › *Advanced*, *No Siri*; 00 › *Not goals*. |

## Checks on a router and an iPhone

Things nobody has measured yet. Most take a few minutes with `ibox-probe` (02 › *Testing*) on a Mac at home. Write the answer, the date and the model and firmware under each, and change 03 or 04 if it changes what they say.

### The router's API (P0)

- **H1 · How many sessions at once?** Log in again and again without logging out. Does the router refuse new logins, or end the oldest sessions? After how many? Log out every session afterwards. *Why*: the app's screens, its actions and background refresh, and pyinternetbox's exporter each have their own session (02 › *Session*, 06 › *RouterAccess*).
  - *Answer (2026-11-23, IB4-00, 15.21.36, `ibox-probe sessions --count 50`)*: no limit up to 50. 50 logins as `admin`, with the application name `netzli`, all stayed valid at the same time (each checked after every new login), with the groups `http,admin`. Logging out of the last one left the other 49 valid; then all were logged out. Not tried beyond 50.
- **H2 · A wrong password.** The exact answer (HTTP status, body, cookie): an agent may send **one** wrong password to see it. And does the router lock the account, or slow down, after several wrong passwords in a row? How many, and for how long? **Owner only**: at most 5 in a row, then check that the right password still works. *Why*: the message on the password screen (03 › *Login*), and how careful `RouterAccess` must be.
  - *Answer, the agent's part (2026-11-23, IB4-00, 15.21.36, `ibox-probe wrong-password`)*: HTTP 401, `Content-Type: application/x-sah-ws-4-call+json`, no `Set-Cookie`, and the body `{"status": 1, "data": {}}`. The right password worked straight after. The agent's checks made 2 failed logins that day: this one, and one by mistake during H3. `FakeRouter` in the tests answers the same way.
  - *Answer, the owner's part (reported on 2026-11-24, IB4-00, 15.21.36, in the web interface)*: after 5 wrong passwords in a row, the web interface says "Too many incorrect login attempts. Login is blocked for 15 Seconds" and turns off its password field for that long. Its code (`processLogin` in its `core.min.js`) reads the wait from the login answer: a refused login whose answer has `errors` with `waittime` in the first one is blocked for that many seconds; one without `errors` is a wrong password (as above). So the app tells the two apart the same way (03 › *Login*).
  - *Still open, nice to know*: the blocked answer's HTTP status and the rest of its body; whether the block refuses the right password too; whether the wait grows after more wrong passwords. The app works either way, as it reads the wait from the answer. **[owner]** To see them: open the browser's developer tools (*Network*) before trying the wrong passwords in the web interface, and copy the answer (not the request) of the last `/ws` request, the one that shows the message. Within the 15 s, run `swift run ibox-probe capabilities` in `Packages/InternetBoxKit`: it logs in with the right password, from `IB_PASSWORD`.
- **H3 · Internet counters without a password.** Does `NeMo/Intf/veip0:getNetDevStats` answer without a session? pyinternetbox's `without-password.md` says so, but the method logs in (02 › *Tools and pyinternetbox*). Fix whichever is wrong, and 04 › *Sources* (S2).
  - *Answer (2026-11-23, IB4-00, 15.21.36, `ibox-probe call sysbus.net_dev_stats --without-password`)*: no. HTTP 401 and `{"status": null, "errors": [{"error": 13, "description": "Permission denied", "info": "NeMo/Intf/veip0"}]}`. The method is right and `without-password.md` is wrong: a fix is proposed to the owner (02 › *Tools and pyinternetbox*). 03 › *Without a password* and 04's S2 say so now.

### Restarts (P3)

- **H4 · A restart from the app's side.** After `nmc.reboot`: how long until `DeviceInfo:get` answers, until login works, and until the internet is up again (`nmc.wan_status`)? Is the old session gone? *Why*: the "Restarting…" screen and its "about 3 minutes" (01 › *Router*).

### Live metrics (P2)

- **H5 · Load.** 04 › *Load on the router*: Live open on *Fast* for 10 minutes, compared with Live closed. The goal: at most +0.3 load and +5 points of CPU.
- **H6 · `cpu` events.** How often does the router push them: on a timer, or when the load changes? *Why*: Live's CPU chart (04, S8).
- **H7 · How long an event poll waits.** Without events, how long until `get_events` answers? How long does the channel stay open when nobody polls it? pyinternetbox's docstring says about 30 s and about 10 s. *Why*: the poll's own timeout of 45 s (02 › *Session*), and how soon to poll again (03 › *Event channels*).
- **H8 · Usage totals (S13).** Which way is `Rx`: the device's download, or the router's? How often do `Last1Day`, `Last1Week` and `Last1Month` change? Do wired devices ever get them? *Why*: Live › Usage (04 › *Directions*).
- **H9 · The `bridge` counters (S4).** Do they include Wi-Fi traffic, traffic between devices at home, the guest network? Compare with the sum of the ports and access points. *Why*: whether 04 can use them, and how to label them.
- **H10 · Station counters after a reconnect (S7).** Do they start from 0 when a device reconnects, or moves between 2.4 and 5 GHz? Do S6's carry on? The owner reconnects a device when the agent asks. *Why*: counter resets (04 › *From counters to speeds*).
- **H11 · Guest Wi-Fi devices' history.** Does `events.log(mac)` (S6) have samples for a device on the guest network? *Why*: the only traffic data for a guest device in v1 (04 › *Guest Wi-Fi*).

### Other routers (P5)

- **H12 · DSL.** On an Internet Box 3 or 5 with a DSL line: the internet interface's name, the keys in `devices.network_xt`, whether its `getNetDevStats` works, and what `nmc.wan_status` says (04 › *DSL lines*).
- **H13 · Wingo.** On a Wingo box: the certificate's name and issuer, the user name for login, the default host name, and whether discovery finds it (00 › *Supported routers*, 02 › *TLS*).
- **H14 · Internet Box 5 and 5 Pro.** Whether `wifi.set_enabled` needs `TempEnable`; the 6 GHz radio's and access point's names (00, 03 › *Quirks to keep*).
- **H15 · WLAN-Boxes.** How devices behind a WLAN-Box show in `devices.summary` (interface, band), and whether any live data about them exists (04 › *Wired devices*).

### iOS (P1, P6, P7)

- **H16 · App Transport Security.** Does HTTPS to the router's IP address, with the certificate check of 02 › *TLS*, work without `NSAllowsLocalNetworking`? Keep the key only if it's needed.
- **H17 · Through the VPN.** With the router's WireGuard VPN on and mobile data: does the app reach the router at its saved address, does the certificate check pass, does `internetbox.swisscom.ch` resolve, and does iOS ask for the Local Network permission? (Apple's note TN3179 says a VPN isn't a local network.)
- **H18 · Rotating private Wi-Fi addresses.** With the iPhone's private Wi-Fi address set to *Rotating*: does *This iPhone* still find itself (it matches by IP address, 02 › *This iPhone*)? How do such devices look in the device list over a few weeks?
- **H19 · The speed test action** before iOS 27: does an action with `openAppWhenRun` return its result to Shortcuts after about a minute (06 › *Speed test*)?
- **H20 · Background refresh in practice.** How often does iOS run the app's refresh in a normal week? Write it down, and tune the alerts' text (06 › *Alerts*).

## Risks

| Risk | What could happen | What the spec does about it |
| --- | --- | --- |
| **A firmware update changes the API** | Swisscom updates routers by itself. Fields or functions may change or disappear. | Lenient decoding (02); a 404 hides a feature instead of breaking a screen; capabilities refreshed when the firmware changes; E2E tests to run after each update; `ibox-probe call` output for bug reports. |
| **App Review** | Rejected: no router to test with; trademarks; "a private API". | Demo mode with every feature (01); no Swisscom name or logo in the name or icon; review notes explain that the API is the router's own, used like its web interface. |
| **Swisscom objects** | A trademark complaint, or a request to remove the app. | A neutral name; "Not affiliated with Swisscom" in the app and the store; Q3 first. |
| **Too much load on the router** | Live slows the router down. | Polling only what's on screen; at most 3 requests at once; paces; the load test (H5). |
| **Too many sessions** | The app, its actions, background refresh and other tools together exceed the router's limit, and logins fail. | Log out after every short job and in the background (02, 06). The Internet Box 4 allowed 50 sessions at once (H1). |
| **A change locks people out** | DNS servers for devices that don't answer, a DMZ that exposes a device, Wi-Fi off from the only iPhone. | Questions before disruptive changes, the *This iPhone* warning, read-back (01 › *Safety*); warnings under the DNS servers and the DMZ (01); dangerous settings left out on purpose (00 › *Not goals*, D3). |
| **The router's password on the phone** | A stolen or shared iPhone gives access to the router. | Keychain, this device only, not in backups (02); optional app lock; actions that change something need an unlocked iPhone (06). |
| **An agent changes the real router** | A test or a probe turns Wi-Fi off or restarts the router while someone needs it. | Agents only read (07 › *Who does what*); `IB_E2E_WRITES` and `IB_E2E_DISRUPTIVE` are never set for them; `ibox-probe` refuses changes without `--allow-writes` (AGENTS). |
| **The app and pyinternetbox drift apart** | A fix in one isn't in the other. | Golden requests and the catalog generated from a recorded pyinternetbox commit, checked in CI (07 › P0.2). New router functions go into pyinternetbox first (AGENTS). |
| **The size of the job** | About 100 router functions (05 › *Totals*) and many screens. | Only the everyday features and a handful of advanced ones (D3); phases that each end with something that runs (07); the long tail is left to pyinternetbox and the router's web page. |

## Decided during implementation

Small decisions made along the way, so they're not made twice. Big ones go into 00 › *Decisions*.

| Date | Question | Decision | Docs changed |
| --- | --- | --- | --- |
| 2026-11-22 | Where does the generator of 05 live? | In this repository, `tools/gen_feature_catalog.py`, reading a pyinternetbox checkout. Its map of tiers and screens is about the app, not the library. | 02, 05 |
| 2026-11-22 | What's in v1, now that it's no longer everything pyinternetbox does (D3)? | Telephony and WPS are left out. The Wi-Fi schedule is Everyday. The whole Security section is Advanced: firewall levels, UPnP, port forwarding and DMZ. Whether a VPN device may reach devices at home is Everyday. The Router explorer and the *Get router data* action are dropped. | 00 to 08, README, AGENTS |
| 2026-11-23 | Widgets and Control Center? | Dropped. With no extension, the actions live in the app, and there's no shared framework, App Group or Keychain access group. Alerts stay (P7); the Action button and Control Center can still run the app's actions through Shortcuts. | 00, 02, 06 (renamed `06-shortcuts-alerts.md`), 07, 08, README |
| 2026-11-23 | What does the *Block internet* switch do? (owner) | It matches the router (`devices.block`). A device without a schedule of its own gets *Block internet*, which blocks it all week until turned off. A device with one gets *Parental controls* (the schedule on or off), and *Right now* overrides that end by themselves. | 01, 03, 05, 06, 07 |
| 2026-11-23 | Live speeds for guest Wi-Fi devices? (owner) | Not in v1: pyinternetbox's `wifi.station_stats` can't address the guest access points. The guest network's total stays. | 01, 04, 05, 08 › H11 |
| 2026-11-23 | Visual design? (owner) | Stock iOS (01 › *Look*). A placeholder icon until the owner has one. | 01, 07 |
| 2026-11-23 | What may agents do with the real router? (owner) | Read, with `IB_PASSWORD` set on the owner's Mac at home. Changes, physical iPhones, the VPN and accounts are the owner's, marked **[owner]** in 07. | 02, 07, 08, AGENTS |
| 2026-11-23 | Where do the golden-request and fixture scripts live? | In this repository's `tools/`, like the generator of 05, run in pyinternetbox's environment. They cover only the functions in the app. Fixtures go into `DemoRouter`'s resources, one file per model, keyed by request, without secret results or event channels. | 02, 05, 07 |
| 2026-11-23 | Deep links? | None: the app has no URL scheme. Notifications and *Open device* use the app's own navigation. A URL that starts a speed test could be opened by any web page. | 02, 06 |
| 2026-11-23 | Asking for only new samples of an event log (`since`)? | Not in v1: pyinternetbox's `events.log` doesn't send it. The engine reads the whole log again. | 04 › *The engine*, 08 › *Ideas for later* |
| 2026-11-23 | What does the golden file record about calls and answers? | Each call has `auth`: whether pyinternetbox sent it with the session. Answers are the router's JSON as text, or `{"http_status", "body"}` for an HTTP error; `error` is the text of Python's `ValueError`. Cases are named after the Python call, with a note where a method has several. The export is the same on every run (sorted keys, `time.sleep` patched, the full commit), so CI can compare it. | 02 › *Testing* |
| 2026-11-23 | How do typed models decode, and in which order are an answer's objects read? | `init(json:)` from a `JSONValue`, which can't fail, and `Codable` for the cache; `RouterAnswer.decode(_:)` stays for strict decoding. Where Python goes through an object in the router's order, Swift sorts the keys. The golden answers have sorted keys, so both agree. | 02 › *The API groups* |
| 2026-11-23 | Login details? | The application name is `netzli`, not pyinternetbox's `webui`; the router treats it the same (H1). A connection without a password throws `wrongPassword` when it needs a session, without asking the router. An answer with `errors` is `rejected`, also with HTTP 200. | 03 › *Login* |
| 2026-11-23 | Placeholder identifiers, local settings? | Bundle IDs `com.example.netzli`, `….tests` and `….uitests` until Q2. `App/Config/Netzli.xcconfig` includes `Local.xcconfig` if it's there (not committed), for the signing team and a bundle ID of one's own. A hand-written Info.plist, with the keys Xcode generates added. iPhone only until P8. `-demo` starts the app in demo mode. | 02 › *Repository layout*, README |
| 2026-11-23 | Code style? | swift-format with `.swift-format` (4 spaces, lines of 120), `lint --strict` in CI; the generator writes `FunctionCatalog.swift` already formatted. ruff with lines of 140 for `tools/`, also in CI. | 02 › *CI*, README |
| 2026-11-23 | Where do discovery's DNS servers come from? | The system's resolver: `res_9_getservers` in libresolv, through a module map (`CResolv`). It's part of Apple's SDK, so not a dependency (D6). Discovery tries the name first, then every guessed address at once; the first Internet Box in the order of the list wins. Found on the way: public DNS servers know `internetbox.swisscom.ch` (Swisscom's public address, where the router answers too), so P1's check of guessing needs a DNS server that blocks the name. | 00 › D6, 02 › *Discovery*, 07 › P1 |
| 2026-11-23 | How do the capabilities find the line and 6 GHz, and when does the probe fail? | The line's kind from `LinkType` (the DSL names are a guess until H12), its interface by the rule in 04 › *DSL lines*. 6 GHz only for the router's own access points, or `wifi.ssid()` entries with `HasLocalBSS`. A 404, or a 401 after a new login, marks a function missing; other refusals leave the capability out; no connection, a refused login or a failed certificate check fail the probe. Probed again when the firmware changes, or after a day. | 02 › *Capabilities*, 04 › *DSL lines* |
| 2026-11-23 | What else does a fixture entry hold? | `auth` in each call: without the session the router answers some calls with less (`nmc.wan_status`). A request takes the entry sent the same way, else the other one. Refusals are kept as `error`, with the HTTP status and reasons. All entries are anonymized together, calls too, but not the function's name or `source`. | 02 › *Demo*, 07 › P0.5 |
| 2026-11-23 | Which personal data is replaced? | `tools/anonymize.py`'s 9 rules, the same in `Anonymizer.swift`. Private IPv4 addresses stay. So do the names the router gives devices itself (in Names with the source `default` or `dil`: "Device", "Device-11", model names), as calls use them (`Devices.Device.HGW`). User agents are replaced: they show what apps a household uses; and so are Wi-Fi NAS identifiers, sent over the air. Accepted: generic names such as "iPhone" are replaced inside model names too. | 02 › *Tools and pyinternetbox*, 07 › P0.5 |
| 2026-11-23 | How does the capture keep the fixture safe and usable? | It fails, and writes only a `<model>.local.json` that git ignores, if anything personal is left, or if replacing personal data changed a call other than in its arguments, MAC addresses and UUIDs. It lists the text it left that may be a name, for the owner's review. | 02 › *Tools and pyinternetbox* |
| 2026-11-23 | Schedules that can't be recorded? | The owner set a schedule and a time limit on a test device for the capture. The agent wrote two more by hand, from the recorded schedule with the most periods, on connected devices without a schedule: one blocked by its schedule now, one allowed by an override that lasts. The list of all schedules gets both, and is marked hand-written too. | 07 › P0.5 |
| 2026-11-23 | `ibox-probe`'s commands? | `info`, `call` (`--arg`, `--record`, `--without-password`, `--allow-writes`), `capabilities`, `functions`, `discover`, `sessions`, `wrong-password`. `call` refuses functions with a secret result, and exits with 1 when the router refuses. | 02 › *Testing* |
| 2026-11-23 | How does `DemoRouter` tell reads from changes? | By the method (`get…`, `_get…`, `list…`, and a list checked against every golden case); downloads read, uploads change. Until P3.6 it answers recorded reads only; anything else is `notAvailable`. | 02 › *Demo* |
| 2026-11-23 | Which CI runner? | GitHub's macOS runner with Xcode 27.2 (`runs-on: xcode-27`, then `xcode-select`), an iPhone 17 simulator with iOS 27.2, warnings as errors. The generated-files check runs on Linux, which costs less. | 02 › *CI* |
| 2026-11-24 | How does the app tell logins blocked after too many wrong passwords (H2) from a wrong password? | Like the web interface: a refused login whose first error has `waittime` is blocked for that many seconds, whatever the HTTP status (`RouterError.loginBlocked(seconds:)`); one without `errors` is a wrong password. A block never marks the profile "password needed". Built with the password check, in P1.2. | 01, 02, 03, 06, 07 |
| 2026-11-24 | How careful is the connection with logins? | It sends a refused password only once: after `wrongPassword` it throws that again without asking the router, so retries, refreshes and Shortcuts can't use up the 5 tries. A new password takes a new connection. After `loginBlocked` it sends no login until the wait is over, and throws `loginBlocked` with the seconds left. | 02 › *Session* |
| 2026-11-24 | When is the internet working? | The web interface's rule (`hasInternetConnection` in its code): the link is up, and the connection `Bound` or `Connected`, or `Renewing` with DHCP, unless its address is 0.0.0.0. On fibre that's 01's "Bound". `WANStatus.isConnected`. | 01 › *Home* |
| 2026-11-24 | How long is the guest Wi-Fi on? | The router gives the timer's length, not the time left, so the guest card says "Turns off after 3 h", or "Stays on". The guest access point's `LastStatusChangeTimeStamp` might tell when it was turned on, and so the time left; that's unchecked, as checking needs the guest Wi-Fi turned on with a timer (**[owner]**). | 01 › *Wi-Fi*, 03 › *Quirks to keep*, 05, 06 |
| 2026-11-24 | What do the typed models of P1 decide? | Memory in use leaves out cached and buffered memory. The boot history's cause: a firmware update when the start before shut down with `Upgrade`; otherwise a power cut (`POR`), a restart with the reason the start before recorded (`NMC`), or the router restarting itself (`Watchdog`). Models show as product names ("Internet-Box 4" for `IB4-…`). A device's Wi-Fi details only while it's connected over Wi-Fi; IPv6 addresses with global ones first. IP address conflicts as `{"<address>": [MAC, …]}`, the web interface's reading, unseen so far. Light names are checked: only Status and Wireless. | 03 › *Quirks to keep* |

## Ideas for later

Not planned. Write down who asked for an idea, and why, when adding one.

- **A view without the password**, for others in the household: whether the internet works, the fibre signal, the Wi-Fi status, IP address conflicts. Everything 05 marks "Auth: no".
- **Widgets and Control Center controls**, if people miss them (dropped on 2026-11-23, 00 › *Not goals*): the internet status and speed, the guest Wi-Fi with a switch, a device's internet. They'd need a widget extension, an App Group for the data (02 › *The app*, `Storage`) and a Keychain access group for the password. A guest Wi-Fi QR code widget, e.g. for a kitchen iPad, would put the guest password on a screen, so it would have to be a deliberate choice.
- **More advanced settings**, when people ask for them, e.g. static routes or DynDNS: move the functions out of *Left out* in 05's map (05 › *Totals*).
- **A Router explorer**: every read function and its raw answer, for the curious and for bug reports. Dropped from v1 with D3.
- **A network map** from `devices.topology` (left out for now): WLAN-Boxes, switches and the devices behind them.
- **Data from WLAN-Boxes**, once pyinternetbox can read them (`SSW:execAPI` in its MISSING_ENDPOINTS).
- **Live speeds of guest Wi-Fi devices**: pyinternetbox's `wifi.station_stats` taking an access point's name (`wlguest2`), then S7 for the guest access points (04 › *Guest Wi-Fi*). Left out of v1 by the owner on 2026-11-23.
- **Fewer samples from event logs**: `since` for `events.log` in pyinternetbox, if the load test (H5) shows that reading whole logs again matters.
- **Devices in Spotlight** (`IndexedEntity`): type a device's name in Spotlight to open it.
- **"Anna's phone is home"**: an alert when a chosen device connects. Limited by background refresh (H20).
- **Exporting** what Live has gathered, as CSV.
- **An Apple Watch complication** for the internet status.


