# 02 · Architecture

How the app is built. The router's wire protocol is in 03; the live-metrics engine in 04.

## Stack

| Part | Choice |
| --- | --- |
| Language | Swift 6, strict concurrency |
| UI | SwiftUI, Observation (`@Observable`), NavigationStack and NavigationSplitView, Swift Charts, SF Symbols |
| Networking | URLSession (async), Network framework (`NWPathMonitor`) |
| Security | Security framework (Keychain, certificate checks), LocalAuthentication (Face ID) |
| QR codes | CoreImage (`CIFilter.qrCodeGenerator`) |
| Tests | Swift Testing; XCUITest for UI tests |
| Project | XcodeGen (`project.yml`); Swift Package Manager for `InternetBoxKit` |
| After v1 | App Intents (P6), BackgroundTasks and UserNotifications for alerts (P7), the iPad (P8); no Mac app of its own: Macs with Apple silicon run the iPad app |
| Minimum | iOS 18 (D7); `InternetBoxKit` also macOS 15, for tests and `ibox-probe` |

No third-party dependencies (D6).

## Repository layout

```text
netzli/
├── AGENTS.md  README.md  LICENSE (MIT)  .swift-format (4 spaces, lines of 120)
├── CONTRIBUTING.md  SECURITY.md  CLAUDE.md (a link to AGENTS.md)
├── .agents/skills/                     # agent skills; .claude/skills and .github/skills link here
├── project.yml                         # XcodeGen: the app and its tests. No extensions (00 › Not goals)
├── App/
│   ├── Sources/
│   │   ├── NetzliApp.swift             # @main, scenes, scene-phase handling
│   │   ├── Stores/                     # @Observable state: RouterStore, DevicesStore, LiveStore, ...
│   │   ├── Features/                   # one folder per area: Onboarding, Home, Live, Devices, WiFi, More/...
│   │   ├── Changes/                    # ChangeCoordinator, confirmation sheet, "this iPhone" warnings
│   │   ├── DesignSystem/               # cards, signal words, number formatting, chart styles
│   │   ├── Storage/                    # router profiles, Keychain, snapshot cache, settings (The app)
│   │   ├── RouterAccess/               # from P6: short jobs outside the screens: actions, background refresh (06)
│   │   ├── Intents/                    # from P6: App Intents and their entities (06)
│   │   ├── Alerts/                     # from P7: background refresh and notifications (06)
│   │   └── Support/                    # Face ID, lookup tables (device icons, model names)
│   ├── Resources/                      # Assets, Localizable.xcstrings, PrivacyInfo.xcprivacy, Info.plist
│   ├── Config/                         # Netzli.xcconfig; Local.xcconfig, not committed: signing team, bundle ID
│   └── Tests/                          # unit tests; UI tests in demo mode, and one with the real router (Testing)
├── Packages/InternetBoxKit/
│   ├── Package.swift
│   ├── Sources/
│   │   ├── InternetBoxKit/             # connection, session, calls, the API groups, models, checks;
│   │   │                               # Resources/Localizable.xcstrings: its messages for people
│   │   │   └── Generated/              # FunctionCatalog.swift, written by tools/gen_feature_catalog.py (P0.4)
│   │   ├── CResolv/                    # module map for the system's libresolv: the DNS servers (Discovery)
│   │   ├── LiveMetrics/                # samples, speed calculation, the polling engine, event channels
│   │   ├── DemoRouter/                 # a simulated router for demo mode, previews and UI tests
│   │   │   └── Resources/Fixtures/     # IB4-00.json and IB4-00-*.json: real answers, personal data replaced (07 › P0.5)
│   │   └── ibox-probe/                 # macOS command-line tool: call the real router, record fixtures
│   └── Tests/
│       ├── InternetBoxKitTests/        # golden requests, decoders, input checks
│       ├── LiveMetricsTests/
│       └── E2ETests/                   # changes on the demos; a real router only with IB_* variables set
├── Fixtures/
│   ├── golden-requests.json            # exported from pyinternetbox (Testing); tests read it by path
│   └── anonymizer-sample.json          # keeps anonymize.py and Swift's Anonymizer in step (Tools and pyinternetbox)
├── tools/                              # Python, run in pyinternetbox's environment (Tools and pyinternetbox);
│                                       # and sync-strings.sh, check-strings.py, ci-local.sh (CI), router-ui-test.sh (Testing),
│                                       # memory-soak.sh, app-store-screenshots.sh and testflight.sh (Release),
│                                       # triage.py and setup.sh (Issues and contributions)
├── zensical.toml                       # builds the website from docs/ with Zensical (Release)
├── .github/workflows/ci.yml            # CI; pages.yml publishes the website; triage.yml and stale.yml
├── .github/ISSUE_TEMPLATE/             # issue forms (Issues and contributions)
└── docs/                               # the specification; and the website, with Home, Support and the privacy
                                        # policy, development.md and images/ (Release)
```

## InternetBoxKit

The router client: no UI, usable from the app, tests and `ibox-probe`. It's a port of the part of pyinternetbox the app uses: the functions 05 puts in the app (Everyday, Advanced or Internal), not the left-out ones (D3). Its layout follows pyinternetbox: one type per resource group, one function per Python method, the same names in Swift's style (`wifi.setGuestEnabled(_:hours:)` for `wifi.set_guest_enabled`).

### Calls and answers

```swift
/// One request to the router, in either of its two forms (03 › Requests).
public struct RouterCall: Sendable, Hashable {
    public enum Target: Sendable, Hashable {
        case ws(service: String, method: String)          // POST /ws {"service", "method", "parameters"}
        case sysbus(path: String)                          // POST /sysbus/<path> {"parameters"}; path e.g. "NMC/Wifi:get"
    }
    public var target: Target
    public var parameters: [String: JSONValue]
    public var requiresLogin = true                        // false: works without a password (05's Auth "no"). Set by
                                                           // each function: nmc.wanStatus(details: true) needs a login
    public var longPoll = false                            // event polls: own timeout, outside the limit of 3 (Session)
    public var timeout: Duration = .seconds(30)

    public static func ws(_ service: String, _ method: String, _ parameters: [String: JSONValue] = [:]) -> RouterCall
    public static func sysbus(_ path: String, _ parameters: [String: JSONValue] = [:]) -> RouterCall
    public var urlPath: String { get }                     // "/ws" or "/sysbus/NMC/Wifi:get", as in golden-requests.json
}

/// Any JSON, keeping integers exact (traffic counters exceed 2^32). Expressible by literals.
public enum JSONValue: Sendable, Hashable, Codable {
    case null, bool(Bool), int(Int64), double(Double), string(String)
    case array([JSONValue]), object([String: JSONValue])
}

/// The router's answer, with the envelope helpers of 03 › Answers.
public struct RouterAnswer: Sendable {
    public let json: JSONValue
    public var status: JSONValue? { get }                  // "status"
    public var data: JSONValue? { get }                    // "data"
    public var body: JSONValue { get }                     // data if present, else status: like the MCP server's _body()
    public var errors: [RouterReason] { get }              // "errors": description + info
    public func decode<T: Decodable>(_: T.Type) throws -> T
}
```

### Connections

```swift
public protocol RouterConnection: Sendable {
    func call(_ call: RouterCall) async throws -> RouterAnswer
    func download(path: String) async throws -> Data                         // GET with ?context= (backups)
    func upload(path: String, field: String, filename: String, data: Data) async throws -> String
}
```

- **`HTTPRouterConnection`** (an actor): the real router. URLSession, the session (login, cookie, a new login after 401), certificate checks, at most 3 requests at once.
- **`DemoRouter`**: a simulated router in memory (*Demo*).
- **`RecordingConnection`**: wraps another connection and records every call. Used by the golden tests and by `ibox-probe --record`.
- **`ScriptedConnection`**: answers from a list, for tests.

### The API groups

```swift
public struct InternetBox: Sendable {
    public init(connection: any RouterConnection)
    public var devices: Devices { get }     // devices.py
    public var wifi: WiFi { get }           // wifi.py
    public var firewall: Firewall { get }   // firewall.py
    // … one for each resource group the app uses (05)
}

extension InternetBox.WiFi {
    /// Turn the guest Wi-Fi on or off. When turning it on, `hours` turns it off again after that many hours;
    /// 0 keeps it on. (wifi.py: set_guest_enabled)
    public func setGuestEnabled(_ enable: Bool, hours: Int = 0) async throws -> RouterAnswer {
        let answer = try await connection.call(.sysbus("NMC/Guest:set", ["Enable": .bool(enable)]))
        if enable {
            _ = try await connection.call(.sysbus("NMC/WlanTimer:setActivationTimer",
                                                  ["InterfaceName": "guest", "Timeout": .int(Int64(hours))]))
        }
        return answer
    }
}
```

- **Raw and typed.** Every function returns a `RouterAnswer`, like pyinternetbox's strings. Functions the UI shows also get typed models (`DeviceSummary`, `NetDevStats`, `StationStats`, `WANStatus`, `WiFiSummary`, `Schedule`, `PortForward`, `WireGuardClient`, …).
- **Lenient decoding.** Fields are optional unless the UI can't work without them. The router sometimes sends numbers as strings (`"Protocol": "6,17"`): decode both. Unknown fields are ignored. Typed models are made with `init(json:)` from the answer's `JSONValue`, which can't fail, and are `Codable` for the cache. Where pyinternetbox goes through an answer's object in the router's order, Swift sorts the keys (a dictionary has no order); the golden answers are written with sorted keys, so both see the same order.
- **Combined functions** that pyinternetbox builds on the client (`devices.summary`, `wifi.summary`) are ported with the same calls and the same logic. Their Swift result is a typed value, e.g. `[DeviceSummary]` with the interface and band as enums, not pyinternetbox's English text ("Ethernet (ETH4)", "guest Wi-Fi 2.4GHz"): the app words it. Their golden cases compare the calls.
- **Input checks** throw `RouterError.invalidInput(message)` before anything is sent, wherever Python raises `ValueError`.
- **The function catalog**: `FunctionCatalog.swift` lists each function's name, group, action (read, write, disruptive), whether its result is a secret, its tier, its question and what to read back after it, for the functions in the app only. It's generated from pyinternetbox like 05 (task P0.4). Confirmations, read-back and Advanced mode use it.
- **The function registry**: `FunctionRegistry` maps each function's name to its Swift function. The golden tests and `ibox-probe call` go through it. It takes the arguments as JSON, with Python's names and shapes, as the golden file has them: e.g. `blocked_periods: [{"begin": "Mon 22:00", "end": "Tue 07:00"}]` (times as such strings or as seconds since Monday 00:00), `band: "5GHz"`, `allowed_time: {"Sat": 240}`. It converts them to the Swift function's types; a shape it can't convert is `invalidInput`. Python's file paths become the file's bytes in Swift (`nmc.restore`). A test compares the registry with the catalog: from P4 on, it must have exactly the catalog's functions (07).

### Errors

```swift
public enum RouterError: Error, Sendable {
    case unreachable(underlying: any Error)          // no connection, timeout
    case certificate(String)                          // TLS check failed (TLS)
    case wrongPassword                                // login refused
    case loginBlocked(seconds: Int)                   // too many wrong passwords: logins refused for this long (03 › Login)
    case notPermitted(String)                         // HTTP 401 again after a new login: e.g. "Permission denied"
    case notAvailable(String)                         // HTTP 404 "Object or parameter not found": a capability is missing
    case rejected(httpStatus: Int, reasons: [RouterReason])   // the router refused, with its reasons
    case invalidInput(String)                         // our own checks, like Python's ValueError
    case unexpectedAnswer(String)
}
```

The app turns each into the plain messages of 01 › *Connection states* and *Safety*.

## Talking to the router

### Session

The protocol is in 03 › *Login*. In the client:

- **Log in when first needed**, once even when several requests start at the same time (one shared login task).
- **Cookie by hand.** Read the `…/sessid` cookie from the login answer's `Set-Cookie` and send it as a `Cookie` header with every request; turn off URLSession's own cookie handling (`httpShouldSetCookies = false`). This avoids surprises with IP-address hosts and the cookie's unusual name. **Without the cookie the router doesn't refuse requests: it answers with less data** (03), so a login without a cookie is an error.
- **HTTP 401**: log out the refused session (ignoring errors), log in again and resend once, unless another request already did (compare context IDs, like `SessionManager._login_again`). Logging out first matters: the session may still be valid if only that function refused it, and an abandoned session stays open on the router for 10 minutes. A second 401 is `notPermitted`, not a wrong password: some functions answer 401 to every session, e.g. the Ethernet ports' counters.
- **Refused and blocked logins**: a connection sends a refused password only once. After `wrongPassword` it throws that again without asking the router, as wrong passwords in a row block logins (03 › *Login*). A new password needs a new connection. After `loginBlocked` it sends no login until the wait is over, and throws `loginBlocked` with the seconds left instead.
- **Log out** when the app goes to the background (inside a short background task) and when a job of `RouterAccess` ends (06). The router ends idle sessions after 10 minutes anyway. The Internet Box 4 allowed 50 at once without complaint (08 › H1), but other models and tools share the router, so don't leave them open.
- **Limits**: at most 3 requests at a time per router; changes one at a time. The router's processor is small: a load average of 2.4 was normal on the tested box. **Event polls don't count** (`longPoll`): the router holds them for 10 s while there are no events (03 › *Event channels*), so they'd block the other requests.
- **Timeouts**: 30 s per request (`timeoutIntervalForRequest`), 2 minutes for a Wi-Fi scan (`WiFi.scanTimeout`: an Internet Box 5 Pro takes up to 38 s), 45 s for event polls, 200 s for backups and restores, 3 s when probing addresses during discovery.

### TLS

The router's certificate is a real one from SwissSign for `internetbox.swisscom.ch` (checked on an Internet Box 4 on 2026-11-23: issued by *SwissSign RSA TLS OV ICA 2022 - 1*, valid from 2026-01-08 to 2027-01-08). So the app can check it properly even when it reaches the router by IP address. Never turn checking off.

In `urlSession(_:didReceive:completionHandler:)`, for server trust:

1. Host `internetbox.swisscom.ch`: the system's default check.
2. Any other host, e.g. `192.168.1.1`: check the same certificate chain, but for the name `internetbox.swisscom.ch`: `SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, "internetbox.swisscom.ch" as CFString))`, then `SecTrustEvaluateWithError`.
3. If that fails, e.g. a Wingo box with another certificate, or an expired one on a box that hasn't been updated: **pin it**. Show the certificate's details once, with "This router's certificate can't be checked. Trust this router?" If the user agrees, store the SHA-256 of its public key with the router's profile, and from then on accept only that key from that router.

Info.plist allows plain HTTP on the local network (`NSAppTransportSecurity` › `NSAllowsLocalNetworking`), only for the Internet Box 2, which has no HTTPS (*Discovery*, *Plain HTTP*). HTTPS to the router's IP address works without it, with the certificate checked as above (08 › H16).

### Discovery

1. Try `https://internetbox.swisscom.ch` with `POST /sysbus/DeviceInfo:get`, which works without a password (03). The router's DNS answers this name with the router's own addresses. Public DNS servers, and a Pi-hole that asks them, answer with Swisscom's public addresses, where the router answers too, but not well (03 › *Base*): over IPv4 it's fine, over IPv6 it isn't. From a cable, IPv6 doesn't connect, so the system's first try costs about 2 s: finding the router by name took about 2.5 s, close to the limit of 3 s, against 0.5 s by IP address (checked on 2026-11-23 from a Mac whose DNS servers were Pi-holes). Over Wi-Fi, IPv6 connects, but answers stop after about 12 KB. An iPhone prefers IPv6, so it finds the router and logs in, and then its bigger reads, e.g. the device list, wait until they time out: *Router busy* (the owner's iPhone at home on 2026-11-24; the cause checked from a Mac on the same Wi-Fi). Hence the *home address* below.
2. If that fails (e.g. the phone's DNS doesn't answer the name): take the phone's IPv4 address and netmask (`getifaddrs`: the first of `en0`, `en1`, … with an address that isn't link-local, `LocalNetwork.current()`; that's `en0`, the Wi-Fi, on an iPhone or iPad on Wi-Fi, and a cable's on a Mac whose Wi-Fi is off, e.g. the app as an iPad app on a Mac, or in the simulator) and try the first and last addresses of that network (`.1` and `.254` on a /24: 192.168.1.1 is Swisscom's default; the tested box is at 192.168.0.254), the same in the phone's /24 when the network is larger, and the DNS servers the phone uses, if their address is private. The DNS servers come from the system's resolver (`res_9_getservers` in libresolv, through the `CResolv` module map). Try them in parallel, 3 s each; if several are Internet Boxes, the first in this order wins.
3. A host is an Internet Box when `DeviceInfo:get` answers with its fields (`Manufacturer`, `ModelName`, `SerialNumber`, `SoftwareVersion`).
4. Otherwise: *Enter address*.

The **serial number** (`DeviceInfo:get`, no password needed) identifies a router: it keys the profile, the Keychain entry and the cache, and shows when the phone is on another saved router, or an unknown one.

**Home address.** Once logged in at an address that isn't on a private network, e.g. the name, the app reads the router's IPv4 address on the home network (`nmc.lan_ip`, e.g. 192.168.1.1) and keeps it with the profile. An Internet Box 5 Pro may not get that far: by its name over IPv6, it took the login and then left the next calls unanswered (03 › *Base*). So the password step looks for the home address first when the router was found at an address that isn't on a private network: it asks the addresses of step 2 at once, without the password, and takes the first where the same serial number answers (`Discovery.homeAddress(of:)`). It checks the password there and keeps the address with the profile. A refresh then asks the home address and the saved address who's there at the same time, and talks to the router at its home address whenever it answers there with its serial number: at home, whatever the phone's DNS servers, and through a VPN that reaches the home network. Otherwise it uses the saved address, as before, e.g. through a VPN without access to the home network. While the router doesn't answer at its home address, a refresh reads the address again, in case it changed, and asks there only if it did.

`NWPathMonitor` starts a new check whenever the network changes, e.g. Wi-Fi to mobile data or the VPN connecting.

**Plain HTTP.** An Internet Box 2 refuses HTTPS and serves the API over plain HTTP (03 › *Base*). So when HTTPS is refused at an IP address without a port of its own (`URLError.cannotConnectToHost`), the probe asks `http://<address>` again (`Discovery.probe`, `RouterAddress.plainHTTP`), as pyinternetbox 0.9.0 does for an `http://` address (`_choose_scheme`). Only a refusal: after a timeout the router may only be busy. Not by name: `internetbox.swisscom.ch` needs HTTPS for its certificate. A router found this way is saved with plain HTTP, and the password step and More › Router say that its connection isn't encrypted (01 › *Onboarding*). A router saved with HTTPS keeps it: its probes don't try plain HTTP (`allowsPlainHTTP: false`), as anyone on the network could refuse HTTPS and answer over HTTP with its serial number; it's then *Not at home*. The Internet Box 4 and 5 Pro never refuse HTTPS, so they stay on HTTPS. Checked on 2026-12-10 on an iPhone at an Internet Box 2: found at its address, logged in, and its screens read.

**Not at home, or busy?** `unreachable` covers both. When a call fails with it, ask `DeviceInfo:get` (no password, 3 s). If it answers with this router's serial number, the router is busy: 01's *Router busy*, trying again after 5, 10, 20 and 40 s, then every minute. If another serial number answers, it's *A different router*, unless it's another saved router: then the app switches to that one. If nothing answers, it's *Not at home*. A refresh asks the same before it logs in, at the home address and the saved address (*Home address*), so the banner is right before any call fails. By the router's name over public DNS servers from a cable, that question takes about 2.5 s of its 3 (step 1), so a slow network could make it say *Not at home* there; at the home address it takes about 0.5 s (07 › P1, *Done when*).

### This iPhone

The app finds itself in the router's device list by its own address: the IPv4 address of its network (`LocalNetwork.current()`, as in *Discovery*) equals a device's `IPAddress`. Remember that device's MAC address for this router (iOS's private Wi-Fi address stays the same for a network). Its entry tells how the iPhone is connected: band, guest network, or through a WLAN-Box. That's what 01 › *Safety* needs, without location permissions or special entitlements.

### Capabilities

Probed after login, cached for each router, refreshed when the firmware version changes or once a day:

| Capability | How to find it |
| --- | --- |
| Model, firmware | `DeviceInfo:get` |
| Internet line: fibre or DSL, and its interface | `nmc.wan_status` `LinkType` (e.g. `gpon`), `nmc.status` `ActiveWANInterface` (a label, e.g. `XGS-PON`), the internet interfaces in `sysbus.mibs`, the interface names in `devices.network_xt`; the rule is in 04 › *DSL lines* |
| Wi-Fi access points, their radios and bands | pyinternetbox's private helper `wifi._access_points()`, ported as an internal function of the Wi-Fi group: `getMIBs` on `lan` and `guest`, filtered to `wlanvap || wlanradio || base` (a few KB, instead of about 60 KB for the unfiltered `lan.mibs`, which the app leaves out). E.g. `wl0` → `wifi0_bcm` → 5 GHz; `wlguest2` → 2.4 GHz. **Never hard-code these names.** Its requests are checked through the golden cases of `wifi.summary` and the other Wi-Fi functions that use it. |
| 6 GHz | an access point of the router's on 6 GHz (a third radio), or a band-6 entry in `wifi.ssid()` with `HasLocalBSS` true. The Internet Box 4 has band-6 entries without it (`priv6g`, `guest6g`), for WLAN-Boxes: the capabilities list their band, but the router has no 6 GHz |
| Ethernet ports | `ETH0` to `ETH4` from `lan.ethernet_port` |
| WireGuard | `wireguard.app_status` |
| WLAN-Boxes | devices of type `wlan box` in `devices.summary` |
| Single functions | a `notAvailable` (404) answer marks the function missing on this router, and its feature hides; so does a 401 that a new login doesn't cure (`notPermitted`). Except for reads of one item by its ID, e.g. `mst.config(id)`, `mst.stats(id)`, `wireguard.client_status(name)`, `events.log(mac)`: there a 404 means that item doesn't exist. |

The probe reads about 15 things, at most 3 at a time. Other refusals leave that capability out without marking anything. It fails if the router can't be reached, the login is refused or the certificate fails the check, and if `DeviceInfo:get`, which every Internet Box has, gives no answer.

## The app

- **Stores**: `@MainActor @Observable` classes, created for the active router and passed down with `.environment`. They hold what the screens show and call `InternetBoxKit`; logic worth testing goes into the package. `AppModel` holds what isn't one router's: storage, the profiles, the demo, settings, navigation and the lock on secrets.
- **RouterStore**: connection state, the profile, capabilities, and the overview for Home; it owns `DevicesStore`, `WiFiStore`, `MoreStore` and `LiveStore`. `refresh()` on appear, on pull-to-refresh and when the app comes back to the foreground; More's screens read when they open. Every read goes through `RouterStore.read`, which sorts out what a failure means: the banner for the connection, a hidden section for a missing function, "Couldn't update" for anything else (01 › *When something's missing*).
- **LiveStore**: Live's engine (04 › *The engine*) and what it has gathered, in memory only. A screen asks for the topics it shows with `.watchLive(_:)`, which watches them while the screen is on show, the app is in the foreground and the router answers. The engine is made once the capabilities are known, and made again when the app talks to the router at its other address or the capabilities change; it stops before a logout. A lost connection or a refused password goes to the banner, once. The pace comes from Settings (`AppModel.livePace`).
- **ChangeCoordinator** runs every change (01 › *Safety*). A screen hands it a `Change`: the function's name in 05 and its arguments, with pyinternetbox's names; the control it belongs to; what it cuts off (`CutOff`); and a question of its own where the catalog has none, e.g. before deleting. Then:
    1. Ask, if the function's question applies (`FunctionCatalog`) or the screen has its own: the question, what will change (secrets as dots) and a red button that says what it does, e.g. "Turn off", "Restart", "Save" or "Delete". The *This iPhone* warning comes with it when the change cuts off this iPhone's connection, as the device list has it (`DevicesStore.thisDeviceConnection`): Wi-Fi off, or the Wi-Fi schedule turned on, while on any Wi-Fi; a network's settings, while on that network and band (5 GHz settings go to 6 GHz too, and an unknown band counts); the guest Wi-Fi, while on it; the VPN turned off, while not on the home network, as this iPhone may be connected through it (`CutOff.vpn`: at home on mobile data, a false alarm that costs the few seconds of the check for the router); a restart or a restore, always, also through the VPN.
    2. Queue it: one change at a time. Its control shows "Waiting…" and is turned off meanwhile. A change whose turn comes while the connection fails as a whole isn't sent: with a refused password, it would log in with it again (08 › H2).
    3. Call the function. For changes that cut this iPhone off, a lost connection counts as expected, also one that takes the answer with it; for the Wi-Fi schedule, only when its times have Wi-Fi off right then (`CutOff.isImmediate`). The banner then says "Reconnecting to Home…", or that the router restarts, and nothing else reads. The coordinator asks the router's address who's there (*Discovery*, without the password) after 5 s for the change to take effect, then every 2 s for up to a minute. After a restart it waits until the router has gone away and answers again, up to 3 minutes; a router that still answers a minute after being asked didn't restart, which reading back shows. If it doesn't answer in time, the banner says why, and an alert says the change can't be checked yet.
    4. Read the setting back and update the stores: each of the catalog's read-back functions has a store's reload (`Reload`); a restart reads everything again. The speed test's screen reads its status itself. A change that says what the stores show once it's done (`Change.shows`), e.g. Wi-Fi off with its access points down, is read back every 2 s until they show it, for up to 30 s, with its control still busy: an Internet Box 5 Pro switches a few seconds after it answers (03 › *Quirks to keep*).
    5. Show the result, or the error in plain words with the router's reasons under *Details*, e.g. "The router didn't accept this change." with "Details: Function execution failed (addStaticLease)". An answer that can't be read isn't shown for a function whose result is secret.

    Questions and failures show in the topmost view with `.changeHost()`: the main view, and every sheet that makes changes, as nothing can show over a sheet from the view below it. A question whose view goes away counts as *Cancel*.
- **Advanced mode**: a Boolean in `UserDefaults`, and a view modifier `.advanced()` that hides what's marked Advanced in 05.
- **Navigation**: a NavigationStack per tab (`TabStack`); on a wide screen, e.g. the iPad's, a `NavigationSplitView` for Live, Devices and More, whose list's selection is the first screen on the tab's path, so the path survives a window that gets narrower or wider. The app has **no URL scheme**: notifications (P7) and the *Open device* action (P6) open a device's screen through the app's own navigation state, a `Navigator` with the selected tab and each tab's path. On the iPad, each window has its own `Navigator` (P8.1, `AppWindow`); `AppModel` keeps them all, to go back to Home in each for another router, and opens notifications and actions in the window in front, the last one that became the key window. The first window takes the `Navigator` a notification used before any window showed, when it started the app.
- **Snapshot cache**: on every refresh, and when the app goes to the background, write what Home and the lists need, **without secrets**, as JSON in the app's Application Support folder, one file per router, keyed by its serial number. It's shown at launch before the router answers, and Shortcuts' pickers use it (06). It holds:
    - Home's overview: the status line, the counts, the Wi-Fi state, router health and alerts;
    - every device seen (its `DeviceSummary` and whether it's blocked);
    - the Wi-Fi networks' names and bands (no passwords);
    - the port forwards and WireGuard clients (names and state, no keys), from when Remote access or Security last read them;
    - when each part was read.

    Jobs outside the screens, e.g. the actions in Shortcuts, add what they read or changed (06 › *RouterAccess*). Writing keeps the newer of each part, the file's or the screens', so the screens don't undo a job's when they haven't read that part since.

    The file has a `version` number. A cache with another version is thrown away, not migrated: it's only a cache.
- **Router profiles**: as JSON next to the cache, also with a `version` number. Each holds:
    - the serial number, name, address, home address (*Discovery*), user name, model and firmware, certificate pin (if any), and when last seen;
    - "password needed", set after a refused login (06 › *RouterAccess*);
    - this iPhone's MAC address on that router (*This iPhone*);
    - the MAC addresses already seen, each with when first seen, and when the device list was last shown: for the "New" badges, "2 new since you last looked", and the new-device alert (06);
    - the boot counter last seen, for the restart alert, and the public IPv4 address last seen, for the public IP address alert (06). The firmware above tells the restart alert about an update.

    The password is in the Keychain, and so are the configurations of the VPN devices this iPhone added (*Security and privacy*).
- **One `Storage` type** reads and writes all of the above, so if an extension is ever added, moving the data into an App Group is one change.
- **Speed test results**: a small JSON file for each router.

## Security and privacy

- **Keychain**: generic passwords on this iPhone only (`…ThisDeviceOnly`), so they don't move to another iPhone or to iCloud:
    - one for each router's password (service `netzli.router`, account = serial number), `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, so actions and background refresh can log in while the iPhone is locked (06);
    - one for each VPN device this iPhone added (07 › P3.8; service `netzli.vpn`, account = `<serial number>/<name>`): its configuration, which the router can't give again, as it doesn't keep the private key. `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, as it's only shown, after Face ID or the passcode. Its comment is its public key, which isn't secret: reading the VPN devices compares it with the router's `PublicKey` without reading the configuration, and deletes the configurations that no longer work (`VPNConfigurations`, 01 › *Remote access*). Never in a file or the snapshot. The demo keeps its configurations in memory, as long as its router.
- **Secrets on screen**: Face ID or the passcode (`LAContext`, `.deviceOwnerAuthentication`) unlocks them for 1 minute. On an iPhone without a passcode there's nothing to check with, so they show without asking. The pasteboard gets them for this device only, for 2 minutes (`UIPasteboard.setItems(_:options:)` with `.localOnly` and `.expirationDate`). While they're unlocked, or a screen with a secret is open, e.g. *Share Wi-Fi* or a VPN device's configuration, a cover hides the app in the app switcher.
- **Logging**: `os.Logger`, with values `.private` by default. JSON that's logged goes through `hideSecrets(_:)`, a port of pyinternetbox's `hide_secrets`, with its key pattern `\w*(password|passphrase|secret|presharedkey|psk|privatekey|wepkey|r0khkey|pin|puk|token)`, plus results labelled as secret. Full request logs only in debug builds.
- **Privacy**: no tracking, no data collected (App Store: "Data Not Collected"): the app talks only to the router, and its links open in Safari. A problem report is posted by the person, on GitHub, and only if they choose to; the app sends nothing, so it's not collected in Apple's sense, which counts what an app sends off the iPhone (*Problem reports*, 00 › D13). `PrivacyInfo.xcprivacy` declares the required-reason APIs used: only `UserDefaults` (CA92.1), as the Release build's symbols show (`nm -u`; 08, 2026-12-04). Info.plist: `NSLocalNetworkUsageDescription`, `NSFaceIDUsageDescription`, `NSPhotoLibraryAddUsageDescription` (*Save Image* for the Wi-Fi's QR code, which iOS doesn't offer without it), `ITSAppUsesNonExemptEncryption = NO` (HTTPS through Apple's APIs only), `NSAllowsLocalNetworking` (*TLS*). Their texts are in `InfoPlist.xcstrings`, which `tools/sync-strings.sh` doesn't update: a new key goes in by hand. The privacy policy and support pages are in `docs/` (*Release*).
- **App lock** (optional, 01): Face ID or the passcode on launch and when coming back after 1 minute. It needs a passcode on the iPhone. The lock and the app switcher's cover are in a window of their own, above the app's sheets and alerts.

## Problem reports

*Report a problem* (01 › *Reporting a problem*, 07 › P10). Nothing leaves the iPhone unless the person posts it: the app opens GitHub in Safari, or the share sheet. Everything in a report is chosen, field by field, rather than taken from a log and cleaned: cleaning misses what nobody thought of.

- **`ProblemLog`** (app): what went wrong, kept for 7 days, at most 100 entries, in a small JSON file in Application Support (`problems.json`); the demo's in memory only, new with each demo. An entry has the time, where (read, change, connection, Live, speed test, discovery, password), the function's name from `FunctionCatalog`, the kind of `RouterError` without its text, the HTTP status, the router's error numbers (`RouterReason.code`), the system's error number for a router that can't be reached, e.g. -1001 for a timeout, and a count: the same problem within an hour adds to the count. Written by `RouterStore.read(_:_:)`, `connectionFailed(_:)` and its connection's states, e.g. not at home, `ChangeCoordinator`'s failures, Live's engine, the speed test, and onboarding's discovery and login. Its types can't hold text, so nothing personal gets in. Not the system log (`OSLogStore`): its messages are text, which can hold anything.
- **`CrashLog`** (app): a MetricKit subscriber (`MXMetricManager`); iOS hands it a crash's diagnostics at the next launch. It keeps, in `crashes.json`, for at most the last 3 crashes of the last 7 days: the time, the build, the exception's type and code, the signal, and the crashed thread's frames, each as the binary's name and the offset into it. Not the exception's message (`MXCrashDiagnosticObjectiveCExceptionReason.composedMessage`), which can hold data. The archives in `build/testflight/` have the symbols (*Release*).
- **`ProblemReport`** (app): the text of 01's example, from the app's state, the active router's profile, capabilities and connection state, the `ProblemLog` and the `CrashLog`. Every value is a version, a number, an enum's case or a function's name. A value from the router or the system, e.g. the firmware, the link type or a binary's name, goes in only if it's a token (`ReportValue.token`: letters, digits and `.,_+-`, at most 32 characters); a function's name only if it's in `FunctionCatalog`. In English, not from the string catalogs. The models that have been tested are `RouterModelName.tested` in InternetBoxKit, which a test checks against 00 › *Supported routers*.
- **GitHub**: `https://github.com/oregonpillow/netzli/issues/new?template=bug.yml&report=…`, or `template=router.yml&title=…&report=…` for *Report how it goes*: issue forms fill a field from the address's parameter of the same `id` (*Issues and contributions*). Values are percent-encoded except letters, digits and `-._~`, as a `+` would be a space. The address stays under 8,000 characters, as GitHub refuses longer ones: the oldest problems are left out first, and the report says how many.
- **`RouterRecording`** (InternetBoxKit): asks the router, through a `RecordingConnection`, for every read function 05 puts in the app, as `capture_fixtures.py` does (*Tools and pyinternetbox*): with their default arguments; for each radio and access point the capabilities name (by number on an Internet Box 4, `wifi0_bcm` and `wl0` as 0, as the script sends them), the internet's interface, the bridge, and each Ethernet port; for each kind of LED, DHCP pool and schedule; and `nmc.wan_status` with its details. Not `nmc.backup` (secret), the event channels, `events.log` (when devices came and went), and the settings of single items: `scheduler.device_schedule`, `mst.config`, `mst.stats` and `wireguard.client_status` (`RouterRecording.leftOut`, with the reasons; a test checks that every read function is asked for or there). The plan is known before the first call, so the screen counts. At most 3 calls at a time, as always (*Session*); each request is kept once, and a function the router refuses is recorded with its error. Losing the router or the login ends it. The file is a fixture (07 › P0.5) with `recorded_by`, e.g. "Netzli 1.0.0 (310)". `ibox-probe record FILE` runs the same on a Mac, and saves `forReport()`'s file.
- **`Fixture.forReport()`** makes the recording safe to post, in this order:
    1. `Secrets.hide`, and the `Anonymizer`, as for the fixtures.
    2. Private IPv4 addresses replaced too (10/8, 172.16/12, 192.168/16, 169.254/16 and 100.64/10), each by one of `192.0.2.0/24` (`TEST-NET-1`), the same one everywhere; not netmasks, or values of keys ending in `Version`.
    3. In the answers, dates and times become `2000-01-01T00:00:00Z` (the router's "never", `0001-01-01…`, stays), and counts of bytes and packets, connection times and devices' data used (`Bandwidth`) 0.
    4. The answers of the functions with the household's own settings reduced to their shape, each value replaced by one of its type (`"…"`, `0`, `false`), and keys that may be names, e.g. port forwarding rules by name, as `key1`, `key2`…; their errors keep only the numbers: `dns.user`, `dns.user_ipv6`, `firewall.dmz`, `firewall.port_forwarding`, `dhcp.static_leases`, `dyndns.hosts`, `http_service.current_user`, `scheduler.complete_schedules`, `scheduler.wifi_schedule`, `mst.get` and `wireguard.*`, marked `"source": "shape"`. Their requests hold only the default arguments.
    5. Last, a check like `capture_fixtures.py`'s: any value or key that still holds a MAC address other than the stand-ins, an IPv4 address outside the stand-ins' ranges (other than masks, loopback and multicast), an IPv6 address outside `2001:db8::/32` and the stand-ins, an e-mail address outside `example.com`, a UUID, or any value of 3 characters or more the `Anonymizer` replaced, e.g. the serial number or a device's name (as a whole word, in any case, but not in the router's words for kinds of devices, `DeviceType`, `Tags` and the like, which the `Anonymizer` leaves too), becomes `"<removed>"`. The `Anonymizer`'s own stand-ins don't count as replaced: in answers anonymized before, such as the demo's, "Device 3" can stand for another device.
- **`RouterAnswersFile`** (app): runs the recording for the report's screen, off the main thread, and writes `forReport()`'s file, `netzli-<model>-<firmware>.json`, in a ZIP file of the same name (`ZipFile`: one file, compressed with the Compression framework's DEFLATE, dated 1 January 2000), to `tmp/Report/`, with complete file protection, for the share sheet. GitHub's iPhone app adds a `.zip` to an issue, but not a `.json`. It's deleted when the screen closes or the switch is turned off, and when Netzli starts. Its log says only that it failed, and the error's type.
- **Tests**: a report with every kind of value, problem and a crash equals a golden text; the demo's report, with a read that fails, holds none of the household's names, MAC or IP addresses, networks or passwords; a problem made from an error with planted text doesn't keep it. Recording the demo's router covers every read function 05 puts in the app or names why not. A scripted router with planted values, e.g. a port forwarding rule "Anna's Plex" to `192.168.1.20:32400`, a VPN client, a public address, an e-mail address, a DynDNS host and a network's name, leaves none of them in `forReport()`'s file. The app's ZIP file holds the `.json`, as macOS's `unzip` and `zipinfo` read it (`ZipFileTests`). A UI test makes a report in the demo, with the router's answers.

## Demo

`DemoRouter` is a `RouterConnection` that answers like an Internet Box 4:

- Its starting state is built from the fixture file in its resources (`Resources/Fixtures/IB4-00.json`: real answers, personal data replaced, 07 › P0.5), with the answers of the `IB4-00-*.json` next to it, which the capture can't record as it only reads, e.g. the Wi-Fi scans ([development.md](development.md) › *Fixtures*). Then it's made into the Müllers' household (01 › *Demo mode*), whose neighbours' networks get made-up names. Answers have the router's real shape, so the decoders and screens see what they'd get from a router.
- **Counters move**: traffic counters grow by simulated activity (a TV streaming 15 Mbit/s, a laptop downloading in bursts, phones idle with small spikes), and the event logs and `getStationStats` are generated from the same simulation, so every chart moves believably.
- **Changes** update the state in memory, so reading again shows them (07 › P3.6). The demo starts fresh each time. A change edits the answers as the router would: a new name goes into every list that has the device, Wi-Fi off takes its access points down, the guest Wi-Fi's too, and a fixed IP address for a device the router doesn't know adds the device. A few reads are worked out from the others, so that one change shows everywhere: a device's schedule from the list of schedules, today's use of a time limit from the limit, and the uptime from the last restart. Schedules and their overrides follow the demo's clock. A restart makes the demo unreachable for 30 s, and the speed test runs for 26 s. A change the demo doesn't know is `notAvailable`, and a test checks that every change the app makes has a handler. What isn't simulated, and what the demo assumes where the router's answer isn't known: 08 › *Decided during implementation*.
- Event channels answer like the router: sysinfo every 5 s, CPU every 126 s. Unlike the router, a new channel first sends the last 20 minutes' that no channel has sent yet, since the demo's router started, so *Router health*'s charts start full, as the traffic charts do from the histories. On a router they start empty, the processor's for up to 2 minutes, as it sends that every 126 s and keeps no history (08 › *Decided during implementation*, 2026-12-11).
- **Files**: a backup is a made-up file, base 64 text like the router's; restoring one restarts the demo's router, which keeps its settings (08 › *Decided during implementation*).

SwiftUI previews use `DemoRouter` (`DemoPreview`, `AppModel.preview()`). UI tests launch with `-demo`, and with these arguments as needed: `-reset` (forget everything first), `-advanced`, `-tab <home|live|devices|wifi|more>`, `-open <screen>` (`internet`, `speedTest`, `blocking`, `remoteAccess`, `security`, `network`, `router`, `shortcuts`, `settings`, `alerts`, `routers`, `about`, `report`, `routerHealth`, `ports`, `port:<name>`, `band:<2.4GHz|5GHz|6GHz>`, `radio:<band>`, `neighbours:<band>`, `vpnClient:<name>`, or `device:<MAC>`), and `-demoFail`, `-demoMissing` or `-demoEmpty <call>`, which make the demo's answers to a call (part of a sysbus path, or `Service:method`) fail, a 404, or empty: for 01 › *When something's missing*; and `-demoDelay <seconds>`, which makes each change take that long, as on a real router, where the demo answers at once; and `-demoSlow <call>`, which makes the reads of a call take 10 s, to see a section's placeholder; and `-demoAlert <newDevice|restarted|ipConflict|publicAddress>`, in debug builds, which sends that alert as a notification about the demo's router 8 s after iOS allowed notifications, as background refresh would, for `AlertTests`. In the demo, this iPhone is the device `02:00:00:00:00:07`, two devices are new, and this iPhone added the VPN device Thomas-Laptop, so its configuration is kept (`DemoHousehold.vpnDeviceAddedHere`).

Its first version (07 › P0.12) only replays the fixture: a read gets the answer recorded for the same call (path, body by JSON equality, and sent with the session or without it, like the request, when both were recorded); anything else is `notAvailable`. It keeps every request and tells reads from changes by the method (`get…`, `_get…`, `list…`, and a list of other reading methods checked against every golden case; downloads read, uploads change), so tests can check that something only reads.

Since P2.9 the household's router (`DemoRouter.household(now:)`) answers Live's reads from one simulation, `DemoTraffic`, and the fixture answers the rest:

- **Devices**: each online device has a place (an access point or a port, as in the device list) and a download and an upload speed made of simple patterns: steady, a wave, or bursts. Their totals have a closed form, so the counters are exact at any moment, also in the router's histories, and never go down.
- **Everything is a sum of devices**: the internet's counters (S1, S2) and the bridge's (S4) are all devices together, an access point's (S3) and a port's (S5) are the devices on it. A Wi-Fi device's history (S6) counts from its side since the router started, the access point's list (S7) from the access point's side since it connected. So the 5 GHz network's speed is its devices' speeds together, and wired + Wi-Fi + guest is the internet.
- **The Müllers' traffic**: the TV streams about 15 Mbit/s, Anna's MacBook Air downloads 180 Mbit/s for 25 s every 4 minutes, the NAS uploads a backup at 35 Mbit/s for 90 s every 10 minutes, phones and iPads are mostly idle with spikes, and the blocked devices are nearly silent.
- **The router's clock** (`Time:getTime`) is the demo's: it starts at `now` and runs. The histories have the router's shape: 100 samples every 10 s for the internet, 72 every 15 s for a port, 100 every 15 s for a Wi-Fi device, and none for wired devices.
- **Event channels** answer like the router (08 › H6, H7): `sysinfo` every 5 s, `cpu` every 126 s, a poll waits for the next event or 10 s, and an unknown channel is HTTP 500 196639.
- A Wi-Fi device's data used (S13, `Bandwidth`) is fixed, in the household.

## Testing

1. **Golden requests: the same requests as pyinternetbox.** A script (task P0.3) calls every function 05 puts in the app, with sample arguments, against a scripted fake router, and writes every HTTP call it makes (method, path, JSON body), with the fake's answers and any `ValueError`, to `Fixtures/golden-requests.json`: `{"pyinternetbox": "<commit>", "cases": [ … ]}`, with cases like this one:

    ```json
    {
      "case": "wifi.set_guest_enabled(enable=True, hours=4)",
      "group": "wifi", "method": "set_guest_enabled",
      "arguments": {"enable": true, "hours": 4},
      "answers": [
        "{\"data\": {\"ConfigurationMode\": false, \"Enable\": true, \"WPSEnable\": true}, \"status\": null}",
        "{\"status\": true}", "{\"status\": true}"
      ],
      "calls": [
        {"verb": "POST", "path": "/sysbus/NMC/Wifi:get", "body": {"parameters": {}}, "auth": true},
        {"verb": "POST", "path": "/sysbus/NMC/Guest:set", "body": {"parameters": {"Enable": true}}, "auth": true},
        {"verb": "POST", "path": "/sysbus/NMC/WlanTimer:setActivationTimer",
         "body": {"parameters": {"InterfaceName": "guest", "Timeout": 4}}, "auth": true}
      ],
      "error": null
    }
    ```

    - `auth`: whether pyinternetbox sent the call with the session (05's *Auth*: e.g. `devices.info` doesn't).
    - `answers`: the fake's answers in order, each the router's JSON as text, or `{"http_status": 500, "body": "…"}` for an HTTP error.
    - `error`: null, or the text of Python's `ValueError`.
    - `case`: the Python call, with a note after a colon where a method has several cases, e.g. `devices.block(mac='aa-bb-cc-dd-ee-ff'): without a schedule`.
    - `task`: only on calls that pyinternetbox sends at once from a thread pool, e.g. `wifi.set_network`'s saves of each band: which task sent it, from 0. The export runs the tasks one after the other, in the order they were started, so each task's calls keep their order. The Swift test answers each task's next call by matching the request (`ScriptedConnection(steps:)`), and compares the calls in the export's order.
    - The export is the same on every run: keys sorted, also in the answers, `time.sleep` patched, the thread pools run in order, and pyinternetbox's full commit. So CI can compare it.

    A Swift test runs each case through a `ScriptedConnection` with the same answers and checks that the calls are equal (JSON equality), or that an input check throws where Python raised. It runs every case whose function is registered, and the parity test checks that `FunctionRegistry` has exactly the functions of `FunctionCatalog` (strict since P4.5; 07 › P0.9). This checks multi-step functions too, e.g. `wifi.set_network` reading the access points first. **No router function ships without a golden case.**

    Files: a download is recorded as `{"verb": "GET", "path": "/backup"}` (the connection adds `?context=`), and an upload as `{"verb": "UPLOAD", "path": "/restore", "field": "restore", "filename": "internetbox.cfg", "sha256": "…"}`. A case that sends a file gives it in its arguments as `file_base64`.
2. **Decoders**: every typed model decodes the recorded fixtures of each model of router there are fixtures for.
3. **Live metrics**: speed calculation, counter resets, history and live samples joined, directions (04), clock offset. Pure functions, many edge cases.
4. **Input checks**: port pyinternetbox's unit tests for its checks (`tests/test_resources.py`): the same good and bad inputs.
5. **UI tests** in demo mode: onboarding to Home, each tab, a change with its confirmation, Advanced mode showing and hiding things (`AdvancedModeTests` opens every screen with it off and on: off, nothing Advanced shows, top to bottom), secrets needing authentication (the simulator asks for its passcode, and takes any), and accessibility (`AccessibilityTests`: VoiceOver not reading placeholders, the week grid by day; and Xcode's accessibility audit on every screen and sheet, only with `TEST_RUNNER_NETZLI_ACCESSIBILITY=1`, as it takes about 22 minutes; 08, 2026-12-03). Screenshots are attached only with `TEST_RUNNER_NETZLI_SCREENSHOTS=1`, e.g. those of the largest text size, to check by eye. What shows only for a moment, e.g. "Copied" for 1.5 s, is checked at once (`expectNow`): a wait looks the first time after about a second, which can be too late.

    With the real router, one test (`RouterTests`) goes through onboarding and opens every tab, and then `LaunchTests` measures the time from a cold start to Home with the saved router (07 › P5.3). `tools/router-ui-test.sh` runs it on a Mac at home, with `IB_PASSWORD` set; without the script it's skipped. The password reaches the app through a named pipe, and only the pipe's path is in the environment: Xcode keeps the environment of the test and the app in the test results and the simulator's log. The app reads the pipe only in debug builds started by UI tests (`-uiTesting`). The test runs in a simulator of its own, which the script deletes afterwards, with the password the app saved and the router's data in its storage and log (XCTest logs what the test looks at); it deletes the test results too.
6. **End to end** (`Tests/E2ETests`), like pyinternetbox's E2E tests (`tests/test_e2e.py`): reads on a real router, and the Everyday changes on the demos and on a real router. Each change test restores what it changed, or changes only a made-up device, `02:00:00:00:00:01`, as pyinternetbox's tests do (`FAKE_MAC`): a locally administered MAC address, which no real device has. It skips if the router has anything for that address, and checks afterwards that nothing is left. Wi-Fi passwords and VPN configurations are compared without being printed, also when a check fails.
    - **On the router**, from a Mac on the home network: skipped unless `IB_PASSWORD` is set. `IB_HOSTNAME` defaults to `https://internetbox.swisscom.ch`, as in pyinternetbox (its `docs/reference/environment-variables.md`); where the Mac's DNS servers aren't the router's, e.g. a Pi-hole, set it to the router's address, e.g. `https://192.168.1.1`, as an Internet Box 5 Pro doesn't answer well by its name then (03 › *Base*). Reads always. Changes need `IB_E2E_WRITES=1`. Disruptive ones need `IB_E2E_DISRUPTIVE=1` too, as in pyinternetbox: Wi-Fi off and on, the networks' names written back, the Wi-Fi schedule, the guest Wi-Fi on and off, the VPN's switch, each band's channel written back, finding a better channel and band steering written back, and a restart. The restart prints its times (08 › H4); the channels' tests print what the radios showed meanwhile, and the scan's test how long each scan took (08 › H27). (pyinternetbox has no `IB_E2E_WRITES`: its tests that change settings are marked `destructive` and run unless excluded. This app is stricter, because agents run its tests.) Only the owner sets these two (07). Each test case has a session of its own, and logs out after it. As in pyinternetbox, a test skips where it would change what the household uses, e.g. the guest Wi-Fi's tests while it's on or its timer runs, and where it would cut the Mac off, unless the Mac is wired to the router.
    - **On the demos**, every time, also in CI: each change test runs on the recording (`IB4-00.json`), the household, and *quiet*: the recording with the guest Wi-Fi off and the port forwarding rule for the VPN's port off. A test skips a demo where it would skip a router like it, and quiet runs the tests that the other two skip: on the recording, the VPN's switch is refused, as port forwarding takes its port; on quiet, it comes on and goes off. Each test case gets a new demo, whose time moves on instead of waiting, so a restart or a speed test takes no time.
7. **`ibox-probe`** (macOS): `swift run ibox-probe call wifi.station_stats --arg id=0` prints the answer, with secrets hidden; `ibox-probe live --seconds 60` (P2.8) runs Live's engine and prints the speeds of 04 every 2 s, then the requests it made and the router's load over the run (`--pace`, `--topics`, `--devices`); `--record FILE` saves the answers in the fixture format (07 › P0.5), with personal data replaced. For checking things on a router quickly, and for the open questions in 08. Its other commands: `info` (model, firmware, serial number and certificate, without the password), `capabilities` (as the app probes them), `functions`, `discover` (as the app looks for the router), `sessions` (08 › H1), `wrong-password` (08 › H2: one login with a wrong password) and `events` (08 › H6, H7: an event channel's events as they come, `--idle` to leave it unpolled for a while). `call --without-password` sends the calls without a session (08 › H3). `record FILE` asks for every read function 05 puts in the app and saves the answers as a report's file (*Problem reports*). `call` refuses functions that change something unless given `--allow-writes`, which agents never use, and functions whose result is a secret (`nmc.backup`); it exits with 1 when the router refuses.

## CI

GitHub Actions (`.github/workflows/ci.yml`), and the same on a Mac with `tools/ci-local.sh`:

- **Build and test**, on GitHub's macOS runner with Xcode 27.2 (`runs-on: xcode-27`, then `xcode-select`): `swift-format lint --strict`, `tools/check-strings.py` (every string in German, French and Italian), `swift test` in the package, XcodeGen and `xcodegen generate`, `xcodebuild test` for the app on an iPhone 17 simulator with iOS 27.2 (unit and demo UI tests; those with the real router or an iPhone skip themselves), the iPad's own UI tests (`IPadTests`, which skip on the iPhone) on an iPad Pro 13-inch (M5) simulator, and a Release build for a device, unsigned, as the tests build for Debug only. Warnings are errors (`-warnings-as-errors`, `SWIFT_TREAT_WARNINGS_AS_ERRORS`). Then `tools/sync-strings.sh` adds the build's new strings to the app's and InternetBoxKit's `Localizable.xcstrings`, which `xcodebuild` doesn't do, and the check fails if that changed a catalog. If it fails, the test results are kept for 7 days. **Only when started by hand** (Actions › CI › *Run workflow*, or `gh workflow run ci.yml --ref <branch>`), as macOS minutes cost (below): before each release (*Release*).
- **Generated files**, on Linux, on pull requests and on `main`: checks out pyinternetbox at the commit in `golden-requests.json`, sets it up with `uv sync --locked`, checks `tools/` with ruff (lines of 140), runs the scripts that write 05, `FunctionCatalog.swift`, `golden-requests.json` and the anonymizer sample's output, and fails if anything differs from what's committed (07 › P0.2).
- **The website builds**, on Linux, on pull requests and on `main`: `zensical build --strict`, as `pages.yml` does, so a broken link fails before the merge rather than after (*Release*).
- **Triage's tests**, in the *Generated files* job: `python3 tools/test_triage.py`, the triage workflow's script with sample issues (*Issues and contributions*).

No router and no secrets in CI. GitHub's macOS runner is too small for the app's UI tests: it has 3 cores and 7 GB of memory for macOS, Xcode and the simulator. With the repository public its minutes are free, but in two runs before 1.0 (08, 2026-12-10) the system's own screens and queries timed out there, in different tests each time, and once the simulator shut down; they all pass on the Mac. The job takes about 75 minutes there, so its limit is 2 hours. The Mac this project is built on has the same Xcode and simulator. So before each push, `tools/ci-local.sh` runs both jobs there, on a clean copy of the commit, so a file that isn't committed fails as in CI. It reads Xcode's version and the simulator from `ci.yml`, refuses another Xcode, and unsets the `IB_` variables. Its summary goes into the pull request's *Tested*: the commit, Xcode, each step, and the number of tests. The app's tests run on two copies of the simulator at once, which Xcode makes and deletes (owner: two, not three, so the Mac isn't pushed to its limits), all but the backup test: in a copy, the file picker gives the app no file, so that test runs alone on the simulator itself after, then `IPadTests` on the iPad simulator. It takes about 30 minutes, rather than 40 on one simulator; it keeps the logs, and the app's test results, only if a step fails. With `--new-simulator` it runs on new simulators of the same kinds, which it deletes after: no files, settings or permissions from earlier runs, as on a clean machine.

## Release

- The name under the icon (`CFBundleDisplayName`) and on the App Store: **Netzli** (08 › Q1). The developer account is the owner's personal one; the bundle ID is `io.github.oregonpillow.netzli` (08 › Q2). Version `MAJOR.MINOR.PATCH` (`MARKETING_VERSION` in `project.yml`); the build number is the number of commits on `main`, so it grows with each build and names its commit.
- TestFlight first, then the App Store. Category *Utilities*, age 4+. `tools/testflight.sh` archives `main` for Release, signed in Apple's cloud, and uploads it to App Store Connect (`--check` only tries the signing); it keeps the archive in `build/testflight/`, for crash reports' symbols. TestFlight's texts are in [app-store.md](app-store.md) › *TestFlight*.
- **App Store Connect API key**: `tools/testflight.sh` signs in with a team key from App Store Connect › Users and Access › Integrations, rather than the Apple Account in Xcode › Settings › Accounts. Xcode lost that account twice in a day, with its keychain entries, and the upload failed ("Failed to Use Accounts") until the owner signed in again (08, 2026-12-11); the key doesn't depend on Xcode's account. Its role is *Admin*, as signing in Apple's cloud needs; a weaker one fails with "Cloud signing permission error". It's in the Mac's login keychain (service `netzli-app-store-connect-key`, account = the key ID, comment = the issuer ID), stored with `tools/testflight.sh --store-key <AuthKey_….p8> <issuer ID>`, which deletes the file Apple lets you download only once. The script writes the key to a file only while `xcodebuild` runs, in a private folder deleted after, and deletes Xcode's upload logs, which hold what it signed in with. Without a key in the keychain it uses Xcode's account, as before. The owner can revoke the key in App Store Connect at any time, and then makes a new one.
- **App Review notes**: "The app manages a home router on the local network. Without one, tap *Try the demo* on the first screen: every feature works with a simulated router."
- The store's texts, the answers to App Store Connect's questions and the App Review notes are in [app-store.md](app-store.md).
- Screenshots taken by a UI test in demo mode, so they're easy to make again: `tools/app-store-screenshots.sh` runs `AppStoreScreenshots` on the simulators App Store Connect asks for, the 6.3-inch iPhone, the iPhone Duo and the 13-inch iPad, in each language, and saves them in `build/app-store/` (app-store.md › *Screenshots*). The demo hides its banner there (`-screenshots`, debug builds only): on the store, it would only puzzle people.
- Before a release, `tools/ci-local.sh --new-simulator` on the release's commit (*CI*): a clean copy of it, on a new simulator, as on a clean machine. Not GitHub's *Build and test*, whose runner is too small for the UI tests (08, 2026-12-10). Then the checks that don't run in CI: the accessibility audit (`AccessibilityTests` with `TEST_RUNNER_NETZLI_ACCESSIBILITY=1`, and the largest text size's screenshots with `TEST_RUNNER_NETZLI_SCREENSHOTS=1`, in English and, with `TEST_RUNNER_NETZLI_LANGUAGE=de`, `fr` or `it`, in each other language); the time to Home on an iPhone (`LaunchTests`, **[owner]**); and the memory with Live open (`tools/memory-soak.sh`).
- The website is `docs/`, built with Zensical (`zensical.toml`) as pyinternetbox's documentation is, at https://oregonpillow.github.io/netzli/. *Home*, *Support* and the *Privacy policy* are for people who use the app. Settings › About and App Store Connect link to https://oregonpillow.github.io/netzli/privacy/ and https://oregonpillow.github.io/netzli/support/ (support is GitHub Issues), so those two pages keep their names. *Development* is for people who build it: `development.md` (building, testing, the router, fixtures), then this specification and [app-store.md](app-store.md). The README is short: the icon, three screenshots, what Netzli does, and links to the website.
- The *Pages* workflow (`pages.yml`) builds it, failing on a broken link, and publishes it when `docs/` changes on `main`; CI checks pull requests the same way (*CI*). Preview it with `uvx --from zensical==0.1.6 zensical serve`.
- Zensical reads Markdown as Python-Markdown does, not as GitHub does: a nested list, or a list item's next paragraph, is indented by 4 spaces; a list starts after a blank line; and a link out of `docs/` is a full GitHub address, as the site has only `docs/`. Escapes, bare links and task lists work as on GitHub (`pymdownx.escapeall`, `magiclink`, `tasklist`).
- Home's screenshots are copies of the App Store's, 600 pixels wide. `images/logo.png` is the app's icon with rounded corners, 256 pixels, for the README and the website's header; `images/icon.png`, 192 pixels and square, is the website's favicon.

## Issues and contributions

GitHub's issues are the one place for problems, ideas and questions (07 › P10).

- **Issue forms** in `.github/ISSUE_TEMPLATE/`, each with the labels it adds. Those about a setup ask people to leave out passwords, Wi-Fi names, device names, addresses and settings, with a box to tick. The app and `tools/triage.py` use the fields' `id`s.
    - `bug.yml`, *Something doesn't work* (`bug`, `needs triage`): what happened, what was expected, how to see it, and the report (`id: report`), which the app fills in (*Problem reports*). For those without the app's report, the router's model and Netzli's version.
    - `router.yml`, *Netzli on a router we haven't tested* (`router support`, `needs triage`): the report, what works and what doesn't, and the router's answers.
    - `idea.yml`, *An idea* (`enhancement`, `needs triage`): the problem it solves and the idea, with a box to tick: 05 leaves some things out on purpose, each with its reason (00 › D3).
    - `question.yml`, *A question* (`question`, `needs triage`), with a link to the *Support* page.
    - `translation.yml`, *Translation issue* (`translation`, `needs triage`): the language, where, what it says, and what it should say.
    - `config.yml`: no blank issues; links to GitHub's private security reporting, which `SECURITY.md` explains, and to the *Support* page.
- **Triage on GitHub** (`.github/workflows/triage.yml`, running `tools/triage.py`, Python's standard library only), when an issue or a comment is posted or edited, except by the workflow itself:
    - It labels the router's model from the report, e.g. `router: IB5-P-00`, or, without the report, from a model's name in 00's table written in the post, e.g. "Internet-Box 4"; and `untested router` when 00's table doesn't say *Tested* ✅.
    - When Netzli's version is older than the latest release, it asks, once, to try the latest.
    - A problem (`bug`, `router support`) without the report, or the router's model and Netzli's version, gets `needs info` and a comment, once, saying how to make the report. A comment from the person who posted it removes the label, and opens the issue again if it was closed for want of an answer (*Unanswered*). Its marks in its comments (`<!-- netzli-triage:… -->`) say what it has done, so it does nothing twice.
    - **Privacy check**: what looks like a MAC address, a public IP address or IPv6 prefix, an e-mail address, a WireGuard key or configuration, or a password written out, becomes "[removed]" in the post, which gets the label `privacy` and a comment that doesn't repeat it. GitHub keeps the post's earlier version, which only the owner can delete: the comment asks them to. Attached `.json` and `.txt` files are checked too, and what's in an attached `.zip`, as the app's file is one; they get the label, as a workflow can't remove them.
    - `tools/test_triage.py` tests it with sample issues, in CI.
- **Unanswered**: issues with `needs info` close, as *not planned*, 14 days after the label without a comment (`.github/workflows/stale.yml`, GitHub's `actions/stale`, every morning); the closing comment says that the report opens it again. Nothing else is marked or closed, and pull requests aren't touched.
- **The owner's triage**: by hand, with the labels and the report the workflow leaves. An agent that drafts replies every morning comes only if many issues come in (07 › P10.6, 08, 2026-12-29).
- **Contributing**: `CONTRIBUTING.md` says what's welcome (fixes, routers, translations; for a new feature, an idea first, as 05 leaves things out on purpose), how (a fork, `tools/setup.sh`, the demo, the tests, and `tools/ci-local.sh`'s summary in the pull request), and the rules (AGENTS). The pull request template (`.github/pull_request_template.md`) asks what changed, why, and how it was tested. `tools/setup.sh` checks Xcode's version and the simulator, as `ci.yml` has them, XcodeGen, uv and jq; writes `App/Config/Local.xcconfig` if it's missing (with a team ID, or without one to build for the simulator only), or adds a team to it; and runs `xcodegen generate`. `CLAUDE.md` links to AGENTS.md, for Claude Code.
- **Agent skills** in `.agents/skills/<name>/SKILL.md`, which OpenCode, Codex and others read; `.claude/skills` and `.github/skills` link to it, for Claude Code and Copilot. An agent opened in the repository finds them without installing anything.
    - `netzli-troubleshoot`: a problem with Netzli, and a Mac on the router's network. Build `ibox-probe`, read the router with it (read only, and never a second wrong password), compare its answers with what the app expects, and write the issue, with the report and, if needed, `ibox-probe record`'s file.
    - `netzli-new-router`: record a router Netzli hasn't been tested on, check the file, add it as a fixture with decoder tests, fix what differs, update 00's table, and open the pull request.
    - `netzli-contribute`: from `tools/setup.sh` to a pull request, as AGENTS says.
- **Pull requests from forks**: `tools/ci-local.sh` runs their code on the owner's Mac, where the router's password and the App Store Connect key are. So the owner, or the owner's agent, reads the change before running it, especially `tools/`, `project.yml`, `Package.swift`, build phases and tests; or runs it on GitHub's runner, which has no secrets (*CI*).

## Tools and pyinternetbox

The scripts in `tools/` are about the app, so they live in this repository. They run in pyinternetbox's environment, with its checkout at `../pyinternetbox` (`uv run python ../netzli/tools/<script>.py` from there), and pyinternetbox doesn't change for them:

- `gen_feature_catalog.py`: writes 05, and from P0.4 `FunctionCatalog.swift`. Its map of tiers, screens, questions and read-back is about the app, not the library.
- `export_golden_requests.py` (P0.3): writes `golden-requests.json` (*Testing*), for the functions in the generator's map.
- `capture_fixtures.py` (P0.5): records the answers of the app's read functions from a real router, with personal data replaced, for decoder tests and demo mode. `ibox-probe --record` can do the same from the Swift side. It only reads, keeps the router's answers in memory only, and checks its work before writing: if anything personal is left, or replacing it changed a call other than in its arguments, MAC addresses and UUIDs (then `DemoRouter` couldn't find it), it fails and writes `<model>.local.json` instead, which git ignores. It lists the text it left that may still hold a name, for the owner's review.
- `anonymize.py`: the rules for replacing personal data, the same as `Anonymizer.swift` (which `ibox-probe --record` uses). The same value gets the same stand-in everywhere, so the answers still fit together: secrets as `hide_secrets` finds them; names of devices and networks, but not the names the router gives devices itself (`Device`, models), which requests use; UUIDs; MAC addresses; e-mail addresses; public IPv4 addresses (private ones stay: they're the same in many homes); IPv6 addresses; public keys; user agents; the vendor data in Wi-Fi scans (`VendorIEs`), which can name a neighbour's access point, its maker and model. The docstring has every rule. `Fixtures/anonymizer-sample.json` holds an input and this script's output for it: a Swift test checks that `Anonymizer` gives the same, and CI that the output is up to date (`--write-sample`).

Changes to pyinternetbox itself are the owner's, like any new router function (AGENTS). Proposals go into a `TODO.md` in the owner's pyinternetbox checkout, which isn't committed, with what was seen. Those of P0 to P3 are all in pyinternetbox 0.4.0 (2026-12-01):

- Its docs: `docs/reference/without-password.md` listed `sysbus.net_dev_stats` as working without a password, but the router refuses it without a session (08 › H3).
- Logins blocked after too many wrong passwords (08 › H2): `APIClient` tells them from a wrong password by the answer's `waittime` and says how long to wait (03 › *Login*), and a refused password isn't sent again.
- Docstrings: an empty `events.poll` answers after about 10 s, not 30 s (08 › H7); `events.log` says what the log holds, and that it's empty for guest devices and devices that aren't connected (08 › H11).
- The usage totals: `metrics.py` and `docs/exporter.md` described `RxBytes` as what the router received from the device, but it's the device's download (08 › H8).
- `wifi.station_stats` takes an access point's name, so guest devices can get live speeds (04 › *Guest Wi-Fi*).
- The VPN's port and port forwarding (08 › H23), with `firewall.enable_port_forwarding`; `dhcp.change_static_lease`; the guest Wi-Fi refused while Wi-Fi is off; `wifi.set_network` saving every band at once (08 › H21); and `devices.remove` deleting the guest Wi-Fi's fixed IP too (03 › *Quirks to keep*).
