# 03 · Router protocol

How to talk to an Internet Box. The examples come from an Internet Box 4 (IB4-00, hardware 4.3, firmware 15.21.36), checked on 2026-11-22 and 2026-11-23; addresses, serial numbers and keys are replaced. pyinternetbox's `utils/APIClient.py` is the reference implementation of everything here.

## Base

- `https://<host>`, where the host is `internetbox.swisscom.ch` or the router's IP address. HTTPS only: the Internet Box 4 and 5 Pro don't serve the API over HTTP. The certificate: 02 › *TLS*.
- **An Internet Box 2** is the other way round: it refuses HTTPS (nothing listens on port 443) and serves its web page and the API over plain HTTP, `http://<IP address>`, with the same requests and the same login. It names itself `SG2-NP-00`, made by Askey. Without the password it answers `DeviceInfo:get` like the others. It has no LEDs, temperature sensors, WireGuard, thermal mitigation or fibre port: those reads answered HTTP 404, and `sysbus.veip` "Object or parameter not found (NeMo/Intf/veip0)". The app finds it over plain HTTP (02 › *Discovery*, *Plain HTTP*). Checked on 2026-12-10 from an iPhone on one with firmware 14.40.10; pyinternetbox's models page has the rest, e.g. its ports `ETH0` to `ETH3` and its radios the other way round, `wifi0_bcm` for 2.4 GHz.
- **The name** `internetbox.swisscom.ch`: the router's DNS answers it with the router's own addresses on the home network, for IPv4 and IPv6. Public DNS servers answer with Swisscom's public addresses, 138.188.117.153 and `2a02:a90:400e::1`. From the home network, the router answers at those too, but:
    - at 138.188.117.153, only requests with `Host: internetbox.swisscom.ch`: with the IP address as `Host`, it drops the connection;
    - at `2a02:a90:400e::1`, from a cable not at all, and over Wi-Fi only the first 12 KB or so of an answer: a 140 KB device list (`Devices:get`) never came, while the router's own addresses and 138.188.117.153 gave it in about 1 s.

    So the app talks to the router at its address on the home network once it knows it (02 › *Discovery*, *Home address*). Checked on 2026-11-24 from a Mac on the router's Wi-Fi and on a cable.

    An Internet Box 5 Pro (firmware 15.21.34) answers at `2a02:a90:400e::1` from a cable too, and takes the login there, but then: the next request on the same connection got no answer, even a 76-byte one, and on a new connection the small answers came but not a 165 KB device list. Over IPv4 at 138.188.117.153 everything came, as on the Internet Box 4. As the system prefers IPv6, the app logged in by its name and then couldn't even read the home address: the password step now looks for it first (02 › *Home address*). Checked on 2026-12-10 from a Mac on a cable whose DNS server was a Pi-hole.
- Every call is a `POST` with a JSON body and `Content-Type: application/x-sah-ws-4-call+json`, except file transfers.

## Requests

Two forms reach the same functions. pyinternetbox uses both: **use the form the Python method uses**.

**`/ws`**: the service and method in the body.

```http
POST /ws
{"service": "Devices.Device.HGW", "method": "getEventLog", "parameters": {"type": "network_xt"}}
```

**`/sysbus`**: the service in the path, its dots as slashes, then `:method`.

```http
POST /sysbus/NMC/Wifi:get
{"parameters": {}}
```

`/sysbus/NMC:getWANStatus` and `/ws` with `{"service": "NMC", "method": "getWANStatus"}` gave the same answer.

## Login

```http
POST /ws
Content-Type: application/x-sah-ws-4-call+json
Authorization: X-Sah-Login

{"service": "sah.Device.Information", "method": "createContext",
 "parameters": {"applicationName": "webui", "username": "admin", "password": "…"}}
```

Answer: HTTP 200 and

```http
Set-Cookie: 6d7167c4/sessid=…; path=/; SameSite=Strict; HttpOnly
```
```json
{"status": 0, "data": {"contextID": "…", "username": "admin", "groups": "http,admin"}}
```

- Success is `data.contextID` plus the cookie. (`status` is `0` here, unlike other answers.)
- The cookie's name is 8 hex digits, a slash and `sessid`; the digits differ between routers. Keep the whole name.
- `applicationName`: pyinternetbox sends `"webui"`, like the web interface. The app sends `"netzli"`, as it names itself in a restart's reason (*Quirks to keep*); the router treats it the same (08 › H1).
- A wrong password gives HTTP 401, no cookie, and `{"status": 1, "data": {}}`.
- **After 5 wrong passwords in a row, logins are blocked for 15 s** (08 › H2). The web interface's code tells a block from a wrong password by the answer's body, whatever the HTTP status: when it has `errors` and the first one has `waittime`, logins are blocked for that many seconds; a wrong password's answer has no `errors`. The app does the same, as pyinternetbox's `_login_wait` does since 0.4.0, and looks for the wait first, before the HTTP status or a `contextID`. A wait is a whole number, a fraction, rounded up, or a text of digits, and never below 0; anything else, e.g. null, `true`, "-3" or "2.5", isn't one. A block isn't a wrong password: say how long to wait, don't log in again before then, and don't ask for the password again.
- One user can have many sessions at once: the Internet Box 4 kept 50 valid, and logging out of one left the others (08 › H1).

Then send with **every** request:

```http
Content-Type: application/x-sah-ws-4-call+json
Authorization: X-Sah <contextID>
Cookie: 6d7167c4/sessid=…
```

> **Both are needed.** With the `Authorization` header but without the cookie, the router still answers HTTP 200, with less data: `NMC:getWANStatus` then has `LinkType`, `LinkState`, `Protocol` and `ConnectionState`, but no MAC or IP addresses. Nothing says that the session wasn't used. Treat a login without the cookie as failed.

The session ends after **600 s without requests** (`HTTPService:get` → `{"SessionTimeout": 600}`), when the router restarts, or at logout. Then requests get HTTP 401: log in again and resend once (02 › *Session*).

**Logout**, with the same `applicationName` as the login:

```http
POST /ws
Authorization: X-Sah-Logout <contextID>
{"service": "sah.Device.Information", "method": "releaseContext", "parameters": {"applicationName": "webui"}}
```

## Without a password

Some functions answer without logging in. Send:

```http
Authorization: X-Sah null
X-Context: null
Accept: application/json, text/javascript, */*; q=0.01
```

`/sysbus/DeviceInfo:get` answers then, which makes it the check for discovery (02):

```json
{"status": {"Manufacturer": "Arcadyan", "ModelName": "IB4-00", "Description": "IB4-00 Arcadyan ch",
            "ProductClass": "IB4-00", "SerialNumber": "…", "HardwareVersion": "4.3",
            "SoftwareVersion": "15.21.36", "UpTime": 248784, "DeviceStatus": "Up", "BaseMAC": "…", …}}
```

An Internet Box 5 Pro answers some of them with less: `NMC/Wifi:get` only with `{"status": {"Status": true}}`, so `wifi.status` logs in (pyinternetbox 0.8.0).

Functions that change settings refuse without a session: HTTP 401. So do reads that need one, e.g. the internet counters (08 › H3):

```json
HTTP 401  {"status": null, "errors": [{"error": 13, "description": "Permission denied", "info": "NeMo/Intf/veip0"}]}
```

Some answer with less instead, as without the cookie: `NMC:getWANStatus` then has only `ConnectionState`, `LinkState`, `LinkType` and `Protocol` (pyinternetbox's `nmc.wan_status()` without `details`). 05's *Auth* column lists the functions that work without a session.

## Answers

| Shape | Meaning | Example |
| --- | --- | --- |
| `{"status": X}` | X is the result | `NMC/Wifi:get`, `NeMo/Intf/veip0:getNetDevStats` |
| `{"status": true, "data": X}` | X is the result (functions with output parameters) | `NMC:getWANStatus` |
| `{"status": null}` | done, for some setters | `NeMo/Intf/wl0:setWLANConfig` succeeds like this |
| `{"status": false}` | nothing there | `Scheduler:getSchedule` for a device without a schedule |
| `{"status": null, "errors": [...]}` | refused | below |

The useful part, as pyinternetbox's MCP server takes it (`_body`): when the only keys are `status` and `data`, take `data` if it's there, otherwise `status`.

**Errors** come with an HTTP error status, and sometimes with HTTP 200 (e.g. `setWLANConfig`): **check both**.

```json
HTTP 404  {"status": null, "errors": [{"error": 196618, "description": "Object or parameter not found", "info": "getNetDevStats"}]}
HTTP 401  {"status": null, "errors": [{"error": 13, "description": "Permission denied", "info": "NeMo/Intf/eth0"}]}
```

- **401 without a valid session**: log in again, resend once.
- **401 "Permission denied" with a valid session**: the admin account may not do this, e.g. the Ethernet ports' counters (`NeMo/Intf/eth0:getNetDevStats`). Don't log in again in a loop: a second 401 is final (`notPermitted`).
- **404 "Object or parameter not found"**: this router doesn't have the object or function. A capability is missing, not an error (02 › *Capabilities*).
- Show `description` and `info` to the user under *Details*, e.g. "Invalid port-range (InternalPort, ExternalPort)".

Some answers contain JSON as a string inside the JSON, e.g. the speed test's: `"{\n\t\"event\":\t\"IDLE\"\n}"`. Decode those strings too (pyinternetbox's `decode_nested_json`).

## Files

**Backup** (`nmc.backup`): `GET /backup?context=<contextID>`, with the session's headers and cookie. The answer is the configuration file: base 64 text, in lines. It contains the router's passwords, so it goes straight to Files' save dialog, after Face ID or the passcode, and isn't kept. The router keeps the dates of its last two backups.

**Restore** (`nmc.restore`): `POST /restore` as `multipart/form-data`, with the field `context` (the context ID) **first**, then the file in the field `restore`, named `internetbox.cfg`, type `application/octet-stream`. The answer is an HTML page: it worked if it contains `restore-success`, which the page passes to the web UI (`parent.fire('sah:models:System:state', 'restore-success')`). The web UI counts any other state as a failure, and so does the kit (`unexpectedAnswer`, as pyinternetbox's ValueError). The router then restarts. Not always: a minute after it had started, the tested box took a restore, went away for a few seconds, and didn't restart, so the app checks that `BootCounter` went up (08 › H28). 200 s timeout for both.

Before sending, the file is checked as pyinternetbox's `_read_backup` checks it, and nothing is sent if it isn't a backup: "\r\n" becomes "\n", as files saved on Windows have them, and without its whitespace it must be base 64 as Python's `b64decode(validate=True)` takes it, and not empty: only base 64's letters, at most two "=" at the end, in groups of 4. Apple's decoder takes more, e.g. "TmV0emxp=", so the kit checks the letters itself. How long the router takes to restart after a restore, and whether the settings and the password come back as they were: 08 › H28.

## Event channels

The router pushes events to subscribers. Live metrics use them (04).

**Open** a channel with its subscriptions:

```http
POST /ws
{"service": "eventmanager", "method": "open_channel", "parameters": {"events": [
  {"service": "Devices.Device.HGW", "event": "sysinfo", "data": {"types": "sysinfo"}},
  {"service": "Devices.Device.HGW", "event": "cpu"},
  {"service": "Devices.Device", "event": "wifi_device_updated"},
  {"service": "Devices.Device", "event": "eth_device_updated"}
]}}
→ {"status": {"channelid": 42, "events": []}}
```

**Poll** it in a loop:

```http
POST /ws
{"service": "eventmanager", "method": "get_events", "parameters": {"channelid": 42}}
→ {"status": {"channelid": 42, "events": [
     {"data": {"handler": "Devices.Device.HGW",
               "object": {"reason": "sysinfo", "attributes": {"HGW": {"Timestamp": "2026-11-22T16:56:09Z", …}}}}}
   ]}}
```

- **A poll answers at once** when events are waiting, otherwise after **10 s** with `"events": []` (✅ 08 › H7). Poll again straight away: a channel that isn't polled for about 10 s is closed (it survived 8 s; after 11 s it was gone). A waiting poll uses no processor time on the router, so it has its own timeout and doesn't count towards the limit of 3 requests (02 › *Session*).
- **A poll on a channel that's closed or unknown** is refused with HTTP 500 and the error `{"error": 196639, "description": "Function execution failed", "info": "get_events"}`. Open a new channel then.
- Channel IDs count up across sessions (97 to 103 in an afternoon on the tested box). After a new login, open a new channel.
- There's no call to close a channel: stop polling it.
- `subscribe` and `unsubscribe` change an open channel's subscriptions (same parameters, plus `channelid`).
- `{"handler": "NMC.Wifi"}` style subscriptions exist too: see pyinternetbox's `events.py`.

Payloads seen: 04 › *Examples* (S8 and S9).

## Quirks to keep

pyinternetbox's methods already handle these; when porting, keep them. Each one is in the method's docstring.

- **MAC addresses**: devices are keyed by the upper-case, colon-separated MAC (`normalize_mac`). Daily time limits (MST) are keyed by the lower-case MAC without separators (`_mst_id`), with `"subject": "MAC:<MAC>"`.
- **Schedules**: times are seconds since Monday 00:00 (one week = 604 800). **The router silently drops a period that runs past Sunday midnight** (begin > end): split it in two, then sort and merge (`scheduler._blocked_periods`). Blocked periods have `"state": "Disable"`. `"value": "Disable"` in an answer means blocked right now.
- **Blocking a device** (`devices.block`) turns its schedule on: one that blocks all week if it has none, the existing schedule otherwise, so a device with a schedule is only blocked when the schedule says so. An override that allows access is ended first, and its daily time limit turned on. Unblocking turns both off but keeps them, so every device that was ever blocked without a schedule of its own keeps an all-week schedule that's off (the tested box had two). *Internet blocking* leaves those out (01 › *Internet blocking*). How the app shows this: 01 › *Devices* (*Internet blocking*).
- **Overrides** (`scheduler.override_device_schedule`): `until_next_change` sends `Scheduler:overrideState` (until the schedule next switches the other way); otherwise `Scheduler:overrideSchedule`, which lasts until set back to `schedule`. A schedule's `scheduleInfo` shows them: `override` for a lasting one, `temporaryOverride` for the other. While the schedule is off, `value` isn't its state: the tested box showed `Unsynchronized` for one that had long been off, and pyinternetbox's tests saw `Enable` (the schedule's `def`) right after unblocking. Only `"enable": true` with `"value": "Disable"` means blocked now.
- **Restarts** (`nmc.reboot`): the app sends the reason `"Netzli"` (the web UI sends `"WebUI"`, pyinternetbox `"pyinternetbox"`). The boot history shows it as `ShutdownReason`. The router keeps answering for about 20 s; `DeviceInfo:get` answers again after about a minute, logging in works a second later, and the internet is up after about 75 s, 2.4 GHz Wi-Fi after about 80 s and 5 GHz after about 2 minutes 20 s. A session from before the restart has ended: HTTP 401 (08 › H4, an Internet Box 4).
- **The boot history** (`nmc.reboot_history`) is keyed by each start's number, the same count as `nmc.reboot_info`'s `BootCounter` (the tested box kept the last 10). Each start has its `BootDate` and `BootReason`, and the `ShutdownDate` and `ShutdownReason` of the shutdown that ended it. So why a start happened is in two places: its own `BootReason` (`POR` when switched on, also after a power cut; `NMC` after a restart that was asked for; `Watchdog` when the router restarted itself) and the start before it, whose `ShutdownReason` is the reason given to `NMC:reboot`, or `Upgrade` for a firmware update, which the tested box followed with a `Watchdog` start. A start without a recorded shutdown has the date `0001-01-01T00:00:00Z`: the power went off, or it's the current start. A restore (`nmc.restore`) looks like the router restarting itself: a `Watchdog` start after a shutdown with an empty `ShutdownReason`, and `RebootSinceLastUpgrade` starts again at 1 (08 › H28).
- **WireGuard's answers** are keyed by the router's object paths, with an empty entry for the list itself: `{"WireGuard.Server.1.Client.": {}, "WireGuard.Server.1.Client.1.": {"Alias": "…", …}}`. Clients are addressed by their alias in paths (`…/Client/<alias>/InfoStats:_get`).
- **The guest Wi-Fi's timer**: `NMC/WlanTimer:getActivationTimer` answers the seconds left until the guest Wi-Fi turns off, and 0 when it stays on: 3600 right after it's set for 1 hour, 3595 five seconds later. It goes on counting down after the guest Wi-Fi is turned off. `ActivationTimeout` in `NMC/Guest:get` is when it turns off, as a Unix time, and 0 when it stays on; it too stays after the guest Wi-Fi is turned off. Setting the timer to 0 sets both to 0. Once the timer has run out, `getActivationTimer` is refused, with HTTP 500 and the errors 1245187 "Time left is not valid (<0)" and 196639 "Function execution failed": the web UI reads that as no timer, and so does `WiFi.guestSecondsLeft()` (08 › H25, an Internet Box 4).
- **IP address conflicts** (`NMC:getIPConflicts`): `{}` without conflicts. The web interface reads the answer's values as lists of device keys (MAC addresses) and marks those devices (`setConflicts` in its code), so the answer is probably `{"<address>": ["<MAC>", …]}`; no conflict has been seen yet. It checks only while `NMC:get` has `IPv4AddressConflictDetection` on, which the tested box had off.
- **Removing a schedule** that was turned on with `enableSchedule` is ignored until it's turned off: turn it off first (`remove_device_schedule`).
- **Forgetting a device** (`devices.remove`): only offline devices (a connected one reappears straight away). Delete its fixed IPs first, on the home network and on the guest Wi-Fi (deleting one after the device brings the device back), then its schedule and time limit, then the device.
- **Fixed IP addresses** (`dhcp.add_static_lease`): the router refuses another address for a device that has one in the pool, with HTTP 500 "Lease is already static", and keeps the one it has. `dhcp.change_static_lease` (`setStaticLease`) changes it in place, only for a device that has one there. The device gets the new address when it next renews its lease, e.g. when it reconnects. In the guest pool, the router refuses an address outside its network (10.128.0.0/16) and its own. Deleting a fixed IP can leave the device's lease on the address, which `getStaticLeases` and the device list don't show; only the DHCP server's `LeaseNumberOfEntries` counts it (pyinternetbox's `dhcp.server_pool`). Until the lease ends (the pool's `LeaseTime`: 30 days at home and 23.5 hours on the guest Wi-Fi on the tested box) or the router restarts, the router refuses the address to any other device: `addStaticLease` with HTTP 500 "IP address already reserved for other lease (\<address\>)", and `setStaticLease` with "Invalid parameter value". Once, after such a refused `setStaticLease`, deleting the fixed IP took it off `getStaticLeases`, but the DHCP server still counted it (`StaticAddressNumberOfEntries`), and a restart brought it back, with a new device entry (2026-12-02, an Internet Box 4).
- **Thermal mitigation** (`mitigation.status`): `{"status": {"Status": …}}`. It's on only for `Mitigation`, as the router's web page reads it; otherwise it was `Disabled` on an Internet Box 4 and `Monitoring` on an Internet Box 5 Pro (15.21.34), at 70 °C.
- **Wi-Fi settings** (`wifi.set_network`, `set_guest_network`): send the access point's whole `SSID` and `Security` (`KeyPassPhrase`, `WEPKey`, `ModeEnabled`) through `setWLANConfig`, keeping what doesn't change. `set_network` also sends `SSIDAdvertisementEnabled` (whether the network is visible); `set_guest_network` doesn't, so the guest network can't be hidden. The router answers `{"status": null}` when it accepts. Bands with the same name need the same password. On a router without 6 GHz Wi-Fi of its own, e.g. an Internet Box 4, the 5 GHz settings are copied to the 6 GHz entry for WLAN-Box 3 extenders (`_copy_to_6ghz`), ignoring errors like the web UI. A router with its own, e.g. an Internet Box 5 Pro, has a 6 GHz access point (`vap6g0priv`) with settings of its own, as on its web UI's 6 GHz page: the 5 GHz settings don't go there, and `band: "6GHz"` changes it. The main and guest names and passwords must differ. Each access point gets a call of its own, and since pyinternetbox 0.4.0 they're sent at once, as the web interface does: one after the other, a device on the first one could lose its connection before the last was sent (08 › H21).
- **Wi-Fi on or off** (`wifi.set_enabled`): send `Enable` and `Status`, and keep `ConfigurationMode` as it is. An Internet Box 5 Pro refuses `Status` as read-only and takes `TempEnable`, like its web UI: send `TempEnable` when `wifi.status` has it (pyinternetbox 0.8.0, firmware 15.21.34).
- **Switching after answering**: an Internet Box 5 Pro answers `wifi.set_enabled` and `set_guest_enabled` before it switches, a few seconds later. Turning Wi-Fi or the guest Wi-Fi off and on again within seconds left it in the wrong state, e.g. Wi-Fi off, and twice made Wi-Fi go down and up every minute for minutes (pyinternetbox 0.8.0). The switch's setting (`Enable`) changes at once; the access points' `VAPStatus` follows. So the app reads back until the setting and an access point show the change (one up for on, none up for off), for up to 30 s, and keeps the switch busy meanwhile (`Change.shows`), as pyinternetbox's tests wait for the access points.
- **Guest Wi-Fi on** sets the activation timer as a second call (`Timeout` in hours, 0 = stays on). Setting the timer turns the guest Wi-Fi on, also with 0, so turning it off sends only `NMC/Guest:set` (08 › H25). There's no call for the timer alone: to change how long a guest network that's already on stays on, turn it on again with the new time. While Wi-Fi is off, the router accepts the guest Wi-Fi's switch but turns all of Wi-Fi back on with it, which takes about 20 s (pyinternetbox 0.4.0, seen on an Internet Box 4): refuse, as Wi-Fi has to come on first.
- **Channels** (`wifi.set_channel`, `search_channel`): only offer what the web UI offers (`_5GHZ_CHANNELS`, the radio's `PossibleChannels` for 2.4 and 6 GHz, and `_BANDWIDTHS`). On an Internet Box 5 Pro, 6 GHz offers channels 1 to 93, every fourth, and 80 MHz, 160 MHz or `Auto` for 160 or 320 MHz; its 6 GHz radio wrote the width it used as `"320MHz-1"` (`CurrentOperatingChannelBandwidth`): 320 MHz, in the first of the two ways 320 MHz channels can lie on 6 GHz. The app shows it as "320 MHz". On 5 GHz channels 52 to 112 the router listens for radar for about a minute first. A new channel goes to the radio through its access point's `setWLANConfig`, under `wlanradio` and the radio's name: `Channel` with `AutoChannelEnable: false`, or `AutoChannelEnable: true` alone, and `OperatingChannelBandwidth` when a width is given, which the app does only when it changed. The guest Wi-Fi shares the radios, so its channel changes too. A radio (`NeMo/Intf/wifi<N>_bcm:get` on an Internet Box 4, `NeMo/Intf/rad5g0:get` on an Internet Box 5 Pro: by its name, as the access points list it) has the width it's set to (`OperatingChannelBandwidth`, e.g. `Auto`) and the one it uses (`CurrentOperatingChannelBandwidth`, e.g. `160MHz`); `PossibleChannels` and `ChannelsInUse` are lists in a string (`"36,40,44"`); `ChannelChangeReason` was `MANUAL` for a channel set by hand and `CSM` for one the router chose; `AutoChannelSelecting` should be true while the router looks for a channel, but the tested box never showed it, read every 2 s (08 › H27). The tested box had chosen 5 GHz channel 52 itself, at 160 MHz, from `PossibleChannels` 36 to 140: more than the web UI offers, so the app shows a channel it doesn't offer as it is, and keeps it in the list. `startAutoChannelSelection` (*Find a better channel now*, "Search again" in the web UI) only while the channel is automatic: pyinternetbox refuses it otherwise (wifi.py: search_channel). Finding a channel may take a minute.
- **A band on or off** (`wifi.set_band_enabled`): `PersistentEnable` in the band's radio (`wlanradio`), through `setWLANConfig` on its access point, as for channels; it answers with a null status. The radio's own answer (`NeMo/Intf/<radio>:get`) has `PersistentEnable` at once, and `RadioStatus` follows: a band takes about 20 seconds to come back on, so the switch reads it back until both show the change. On an Internet Box 5 Pro (firmware 15.21.34) it was quicker: each band's radio showed as down 2 to 4 s after it was turned off, and as up again at once when it was turned back on, its network within 30 s (the router test `bandOffAndOn`, 2026-12-11, from a Mac on a cable). Every network on the band goes down, the guest Wi-Fi's too. Wi-Fi turned off and on keeps each band's setting. On an Internet Box 5 Pro (firmware 15.21.34), a band that's off turns off Wi-Fi 7 multi-link (MLO) for the others too (`MLDStatus` "BSSDisabled"), and once, with 6 GHz off, after a restart, 5 GHz showed as up but no device could join it until Wi-Fi was turned off and on again (pyinternetbox's docstring).
- **Band steering** (`SSW/Steering:get` and `:set`, `Enable`): the web UI turns it on only when the 2.4 and 5 GHz networks have the same name and password, and pyinternetbox refuses it otherwise, before anything changes. The last access point on a band stands for it.
- **Wi-Fi scans** (`NeMo/Intf/<radio>:scan`): `{"status": [...]}`, a list of the networks the radio hears. Each has `SSID` (empty for a hidden network), `BSSID`, `Channel`, `CentreChannel` (the middle of the channels it uses, e.g. 42 for 36 at 80 MHz), `Bandwidth` in MHz, `RSSI` and `SignalStrength` (the same, in dBm), `Noise`, `SignalNoiseRatio`, `SecurityModeEnabled`, `EncryptionMode`, `OperatingStandards` (`"a,n,ac,ax"`), `MFPConfig`, `WPSConfigMethodsSupported`, and `VendorIEs`: the data each access point adds about itself, which can name its maker and model. They're the neighbours' networks: the app keeps them only in memory, and the fixtures have made-up names, with `VendorIEs` emptied by the anonymizer (rule 10). The tested box heard 18 networks on 2.4 GHz and 19 on 5 GHz. pyinternetbox labels the scan a write, as it's an action, but it changes no setting. It took about 2 s on each band (08 › H27). An Internet Box 5 Pro took about 20 s on 2.4 GHz and 38 s on 6 GHz, so the app waits up to 2 minutes for a scan (`WiFi.scanTimeout`, pyinternetbox's `SCAN_TIMEOUT`), instead of 30 s.
- **Port forwarding** (`Firewall:getPortForwarding`): `{"status": {"<ID>": {…}}}`, keyed by each rule's ID, with `Description` (its name), `Origin`, `Enable`, `Protocol`, `ExternalPort` and `InternalPort` as text (`"443"`, `"8000-8010"`), `DestinationIPAddress`, and `SourcePrefix`, `""` for connections from anywhere. The protocol is `"6"` (TCP), `"17"` (UDP) or `"6,17"` (both). `setPortForwarding` with `origin: "webui"` makes the rule's ID from the `id` it's sent: `webui_` and the name (firewall.py), and answers with it, e.g. `"webui_minecraft"`. Sent with an ID that has `webui_` already, as the web UI's switch and `enable_port_forwarding` do, it changes that rule in place. So rules made by the web UI and the app have `origin: "webui"` and the ID `webui_<name>`, as all of the tested box's did, but nothing stops another tool from making one whose ID isn't `webui_` and its `Description`: saved by its name, it would become a second rule. The app changes only rules whose ID is `webui_` and their name, and that take connections from anywhere, as `setPortForwarding` sends no `SourcePrefix` (`PortForwardingRule.isEditable`); the others it can turn on or off, and delete. A rule's switch (`firewall.enable_port_forwarding`) sends the whole rule again with `enable`, then `Firewall:commit`, and answers with its ID. As in the web UI, that works for rules that devices opened themselves with UPnP (`origin: "upnp"`), sent with an empty `sourcePrefix` and `UPnPV1Compat: true`, but such a device may open its port again while UPnP is on. Rules with another origin, e.g. the router's own `internal` or `cwmp` for the provider's remote management, aren't in the web UI: leave them alone. A rule is named by its ID, its ID without `webui_`, or its `Description`, which isn't unique. Deleting one sends its ID with `origin: "webui"`, then `Firewall:commit`. There's no call to rename a rule, as its name is in its ID: the app deletes it, then makes it again with the new name and the same settings, deleting first as the router may not take two rules for the same port. If making it fails, it makes the rule again as it was.
- **The web UI's checks** for a rule, which the app makes too, as it's typed (01 › *Security (A)*): a name of 1 to 40 printable ASCII characters (`/^[ -~]+$/`), not another rule's; ports from 1 to 65535, a range from the lower to the higher; not port 7547, which the router keeps for the provider's remote management (TR-069); and no port that another rule forwards with one of the protocols, on or off, whoever made it, except `cwmp` rules and the rule that's changed. A range on the device goes to one port, or to the same range (pyinternetbox's `set_port_forwarding`). The web UI lists the rules by their first external port (`parseInt` of `ExternalPort`), and so does the app.
- **The devices** that the web UI offers for a rule: connected ones with an IPv4 address, and offline ones with a fixed IP, at that address; for the DMZ, connected ones. Not devices on the guest Wi-Fi, VPN devices (`Layer2Interface` `vpna_bridge`, or the tag `vpnclient`) or TV boxes (the tag `tvbox`). A VPN device's MAC address starts with `76:70:6E:` ("vpn"), which the web UI checks too: "Cant set rule to the VPN IP Address". The app offers the same devices for both, at a device's fixed IP when it has one, and knows a TV box by its type (01 › *Security (A)*).
- **The firewall's levels** (`Firewall:getFirewallLevel`, `getFirewallIPv6Level`, each with `{"level": …}` to set it, answering `true`): `Low`, `Medium`, `High` or `Custom` for IPv4, and `Off`, `Medium`, `High` or `Custom` for IPv6. The web UI sets both with one picker, sending the two at once: *Off* (`Low` and `Off`), *Standard* (`Medium` and `Medium`) and *Strict* (`High` and `High`), and shows the mode by the IPv6 level alone. In all three, it says, "IPv4 data traffic can only be initiated from the home network to the Internet." The app does the same, but one after the other: IPv6 only once IPv4 worked (08).
- **UPnP**: `Firewall:get` has `UpnpPortForwardingEnable`, which `Firewall:set` `{"UpnpPortForwardingEnable": …}` sets, answering `true`.
- **The DMZ** (`Firewall:getDMZ`): `{"webui": {"DestinationIPAddress": …, "Enable": …}}`, or `{}` without one. `setDMZ` with the ID `"webui"` answers `"webui"`; `deleteDMZ` takes `{"id": "webui"}`.
- **DNS servers for devices** (`NMC/DHCPv4/DNSServers/User:get`, and `DHCPv6` for IPv6): `{"status": {"DNSServers": "1.1.1.1,9.9.9.9", "Source": "User"}}`, the addresses as one text separated by commas, and `""` for the router itself. `:set` takes `{"DNSServers": …}` in the same form, and answers `true` (seen on 2026-12-03, writing the owner's servers back, with the owner's permission). Its checks are the web UI's two fields' (`_join_servers`): at most 2, each an address of the version, without spaces around it; IPv6 addresses in their short form, as Python writes them (`2620:fe::fe`). Like Python, the kit refuses IPv4 addresses with leading zeros (`01.1.1.1`), which Apple's `inet_pton` accepts, so `IPv4Address` parses them itself; and IPv6 addresses with a zone (`fe80::1%en0`), which Python accepts (pyinternetbox's TODO). On the owner's router (2026-12-03, IB4-00, 15.21.36), the IPv4 list is empty and the IPv6 one holds a public address that isn't one of the router's (`lan.ipv6_configuration`'s `DNSServers` is the same), probably set in the web UI.
- **The VPN's port**: the router doesn't reliably refuse a port forwarding rule for the UDP port of its WireGuard VPN server (`ListenPort`, 51820 on an Internet Box 4). With one, turning the VPN on sometimes works without an error, and the VPN only takes the port once the device's connections end; the web UI sometimes says "Unknown Error" (08 › H23). So, as pyinternetbox 0.4.0 does, refuse both before anything changes: turning the VPN on while a rule forwards its port (`wireguard.set_server_enabled`), and turning such a rule on, or making one, while the VPN is on (`firewall.enable_port_forwarding`, `set_port_forwarding`). A rule counts when it's on, forwards UDP (`"17"` or `"6,17"`), and its external port or range has the port. A router without WireGuard answers 404: nothing to check.
- **Firewall changes** that pyinternetbox follows with `Firewall:commit` need it here too.
- **WireGuard clients** (`wireguard.add_client`): add, set `Enable` and `IntranetAccess`, then `GeneratePrivateKeyAndGetQRConfig`, which returns the `[Interface]…` configuration. The router writes its public IPv4 address as the endpoint: put the chosen endpoint in its place. If a step fails, delete the half-made client. The router doesn't keep the private key: only the client's `PublicKey`, in base 64 (32 bytes on the tested box), which is the public key of the configuration's `PrivateKey` (X25519, as for any WireGuard peer; seen on the tested box, 08 › H26). So the app keeps the configuration itself, and tells by the key whether one kept for a name still belongs to the router's client of that name (01 › *Remote access*). Clients have a `PreSharedKey` too: a secret, which the app leaves out.
- **Units in answers**:
    - fibre optical power in thousandths of a dBm (`SignalRxPower: -18500` is −18.5 dBm)
    - fibre line rates in kbit/s
    - Wi-Fi link rates (`LastDataDownlinkRate`) in kbit/s
    - load averages multiplied by 65 536
    - memory in bytes in the sysinfo event (`mem_unit: 1`), in kB in `DeviceInfo/MemoryStatus:get` (`devices.memory_status`)
    - uptime in seconds
    - times as ISO 8601 UTC (`2026-11-22T16:56:09Z`). `0001-01-01T00:00:00Z` means "never".
- **Speed test**: the service is `com.vestiacom.speedtest/com/vestiacom/speedtest.com.vestiacom.speedtest`, with the methods `TestStart` (`{"origin": "webui", "waitforlanresult": "false"}`) and `TestStatus`. While a test runs, `event` names the phase: ping, download, upload, then `*_DONE` with `average`, and in between `current_value`. Results disappear when the test ends, so poll every second and keep them (see `run_speed_test` in pyinternetbox's MCP server).
