# 07 · Roadmap

How to build the app, one phase at a time. **v1, the first App Store release, is P0 to P5**, in that order, **with P9's languages and P10's reports before P5.8** (08, 2026-12-06 and 2026-12-29). P6 to P8 come after, in any order, except that P7 builds on P6's `RouterAccess`.

## How to work a phase

1. Read [AGENTS.md](https://github.com/oregonpillow/netzli/blob/main/AGENTS.md) and the docs the phase names.
2. Work through its checklist. Tick each item in this file when it's done, in the same change.
3. For every router function you port, in the same change:
    - the Swift function, ported from the Python method (AGENTS › *The reference implementation*);
    - its entry in `FunctionRegistry`, and its golden cases passing (02 › *Testing*);
    - a typed model with a decoder test, if a screen shows it;
    - an answer in `DemoRouter`.
4. Stop when every point of *Done when* is true, for review. Don't start the next phase in the same change.
5. Write down what you learned: router behaviour in 03 or 04, answers in 08, and your own decisions in 08 › *Decided during implementation*.

**Which functions a phase ports**: 05 says for each function its tier and screen. A phase ports the functions of the screens it builds. From P4 on, every function 05 puts in the app must be there. Left-out functions aren't ported (D3).

| Phase | Ends with | Main docs |
| --- | --- | --- |
| P0 · Foundations | The router client talks to a real router; `ibox-probe info` works; CI is green | 02, 03 |
| P1 · Read-only app | Onboarding, Home, Devices, Wi-Fi and More, all reading; demo mode | 01, 02 |
| P2 · Live | Live tab, live speeds of devices and ports, router health | 04 |
| P3 · Everyday controls | Every Everyday change, with questions and read-back | 01 › *Safety*, 05 |
| P4 · Advanced mode | The handful of Advanced features; every function 05 puts in the app | 01, 05 |
| P5 · Release | Accessibility, polish, App Store: **v1.0** | 02 › *Release*, 08 |
| P6 · Shortcuts | Actions and automations; no Siri | 06 |
| P7 · Alerts | Background refresh; alerts for new devices, restarts, IP address conflicts and a new public IP address | 06 |
| P8 · iPad and Mac | Sidebar layouts; a Mac app | below |
| P9 · German, French, Italian | Translated app, actions and App Store page | 01 › *Accessibility and languages* |
| P10 · Reports and contributions | *Report a problem* in the app; GitHub's forms and triage; help for contributors | 01 › *Reporting a problem*, 02 › *Problem reports*, *Issues and contributions* |

## Who does what

An agent does every step that isn't marked **[owner]**. It may read from the owner's router: with `IB_PASSWORD` set, reading is fine, and changing settings isn't (AGENTS › *Rules*). **[owner]** marks what only the project's owner can do: change the real router's settings (the E2E tests with `IB_E2E_WRITES=1`), use a physical iPhone, the VPN or mobile data, use the Apple and GitHub accounts, and judge things such as captured data before it's published. The agent prepares those steps (the code, the tests, and exact instructions in its summary), and the owner does them during review. Their answers go into the docs like any other.

## P0 · Foundations

The groundwork: project, CI, the router client's core, and the tools that keep it in step with pyinternetbox. No real screens yet.

- [x] **P0.0 Before the first agent [owner]**:
    - A GitHub repository, `oregonpillow/netzli`, with this spec as its first commit. Agents work in branches or pull requests; CI runs there.
    - Select Xcode: `sudo xcode-select -s /Applications/Xcode-27.2.0.app/Contents/Developer`. Xcode 27.2 (Swift 6.4) and the iOS 18.6 and 26.2 simulators are installed; `swift-format` comes with Xcode (`xcrun swift-format`).
    - `brew install xcodegen`.
    - `uv sync` in `../pyinternetbox`: the scripts in `tools/` run in its environment.
    - `IB_PASSWORD` in the agent's environment, for reading from the router; it's set already. `IB_HOSTNAME` is optional and defaults to `https://internetbox.swisscom.ch`, as in pyinternetbox. `IB_E2E_WRITES` and `IB_E2E_DISRUPTIVE` are never set for an agent.
    - From P1.12 on: a signing team in Xcode, to run the app on an iPhone. The simulator needs none.
- [x] **P0.1 Project.** `project.yml` with the app target and its unit and UI test targets. `Packages/InternetBoxKit` with the targets of 02 › *Repository layout*. Placeholder bundle IDs until 08 › Q2 is decided. `.gitignore`, a swift-format configuration, and a *Building* section in README. The app shows a placeholder screen.
- [x] **P0.2 CI** as in 02 › *CI*. A second job checks out pyinternetbox at the commit recorded in `Fixtures/golden-requests.json`, sets it up with `uv sync`, runs `tools/export_golden_requests.py` and `tools/gen_feature_catalog.py` (P0.3, P0.4), and `tools/anonymize.py --write-sample` (P0.5), and fails if anything they write differs from what's committed.
- [x] **P0.3 Golden requests**: `tools/export_golden_requests.py` in this repository, run in pyinternetbox's environment like the generator of 05.
    - It covers every function 05 puts in the app: it imports the generator's map, so the two lists can't differ. Left-out functions get no cases.
    - It replaces the session with a recorder that answers from a script, and calls each method with sample arguments.
    - At least one case per function; more where a method branches, e.g. `wifi.set_guest_enabled` on and off, `scheduler.set_device_schedule` with a period across Sunday midnight, `devices.block` with and without a schedule, `wifi.set_network` on one band and on both.
    - Methods that use an answer get one written into the case by hand: the smallest answer the method accepts. E.g. the access points for `wifi.set_network`, `{"status": null}` for its `setWLANConfig` (anything else is refused), the schedule for `devices.block`, a device list for `devices.summary`, a page with `restore-success` for `nmc.restore`. Only calls whose answer the method passes on unread get `{"status": true}`.
    - Cases for the input checks that fail, with the `ValueError` text.
    - No waiting: patch `time.sleep`.
    - It writes `Fixtures/golden-requests.json` (the format is in 02 › *Testing*), with pyinternetbox's commit.
- [x] **P0.4 Function catalog in Swift.** Extend `tools/gen_feature_catalog.py` to also write `Packages/InternetBoxKit/Sources/InternetBoxKit/Generated/FunctionCatalog.swift`: each function's name, group, signature (parameter names, types, defaults), action, secret result, password needed, tier, screen, question (the app's wording), when to ask, and what to read back (the text, and the functions it names). The condition as data where it's simple (always; when a Boolean argument is true or false), and as a named rule for the other one (`scheduler.set_wifi_schedule`: on, with off periods) implemented by hand. Only the functions in the app, not the left-out ones.
- [x] **P0.5 Fixtures**: `tools/capture_fixtures.py` in this repository, run in pyinternetbox's environment against the real router (reads only).
    - It records every request and its answer, and calls every read function 05 puts in the app, **except** those with a secret result (`nmc.backup`) and the event channel (`events.open_channel`, `poll`, `subscribe`, `unsubscribe`).
    - Functions with arguments are called for each value the router has: each access point (`wifi.station_stats`), radio (`wifi.radio`) and port (`lan.ethernet_port`, `events.log("ETH<n>")`); each Wi-Fi device (`events.log`); each device with a schedule (`scheduler.device_schedule`) or a time limit (`mst.config`, `mst.stats`); both pools (`dhcp.static_leases`); each WireGuard client (`wireguard.client_status`).
    - It writes one file per router model, `Packages/InternetBoxKit/Sources/DemoRouter/Resources/Fixtures/IB4-00.json`: the model, firmware and date, and a list of `{"function", "arguments", "call": {"verb", "path", "body", "auth"}, "answer"}`. A request finds its answer by its call (path, and body by JSON equality), so a function can have one answer per argument. `auth` says whether the call was sent with the session: without it the router can answer the same call with less (`nmc.wan_status` leaves out the addresses), so a request takes the answer recorded the same way if there is one.
    - It replaces personal data consistently, so the same MAC address gets the same stand-in everywhere: MAC addresses, public IP addresses, serial numbers and other IDs, device and network names, keys, user agents, and everything `hide_secrets` finds (the rules: 02 › *Tools and pyinternetbox*). Private IP addresses stay: they're the same in many homes.
    - Some answers can't be recorded from the router as it usually is: it had no schedule with blocked periods, no override and no time limit in use (2026-11-23). For the capture, **[owner]** set up a schedule (blocked from 22:00 to midnight every day) and a daily time limit (15 minutes) on a test device. The two that remain are written by hand, from the recorded schedule, and marked `"source": "hand-written"`: a device blocked by its schedule right now, and an override that lasts. **[owner]** Remove the test device's schedule and time limit once the fixture is committed. *Done 2026-11-24.*
    - An agent runs it on the Internet Box 4. **[owner]** Review the output before it's committed: it goes into a public repository. *Recorded and reviewed on 2026-11-23: 127 answers of 50 functions.*
- [x] **P0.6 Core types**: `JSONValue`, `RouterCall`, `RouterAnswer`, `RouterError`, `RouterConnection`, `ScriptedConnection`, `RecordingConnection` (02 › *InternetBoxKit*).
- [x] **P0.7 HTTP connection**: `HTTPRouterConnection` with both request forms, login and logout with the cookie by hand, one new login after a 401 (logging out the refused session first), calls without a password, the limits and timeouts (long polls outside the limit), file download and upload, and the certificate checks with the pin (02 › *Talking to the router*, 03). Tests with a stubbed `URLProtocol`: a login without a cookie fails; a 401 logs out, logs in again once and resends; a second 401 is `notPermitted`; a 404 is `notAvailable`; errors that come with HTTP 200 are found; two requests at once log in once; a waiting long poll doesn't hold up 3 other requests.
- [x] **P0.8 Discovery and capabilities** (02 › *Discovery*, *Capabilities*), with tests for the address guessing.
- [x] **P0.9 Registry and golden tests**: `FunctionRegistry` (02 › *The API groups*), a test that runs every golden case whose function is registered, and a parity test that lists the functions of the catalog not registered yet. Until P4 the list may shrink but never grow; in P4 it must become empty.
- [x] **P0.10 First functions**, those discovery and capabilities need (02 › *Capabilities*): `devices.info`, `nmc.status`, `nmc.wan_status`, `sysbus.mibs`, `devices.network_xt`, `devices.get`, `devices.summary`, `wifi.summary` (with the internal `_access_points` helper), `wifi.ssid`, `lan.ethernet_port`, `wireguard.app_status`.
- [x] **P0.11 `ibox-probe`** (02 › *Testing*): `info`, `call <group.function> --arg name=value`, `--record FILE`. It reads `IB_PASSWORD` and `IB_HOSTNAME` (with pyinternetbox's default), and refuses functions that change something unless given `--allow-writes`, which agents don't use.
- [x] **P0.12 `DemoRouter`**, first version: a state model in memory, seeded from the fixture file. For now it answers every registered read with the recorded answer to the same call; anything else is `notAvailable`. It knows which calls are reads and which change something, and says so to tests. P1.9 makes the state into the Müllers' household; P3.6 applies changes to it.
- [x] **P0.13 Router checks** with `ibox-probe`: H1 to H3 in 08. Write the answers there. In H2 the agent sends **one** wrong password, to record the answer; **[owner]** tries the rest. *Done 2026-11-24.*

**Done when**

- `swift run ibox-probe info` on the Mac at home prints the model, firmware and serial number, both with `internetbox.swisscom.ch` and with the router's IP address, with the certificate checked.
- `golden-requests.json` has cases for every function in 05's tables; those of the ported functions pass.
- `swift test` and CI pass, including the generated-files check.
- The app builds and starts in the simulator.

## P1 · Read-only app

A useful app that changes nothing on the router.

- [x] **P1.1 Storage**: router profiles, the Keychain, the snapshot cache, Advanced mode and demo flags, behind one `Storage` type (02 › *The app*, *Security and privacy*).
- [x] **P1.2 Onboarding** (01 › *Onboarding*): welcome, the Local Network permission, discovery, password check, naming, and the certificate pin question when the check fails. The password check tells a wrong password from logins blocked after too many (03 › *Login*): `HTTPRouterConnection` throws `loginBlocked(seconds:)` when a refused login's first error has `waittime`, whatever the HTTP status, with a test.
- [x] **P1.3 App shell**: the five tabs, the connection banner and its states (01 › *Connection states*), refresh on foreground and logout in the background, the `.advanced()` modifier, Settings (Routers, Advanced mode, App lock, Demo mode, About). *Live updates* comes in P2, and until then the Live tab is a placeholder.
- [x] **P1.4 This iPhone** (02 › *This iPhone*).
- [x] **P1.5 Home** (01 › *Home*): status line, devices with "new since you last looked", Wi-Fi (reading), router health from `temperature.sensor`, `mitigation.status` and `devices.memory_status`, alerts, *Share Wi-Fi*. *Internet now* and the CPU come in P2.
- [x] **P1.6 Devices**: the list with search, filters, sorting, "New" badges and "blocked" (01 › *Devices*); the device screen's reading parts: connection, addresses, internet blocking (its switch and state, the schedule and time limit summaries). Usage (S13) and the *Activity* sort, which needs live speeds, come in P2.
- [x] **P1.7 Wi-Fi** (reading): the network cards, passwords behind Face ID, *Share Wi-Fi* with the QR code, the Wi-Fi schedule summary.
- [x] **P1.8 More** (reading): Internet with the fibre signal, Internet blocking, Remote access, Network, Router.
- [x] **P1.9 Demo household** (01 › *Demo mode*), built on the fixtures. Its traffic simulation can wait for P2.
- [x] **P1.10 Port** the read functions of these screens (05).
- [x] **P1.11 Tests**:
    - UI tests in demo mode: onboarding to Home; each tab; the error and empty states of 01 › *When something's missing*.
    - Read only: each store's refresh, run against `DemoRouter`, makes only calls that `DemoRouter` counts as reads.
    - `.advanced()` hides its content while Advanced mode is off (a unit test with a sample view: nothing Advanced exists before P2 and P4).
- [x] **P1.12 iPhone checks**: H16 to H18 in 08. H16 works in the simulator; **[owner]** H17 and H18 need an iPhone. *H16 answered on 2026-11-24, H17 on the owner's iPhone the same day; the owner dropped H18 as not needed.*

**Done when**

- 01 › *Onboarding*'s acceptance holds on the Internet Box 4 in the simulator, with the router's DNS. **[owner]** On an iPhone, also with a DNS server that doesn't answer `internetbox.swisscom.ch`, e.g. a Pi-hole that blocks the name: discovery finds the router by guessing its address. Public DNS servers such as 1.1.1.1 do answer it, with Swisscom's public address, where the router answers too, after a slower start (02 › *Discovery*): with the Wi-Fi's DNS set to 1.1.1.1 by hand, check that the router is still found, and that coming back to the app doesn't show "Can't reach your router". *Simulator, 2026-11-24: onboarding found the router by itself, and Home showed its data about 20 s after launch. The Mac's DNS servers are Pi-holes that ask public ones, so it found the router by name at Swisscom's public address, as with 1.1.1.1; the router's DNS gives its own address, which answered in 0.5 s (08 › H16). iPhone, 2026-11-24: the owner's onboarding worked with all three: the router's DNS, a Pi-hole that blocks the name, and 1.1.1.1.* *Later that day, at home with the Wi-Fi's DNS set to a Pi-hole that asks public servers, or to 1.1.1.1, the app found the router and took the password, then showed *Router busy*: its bigger reads stalled at Swisscom's public IPv6 address (03 › *Base*). Through the VPN it had worked, over IPv4. Fixed by talking to the router at its home address (02 › *Discovery*).* **[owner]** At home, with the Wi-Fi's DNS set to the Pi-hole and then to 1.1.1.1: after a refresh, Home, Devices and Wi-Fi show the router's data within seconds. *Owner, 2026-11-24: with both, the app connects quickly.*
- Every tab shows real data from the Internet Box 4, and from the demo. For the router, a UI test goes through onboarding and opens every tab (`RouterTests`). It's skipped unless `tools/router-ui-test.sh` runs it, which hands the password to the app through a named pipe: Xcode keeps the environment of the test and the app in its results and in the simulator's log (08). **[owner]** Looks at each tab on an iPhone too. *Passed on 2026-11-24, on iOS 26.2, for the agent and the owner; the owner tried the app on an iPhone the same day.*
- Not at home: with a saved address that doesn't answer (a test), and **[owner]** on an iPhone on mobile data, the app shows the banner and the cached data, and no error alerts. *iPhone on mobile data, 2026-11-24: as expected.*
- The tests of P1.11 pass.

## P2 · Live

Live traffic and health, as in 04.

- [x] **P2.1 Speed calculation** in `LiveMetrics`: samples, speeds, the directions table (04 › *Directions*: one test per row), counter resets, gaps, the first sample, averaging, and history and live samples joined with the clock offset.
- [x] **P2.2 `LiveEngine`** (04 › *The engine*): topics and subscriptions, paces, shared requests, backoff, dropping a source after a 404 or a "Permission denied". Settings › *Live updates* sets the pace (01 › *Settings*).
- [x] **P2.3 Event channel**: open, long polling with its own timeout outside the limit of 3 (02 › *Session*), a new channel after a new login, `sysinfo` and `cpu` events.
- [x] **P2.4 Live › Now**: Internet, Breakdown with its filters, Top devices, Router health, (A) Wi-Fi radios.
- [x] **P2.5 Live › Usage** (S13), and *Usage* on the device screen.
- [x] **P2.6 Device › Now** (Wi-Fi: S6, then S7; guest Wi-Fi: S6, and the guest access points' S3 when it's alone there, 04 › *Guest Wi-Fi*; wired: its port) and the **Port** screen. The device list's *Activity* sort and its download speeds (01 › *Devices*).
- [x] **P2.7 Home**: *Internet now* (S1 every 30 s) and the live router health with the CPU (S8).
- [x] **P2.8 `ibox-probe live`** (02 › *Testing*).
- [x] **P2.9 Demo**: one simulation behind all sources, so that the figures add up across Live's sections (02 › *Demo*).
- [x] **P2.10 Router checks**: H5 to H11 in 08. Update 04 with what you find. **[owner]** H10 needs a device to reconnect and change bands; the agent says when. *2026-11-24: H5 to H8 answered, H9 and H10 in part. Still to do, with the owner: a download on a Wi-Fi device (H9, and the second acceptance point), a device changing bands (H10), and a device on the guest Wi-Fi (H11).* *2026-11-29: the owner did these in the app. H10 is answered. H11 too: the router keeps no log for guest devices, and a guest device's screen now says so. H9 is left open, as no view uses S4.*

**Done when**

- 01 › *Live*'s three acceptance points hold on the Internet Box 4. **[owner]** The second needs a download running on a Wi-Fi device. *2026-11-24: the first: `ibox-probe live` has the internet's history and speed 2 s after its engine starts, and `RouterTests` sees Live show the speed within its timeout of 5 s; the owner checks the 2 s on the iPhone with the second. The third holds: nothing is read once the last screen stops watching (`LiveStoreTests`, `EngineTests`), and in the background the app stops Live before it logs out. The second is still to do.* *2026-11-29: the second holds: the owner's download and upload on a Wi-Fi device showed in the charts, and the device topped Top devices. The first: timed for this check, `RouterTests` saw Live show the internet's speed 0.2 s after its tab was tapped. The owner saw the internet's section after about 3 s on the iPhone, and the breakdown's chart about 12 s after that; that's now about 2 s (08, decided on 2026-11-29).* *2026-11-30: the owner saw Live's charts within about 2 s on the iPhone.*
- The load test (04 › *Load on the router*) is within its goal, or the paces are slowed down until it is. *Within the goal on 2026-11-24 (08 › H5).*
- A test with a `RecordingConnection` and a test clock shows that no request is made after the last subscriber leaves. *`EngineTests`, "Nothing is read after the last subscriber leaves".*

## P3 · Everyday controls

Every change in the Everyday tier, made safely.

- [x] **P3.1 `ChangeCoordinator`** (02 › *The app*): questions from `FunctionCatalog`, the *This iPhone* warning, one change at a time, expected disconnections with reconnecting, read-back, errors in plain words.
- [x] **P3.2 Devices**: rename, icon, *Block internet* with its schedule and the *Right now* choices (01 › *Devices*), the schedule editor (presets; periods across Sunday midnight), daily time limit, fixed IP, Wake-on-LAN, forget. *2026-11-30: *Right now* is one button, for the opposite of what the schedule does now, and a fixed IP isn't edited in place. As the owner asked, the switch is *Block internet* with or without a schedule of its own, and Family is *Internet blocking* (01, 08).*
- [x] **P3.3 Wi-Fi**: on and off, editing networks with the live password checklist, guest Wi-Fi on for a time and off, guest settings, the Wi-Fi schedule (the week editor; on, off, delete), *Share new Wi-Fi* after a change. *2026-11-30: *Edit* is on each card that `wifi.set_network` can change alone, and waits for the router's settings; the guest Wi-Fi's switch is on Home too, and off while Wi-Fi is off. The question's confirm button is now kept at the bottom of its sheet, as *Edit network*'s longer question hid it (01, 08).*
- [x] **P3.4 More**: speed test and its saved results, restart with the "Restarting…" screen, lights, WireGuard (server switch; add a client with the QR code and the `.conf` file; on, off, reaching devices at home, delete), fixed IPs in Network, Internet blocking (*Add a device*). *2026-12-01: also Home's quick actions, where *Share Wi-Fi* moved from the Wi-Fi card. Turning off the VPN warns this iPhone when it isn't on the home network, and `scheduler.enable_device_schedule` is Internal now, as *Block internet* is the device's one switch (05, 08).*
- [x] **P3.5 Port** the Everyday functions that change something (05: tier Everyday, action write or disruptive).
- [x] **P3.6 Demo**: changes apply in memory, so read-back shows them.
- [x] **P3.7 E2E tests** for the changes (02 › *Testing*), each restoring what it changed. The agent writes them and runs them against `DemoRouter`; **[owner]** runs them on the router, and answers H4 (08) on the way. *2026-12-01: it waits for pyinternetbox's checks of the VPN's port (08 › H23; items 14 and 15 of its TODO), which the owner makes first. P3.7 then starts by moving to that pyinternetbox (`golden-requests.json`, 05): the kit follows `set_server_enabled`'s new check, as it's ported already, and the demo turns off its rule for UDP 51820, as it has the VPN on. On a router that forwards that port, e.g. the owner's, the E2E test of the VPN's switch then sees the refusal rather than turning the VPN on. The screens' part comes with P4.2.* *2026-12-01: pyinternetbox 0.4.0 has them, and the move to it is a PR of its own, before the E2E tests: `golden-requests.json` and 05 regenerated; the kit follows its checks (the VPN's port, the guest Wi-Fi while Wi-Fi is off, the login wait) and saves the Wi-Fi bands at once; its new functions are ported, `dhcp.change_static_lease`, and for P4.2 `firewall.port_forwarding` and `enable_port_forwarding`; and a device's fixed IP is changed in place, as the owner chose: tapping it opens its sheet (01, 08).* *2026-12-01: written, and run on the demos every time, also in CI: each change test on the recording, the household and a quiet recording, with the guest Wi-Fi off and the VPN's port free (02 › *Testing*, 08). Left: **[owner]** the run on the router, first with `IB_E2E_WRITES=1`, then with `IB_E2E_DISRUPTIVE=1` too, whose restart prints H4's times.* *2026-12-02: run on the owner's Internet Box 4 by the agent, with the owner's permission, from a Mac wired to it: every test passes, with `IB_E2E_WRITES=1` and with `IB_E2E_DISRUPTIVE=1`, and H4 is answered (08). The first run found two things. The guest Wi-Fi's timer is the seconds left, counting down, and setting it turns the guest Wi-Fi on (H25): the guest card now shows the time left, and the test's clean-up, which left the guest Wi-Fi on, sets the timer first. And deleting a fixed IP can leave a lease on its address, which refuses it to other devices: the made-up device is now pyinternetbox's (03 › *Quirks to keep*). What the first run left on the router was undone with the owner's OK: the guest Wi-Fi turned off, and the made-up device, which a restart had brought back with its fixed IP, removed; a second restart cleared the lease.*
- [x] **P3.8 From the owner's tries** (2026-12-01), after P3.7: *2026-12-02: done. A configuration whose key the router no longer has can't connect, so it's deleted when the VPN devices are read, like those of devices gone from the router; the add sheet says it's kept, and the screen's *Show configuration* closes in the background (01, 02, 08). The E2E test of a VPN device now checks that the router's key is the configuration's, and it is: run once on the owner's router by the agent, with the owner's permission (08 › H26).*
    - **Keep each VPN device's configuration** (01 › *Remote access*). The router doesn't keep a VPN device's private key, so its configuration shows only once, when it's added. The app keeps the configuration it got, to show it again on the VPN device's screen (QR code, *Send to WireGuard*) after Face ID or the passcode. VPN devices added elsewhere have none. It's kept in the Keychain, for each router and VPN device, on this iPhone only (it doesn't move to another iPhone or to iCloud), never in a file (AGENTS). Deleting the VPN device deletes it, and so do removing the router from the app and a VPN device that's no longer on the router, e.g. deleted in the web interface. To decide then (08): what shows when the router has another key for that name, e.g. after the web interface deleted and added it again, so the kept key no longer matches its `PublicKey`; and what changes in 01 (*Remote access*: "It's shown only now"; *Secrets*: "WireGuard configurations aren't kept by the app") and 02 › *Security and privacy*.
    - **The lights' lowest brightness** (08 › H24): on the owner's Internet Box 4, 30 % is the dimmest; below it, the lights are off. So the sliders don't offer 10 and 20 %: off, then 30 to 100 %.

**Done when**

- Every Everyday function of 05 can be used from its screen. *2026-12-01: they can, with P3.4. `scheduler.enable_device_schedule` is Internal now, as no control turns a schedule on or off alone (08).*
- Every disruptive change asks first; unit tests cover the cases of 01 › *Safety* where the *This iPhone* warning shows. *2026-11-30: the four cases are in `ChangeTests`; the Wi-Fi tab and the device screen ask through `ChangeCoordinator`, and More's changes come with P3.4.* *2026-12-01: More's changes ask through `ChangeCoordinator` too, and the VPN turned off is a fifth case (`ChangeTests`, `MoreChangeTests`).*
- **[owner]** The E2E tests pass on the Internet Box 4, with `IB_E2E_WRITES=1` and with `IB_E2E_DISRUPTIVE=1`. *2026-12-02: they do, run by the agent with the owner's permission (P3.7).*
- **[owner]** Changing the Wi-Fi password from an iPhone on that Wi-Fi: the app shows "Reconnecting…", offers *Share new Wi-Fi*, and shows the new settings once the iPhone has joined again. Both bands must get the new password (08 › H21). *2026-12-02: as expected, the owner reported (08 › H21).*
- **[owner]** *Send to WireGuard* gives a new VPN device to the WireGuard app on an iPhone (08 › H22). *2026-12-02: then, after Remote access opens again, the device's screen still offers *Show configuration* (H26).* *2026-12-02: both as expected, the owner reported (08 › H22). P3 is done.*

## P4 · Advanced mode

The handful of Advanced settings (D3), behind Advanced mode. Nothing that 05 leaves out.

- [x] **P4.1 Wi-Fi radios** (01 › *Wi-Fi*): each radio's channel and width, its live load, interference and noise, *Find a better channel now*; the neighbouring networks scan; band steering on or off. *2026-12-02: done, on the Wi-Fi tab while Advanced mode is on: a radio's screen, which Live's radios open too, *Change channel*, *Nearby networks* and band steering, in the demo too, whose neighbours have made-up names. The scans are fixtures of their own, recorded with the owner's permission, and the anonymizer empties the vendor data in them (rule 10). The E2E tests write each band's channel and band steering back, and find a better channel, on the demos. Left: **[owner]** the run on the router, with `IB_E2E_WRITES=1` for the scan and `IB_E2E_DISRUPTIVE=1` for the rest, which answers H27 (08).* *2026-12-03: run by the agent with the owner's permission, in the full E2E run of P4.5: it passes, and answers H27 (08).*
- [x] **P4.2 Security** (01 › *Security (A)*): the firewall levels for IPv4 and IPv6 (showing *Custom* without offering it), UPnP, port forwarding (add, edit, delete; offer a fixed IP first; also on the device screen), DMZ, and Home's alerts for the DMZ and UPnP. The VPN and port forwarding don't take each other's port (01 › *Remote access*, *Security (A)*; 08 › H23): the question on each side, which turns the other off first; a clash that exists already, on Remote access; and `firewall.enable_port_forwarding`, which turns a rule on or off and is ported already (P3.7), on each rule's switch. `firewall.set_port_forwarding` is ported here, with its check of the VPN's port. Rules that a device opened itself with UPnP can be turned off too, as in the web interface, but the device may open them again while UPnP is on: what the app says then is decided here (08). *2026-12-02: done, in More › Security while Advanced mode is on, in the demo too, whose household has UPnP on, with a port that Plex opened. The firewall has one picker for both levels, as on the router's web page, rather than one for each (08). The editor checks a rule as the web page does, as it's typed, and changes only rules that the app can save in place (03). Remote access asks to turn off a rule for the VPN's port, and the editor and the switches to turn off the VPN. The E2E tests write the levels and UPnP back, add a rule off, change it, turn it on and off and delete it, check the refusal of a rule for the VPN's port, and set the DMZ to a free address and remove it, on the demos. Left: **[owner]** the run on the router, with `IB_E2E_WRITES=1`.* *2026-12-02: run on the owner's Internet Box 4 by the agent, with the owner's permission, with `IB_E2E_WRITES=1`: every test passes; the VPN port's test skips, as the VPN is off. Afterwards the levels, UPnP, the DMZ and the other rules are as before, and the test's rule is gone.*
- [x] **P4.3 DNS servers for devices** (01 › *Network*), for IPv4 and IPv6. *2026-12-03: done, in More › Network while Advanced mode is on, in the demo too, whose household has a Pi-hole on the Raspberry Pi. The kit's `dns` group has `user`, `user_ipv6` and the two changes, with the web page's checks; the app's read-back test now covers every change (`ChangeTests.laterInP4` is empty). The E2E test writes both lists back, on the demos.* *2026-12-03: run on the owner's Internet Box 4 by the agent, with the owner's permission, with `IB_E2E_WRITES=1`: it passes, the router answers `true`, and both lists are as before.*
- [x] **P4.4 Backups** (01 › *Router*): save to a file; restore from a file, with the "Restarting…" screen. They use the download and upload of 02 › *Connections*. *2026-12-03: done, in More › Router while Advanced mode is on, in the demo too, whose backup is made up and whose restore restarts it. The kit has `nmc.backup` and `nmc.restore`, with `_read_backup`'s check of the file, so every function of 05 is in the registry now (`GoldenRequestTests.notYetRegistered` is empty). Saving goes to Files after Face ID or the passcode; a restore checks the file, asks, and waits as a restart does. The E2E test saves a backup and restores it, on the demos. Left: **[owner]** the run on the router, with `IB_E2E_WRITES=1` and `IB_E2E_DISRUPTIVE=1`, which answers H28 (08).* *2026-12-03: run on the owner's Internet Box 4 by the agent, with the owner's permission, with both flags: it passes; the router was back after 93 s, with the same settings (08 › H28).*
- [x] **P4.5 Port** the Advanced functions (05: tier Advanced), and any function of 05 not ported yet. The app's read-back test then covers every change: its list of Advanced changes still to come (`ChangeTests.laterInP4`) is empty. *2026-12-03: done. P4.1 to P4.4 ported every function of 05, so the lists of what's still to come are gone: the parity test is strict (`FunctionRegistry` has exactly `FunctionCatalog`'s functions, each with golden cases), and the read-back test covers every change. `AdvancedModeTests` opens every screen in the demo with Advanced mode off, where nothing Advanced shows from top to bottom, and on, where each screen shows its Advanced parts and Security, a radio and Nearby networks open; `-open` now takes `band:`, `radio:` and `neighbours:` for it. Every Advanced change has an E2E test that restores what it changed. The E2E run on the router with `IB_E2E_WRITES=1` and `IB_E2E_DISRUPTIVE=1`, by the agent with the owner's permission, passed but for the restore, which the router took without restarting a minute after the restart's test (08 › H28). The app now checks that the router restarted after a restore, and the E2E test gives the router 3 minutes after a start; the restart's and the restore's tests then passed together. P4 is done.*

**Done when**

- The parity test is strict and passes: `FunctionRegistry` has exactly the functions of `FunctionCatalog` (05's Everyday, Advanced and Internal ones), each with passing golden cases.
- Every Advanced function of 05 can be used from its screen with Advanced mode on. A UI test walks every screen with Advanced mode on and off, and finds nothing Advanced while it's off.
- **[owner]** The E2E tests pass on the Internet Box 4, including the Advanced changes, each restoring what it changed.

**After P4**

- [x] **Guest Wi-Fi speeds** (04 › *Guest Wi-Fi*): the live speed, signal and link rate of each device on the guest Wi-Fi, from S7 for the guest access points, in the engine, on the screens and in the demo. A step of its own after P4, as the owner chose on 2026-12-01 (08). pyinternetbox's `wifi.station_stats` takes the access points' names since 0.4.0, and so does the kit. *2026-12-03: done. The engine reads S7 on every access point, the guest ones too: guest devices have their speed, signal and link rates in the list, *Top devices* and on their screen, in the demo too; a band's screen keeps to the main Wi-Fi. The stand-in for a device alone on the guest Wi-Fi is gone (08). A device on the guest Wi-Fi answers S7 like one on the main Wi-Fi, recorded for the demo and the decoder tests (08 › H29, 2026-12-03).*

## P5 · Release

From a working app to the App Store.

- [x] **P5.1 Name and identifiers** (08 › Q1, Q2) **[owner]**: *Netzli* is held in App Store Connect, the bundle ID is chosen, and the agent replaces the placeholders. *2026-11-29: the owner registered `io.github.oregonpillow.netzli` and created the app record; the project uses it.*
- [x] **P5.2 Accessibility** (01 › *Accessibility and languages*): VoiceOver on every screen, the largest Dynamic Type sizes, chart summaries, Reduce Motion. While a section loads, its placeholder's sample values, e.g. the public IP address "203.0.113.1" on Home, reach VoiceOver: `.redacted` hides them only from the eye (seen in P1's UI tests). The schedule editor's week grid (P3.2) has an element for each hour, untried with VoiceOver on an iPhone, and its hour labels only shrink at the largest sizes. *2026-12-03: done. `AccessibilityTests` runs Xcode's accessibility audit on every screen and sheet of the demo with Advanced mode on, and on onboarding, at the standard text size and on the screens that change at the largest; their screenshots were checked by eye (08). Placeholders are hidden from VoiceOver, charts have audio graphs, the week grid is grouped by day and keeps its height at the largest sizes, rows put their speed under the name, onboarding scrolls, and small buttons have 44-point targets. The app has no animations of its own to stop for Reduce Motion. Left: **[owner]** VoiceOver on an iPhone, e.g. the week grid and a chart's audio graph.*
- [x] **P5.3 Speed**: from a cold start to Home with cached data in under 1 second on a recent iPhone **[owner]**; memory stays flat with Live open for 30 minutes. *2026-12-04: done. On the owner's iPhone 14, `LaunchTests` measured 0.64 s to Home with the router saved, the average of 5 starts in a Debug build; on the simulator its figures are mostly the simulator's (08). Memory stays at 40 MB with Live open for 40 minutes in the demo (`tools/memory-soak.sh`). The owner skipped the same check with the router on an iPhone (08). Release builds didn't build, and CI builds them now.*
- [x] **P5.4 Privacy** (02 › *Security and privacy*): the privacy manifest, the Info.plist texts, "Data Not Collected", a privacy policy page and a support link. *2026-12-04: done. The manifest was right: the Release build uses only `UserDefaults` of the APIs that need a reason. Info.plist has a text for Photos now, without which iOS 27 didn't offer *Save Image* for the Wi-Fi's QR code. The app talks only to the router. The privacy policy and support pages are in `site/`, linked in Settings › About, for GitHub Pages once the repository is public (02 › *Release*). Left: **[owner]** at P5.8, turn on GitHub Pages and run the *Pages* workflow; at P5.5, answer App Store Connect's privacy questions with "Data Not Collected".*
- [x] **P5.5 App Store**: texts in English, screenshots made by a UI test in demo mode, App Review notes (02 › *Release*). **[owner]** The final icon (01 › *Look*), and the texts approved. *2026-11-29: the owner's icon is in the app (08, decided on 2026-11-29). 2026-12-04: the texts, App Store Connect's answers and the App Review notes are in [app-store.md](app-store.md); `tools/app-store-screenshots.sh` makes the screenshots, for the 6.9-inch iPhone and the iPhone Duo (08). The owner approved the texts. Left: **[owner]** at P5.8, enter them and the screenshots in App Store Connect, and try the app on the Duo simulator.*
- [x] **P5.6 Router checks**: every check in 08 is answered, or explicitly left for later with a reason. *2026-12-04: done. The router still had firmware 15.21.36, and the E2E tests' reads found one new thing: once the guest Wi-Fi's timer has run out, the router refuses to read it, which the app now reads as no timer, as the web UI does (08 › H25). H12 to H15 need other routers, for P5.7's TestFlight households; H20 belongs to P7; the open parts of H2, H9, H23, H24 and H27 aren't needed for 1.0, each with its reason in 08.*
- [x] **P5.7 TestFlight** **[owner]** with a few households, ideally including one with DSL (Internet Box 3 or 5) and one with WLAN-Boxes. The agent fixes what they find. *2026-12-04: ready. Version 1.0.0; `tools/testflight.sh` uploads a build of `main`, and TestFlight's texts and steps are in [app-store.md](app-store.md) › *TestFlight*.* *2026-12-30: no households (owner: "i've already tested it and if people report fixes then i'll just push an update"). Routers the owner doesn't have report through *Report a problem* and *Report how it goes* (P10), and H12 to H15 in 08 wait for those.*
- [ ] **P5.8 Release 1.0** **[owner]**, after P9 and P10: 1.0 is in English, German, French and Italian (08, 2026-12-06), and has *Report a problem* (08, 2026-12-29).

**Done when**: App Review has approved v1.0, it's tagged `v1.0.0`, and README links to the App Store.

## P6 · Shortcuts

As in 06.

- [x] **P6.1** `RouterAccess` and the error messages (06 › *RouterAccess*, *Errors*). *2026-12-31: `App/Sources/RouterAccess/`, with `AppModel` as its host; nothing uses it yet, until P6.3's actions.*
- [x] **P6.2** The entities and their queries, and the `AppEnum`s (06 › *Entities*). *2026-12-31: `App/Sources/Intents/`; the pickers read the snapshot cache, which now keeps the port forwarding rules (08). `InternetStatus` comes with *Check internet* in P6.3.*
- [x] **P6.3** The Everyday actions, with *Ask first* and the authentication rules (06 › *Actions*). *2026-12-31: the intents in `App/Sources/Intents/Intents.swift`, what they do in `Actions.swift`, with `ActionTests`; the decisions in 08.*
- [x] **P6.4** The Advanced actions, which only run while Advanced mode is on (06 › *Advanced*). *2026-12-31: in `Intents.swift` and `Actions.swift`, with `ActionTests`.*
- [x] **P6.5** More › Shortcuts: the automation ideas, the Action button and Control Center, and *Open Shortcuts* (06 › *More › Shortcuts*). *2027-01-01: `App/Sources/Features/More/ShortcutsView.swift`, with `MoreTests.testShortcutsPage`.*
- [x] **P6.6** Tests (06 › *Testing*). *2027-01-01: `ShortcutsMetadataTests` checks what Shortcuts reads; the actions themselves are in `ActionTests`, the entities in `EntityTests`, `RouterAccess` in `RouterAccessTests`. The version is 1.1.0. Left: the owner's checks on an iPhone, below.*

**Done when**

- **[owner]** Every action works from a shortcut on an iPhone, at home and through the VPN.
- An Advanced action, with Advanced mode off, fails with "Turn on Advanced mode in the app to use this."
- **[owner]** The actions are in Shortcuts in a TestFlight build, and a shortcut made with them runs from the Action button.
- **[owner]** An automation run away from home, without the VPN, fails with "Can't reach your router" within 5 seconds.

## P7 · Alerts

As in 06 › *Alerts*. In the app; no extension.

- [x] **P7.1** Background refresh: the `BGAppRefreshTask`, its Info.plist entries, and the comparison with what's already known. *2027-01-01: `App/Sources/Alerts/`, with `AlertCheckTests`; which alerts are on is in `Storage`, with no switches yet, so nothing runs in the background until P7.2.*
- [x] **P7.2** The alerts (new device, router restarted, IP address conflict, public IP address changed) and Settings › Alerts, with the notification permission, and the *Block internet* and *Show* buttons. *2027-01-01: `App/Sources/Alerts/AlertNotifications.swift` and `App/Sources/Features/Settings/AlertsView.swift`, with `AlertNotificationTests` and `DemoTests.testAlerts`.*
- [x] **P7.3** Tests (06 › *Testing*). *2027-01-01: `AlertTests` taps the notifications as iOS shows them, which the demo sends with `-demoAlert`; the comparison and the notifications' words were tested with P7.1 and P7.2. Left: the owner's checks on an iPhone, below.*

**Done when**

- **[owner]** On a test iPhone used normally for a week, background refresh ran and a new device was announced.
- **[owner]** *Block internet* from a notification on a locked iPhone asks to unlock first, then works.
- 08 › H20 is answered. *The problem report's Alerts line shows how often background refresh ran in the last 7 days, and how often it reached the router (01 › Reporting a problem).*

## P8 · iPad and Mac

- [x] **P8.1 iPad**: on wide screens, a sidebar (`NavigationSplitView`) instead of the tabs, with lists and details side by side (Devices, Live's breakdown); keyboard shortcuts (⌘R refreshes); pointer hover; several windows. *2027-01-01: the tabs' own iPad form (`.sidebarAdaptable`), with Live, Devices and More side by side (`TabStack`); ⌘R and ⌘1 to ⌘5 (`AppCommands`); a `Navigator` per window (`AppWindow`); the iPad's words in the string catalog; `IPadTests`, which CI runs on an iPad simulator, and the App Store's iPad screenshots. The decisions are in 08.*
- [ ] **P8.2 Mac**: a native macOS destination of the same SwiftUI code (InternetBoxKit already runs on macOS 15), not Mac Catalyst, unless that turns out much simpler; write down why in 08. macOS has its own Local Network permission (macOS 15) and needs the App Sandbox's outgoing-network entitlement.
- [ ] **P8.3 A menu bar item** on the Mac: ↓ and ↑ now, at the *Gentle* pace, and the internet status. A Mac at home is often on all day: show what's gathered since the app started, still kept in memory only.
- [ ] **P8.4** The actions and alerts on iPad and Mac (06 › *Later*).

**Done when**: every screen works on iPad in both orientations, in split view and in Stage Manager, and on the Mac with keyboard and mouse; **[owner]** the Mac app is on TestFlight.

## P9 · German, French and Italian

Before P5.8, for 1.0 (08, 2026-12-06). The actions and alerts don't exist yet: P6 and P7 translate their text as they add it.

- [x] **P9.1** Translate the string catalogs: the app's, its Info.plist's and InternetBoxKit's messages (01 › *Accessibility and languages*). German in Swiss spelling (ss, not ß). Where the router's web interface has a known term, use it: read its own translations once with pyinternetbox's `static.translations` (left out of the app, 05). *2026-12-06: done, 886 strings in each language (08). InternetBoxKit has a catalog of its own; `tools/check-strings.py` checks in CI that nothing is missing. The demo's screens were looked at in each language on the simulator; Live's device rows in Italian were too long and are shorter now.*
- [x] **P9.2** Plurals through the string catalogs' plural variants; long German texts checked in the UI tests with the largest text size. *2026-12-06: the plurals are done (08). 2026-12-09: the largest text size checked in German, and in French and Italian too, on `testLargestTextSize`'s screenshots: nothing is cut off. The Wi-Fi schedule's title was, at every size, and is now *Schedule* (08).*
- [x] **P9.3** A native speaker reviews each language **[owner]**. *2026-12-09: done. An external reviewer went through German, French and Italian and changed 89 translations, mostly for clearer words, e.g. that Live's chart shows speeds, not amounts; and gave the Home tab its own word (08). The agent checked the changes against what the app does and changed six back or further: the welcome's first line, which had come to mean how the internet is used; the reason in the message about the VPN's port; "Last seen" to match "First seen"; *Trascina* for dragging in Italian; one German word; and the test, which no longer needs the tab and the router's name to differ. The owner counts this as P9.3.*
- [x] **P9.4** App Store texts and screenshots in all four languages. *2026-12-09: the texts are in app-store.md, in the app's words and within Apple's limits; `tools/app-store-screenshots.sh` makes the screenshots in each language, with the demo's device names translated (08). **[owner]** A native speaker reads the texts, as for the app (P9.3); then they go into App Store Connect with the English ones, at P5.8.*

**Done when**: the app and its App Store page work in English, German, French and Italian, and a native speaker has approved each.

## P10 · Reports and contributions

Before P5.8, for 1.0 (owner, 2026-12-29: "a must before I officially launch the app"). Once Netzli is on the App Store, problems and ideas will come in. People should be able to give everything that's needed in a few taps, and nothing about their home; the project should sort them with little work; and people who want to help, with or without an agent, should find their way.

- [x] **P10.1 GitHub's forms** (02 › *Issues and contributions*): the issue forms for a problem, a router Netzli hasn't been tested on, an idea, a question and a better word; no blank issues; `SECURITY.md`, and GitHub's private security reporting turned on; the labels; the *Support* page. *2026-12-29: done. Five forms: a problem, a router Netzli hasn't been tested on, an idea, a question and a better word; the labels they add, and `needs info`, `untested router` and `privacy` for the triage; private security reporting is on. GitHub shows the forms once they're on `main`.*
- [x] **P10.2 Report a problem** (01 › *Reporting a problem*, 02 › *Problem reports*): `ProblemLog`, `CrashLog`, `ProblemReport`, the screen in Settings › About and in onboarding, and the link to GitHub's form; in four languages, in the demo, with previews; the tests that nothing personal gets in.
- [x] **P10.3 The router's answers**: `RouterRecording`, `Fixture.forReport()` and `ibox-probe record`; the switch and the file on the report's screen; the tests with the demo's router and the planted values.
- [x] **P10.4 Triage on GitHub**: `triage.yml` with `tools/triage.py` and its tests, in CI and `tools/ci-local.sh`; `stale.yml`.
- [x] **P10.5 Contributing**: `CONTRIBUTING.md`, the pull request template, `tools/setup.sh`, AGENTS.md for contributors and `CLAUDE.md`, and the agent skills.
- [ ] **P10.6 The owner's triage**, later: not for 1.0, and only if many issues come in (owner, 2026-12-29). Until then, the owner triages by hand. How it would work is in 08 (2026-12-29).

**Done when**

- A report from the demo, and one from the owner's router, open GitHub's form filled in; **[owner]** tried from an iPhone, with the router's answers added to an issue. *2026-12-30: done. From the owner's iPhone, the form opened in Safari with the report filled in, and the zip of the router's answers went into a test issue. Before, GitHub's app wouldn't take the `.json`: hence the `.zip` (08, 2026-12-29).*
- The tests show that no report, and no file of the router's answers, holds the demo's or the planted personal data; **[owner]** read one report and one file from the owner's router before they're posted. *2026-12-30: done. The owner read the report; the agent compared the file with the router's own answers, read again: none of its MAC addresses, private or public IP addresses, IPv6 prefix, names, serial number and other IDs or WireGuard keys was in it, nor the router's password; every date was 1 January 2000.*
- The triage workflow's tests pass; **[owner]** a test issue gets its labels, and a planted MAC address is removed. *2026-12-30: done, with a test issue: `bug`, `needs triage`, `router: IB5-P-00` and `privacy`, and neither `untested router` nor `needs info`; the MAC address became "[removed]", with a comment that doesn't repeat it; triage read the attached zip and found nothing in it.*
- An agent following `netzli-contribute` on a new clone gets to a passing build and the demo.
