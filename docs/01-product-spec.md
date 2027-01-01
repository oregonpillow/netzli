# 01 · Product specification

What the app does and how it behaves. How it's built is in 02; which router function each feature uses is in 05.

## Principles

1. **Plain language.** Say what happens, in everyday words: "Block internet", "Turns off in 3 hours", "Every device on Wi-Fi will lose its connection". Router terms (ToD, MST, MIBs, VAP) never appear outside Advanced mode, and only where there's no better word.
2. **Everyday first.** The everyday features are always there. A handful of advanced settings need *Advanced mode* (Settings), which is off by default. With Advanced mode off, the app should feel like a simple, friendly app for the home network. The rest of what pyinternetbox can do is left out (D3); *About* points to pyinternetbox and the router's web page for it.
3. **Safe.** Changes that cut someone off ask first, and say so when they'll cut off this iPhone too. After every change, the app reads the setting back from the router and shows what the router says.
4. **Honest data.** Show how fresh data is ("Updated 4 s ago"), how detailed it is ("every 15 s"), and when a number is an estimate. Don't show data the router doesn't have as if it did.
5. **Quick.** On launch, show the last known state at once, then refresh it. Never leave a blank screen with a spinner if there's something to show.
6. **Private.** Everything stays between the phone and the router (D4). Secrets are hidden until Face ID or the passcode unlocks them.

## Navigation

iPhone: a tab bar with five tabs. iPad (P8.1): the same tabs at the top, which become a sidebar with the button next to them, and start as one in landscape. On the iPad, Live, Devices and More show their list and what's chosen in it side by side, with "Choose a device" or "Choose a row" until something is; the other tabs, and the iPad in a narrow window, e.g. in Split View, show a stack as on the iPhone. Each window has its own tabs and screens. A keyboard's shortcuts: ⌘R refreshes the screen in front, as pulling down does, and ⌘1 to ⌘5 show the tabs. A Mac with Apple silicon runs the iPad app, in a window (00 › *Not goals*). It speaks of an iPad there, e.g. "This iPad", as macOS tells the app it's on one; the problem report names the Mac.

| Tab | Purpose |
| --- | --- |
| **Home** | Is everything OK? The main facts, alerts and quick actions. |
| **Live** | What the network is doing right now, and how much each Wi-Fi device has used. |
| **Devices** | Everything that is or was connected, and what can be done with each device. |
| **Wi-Fi** | The Wi-Fi and guest networks: on or off, names, passwords, sharing. |
| **More** | Internet, speed test, internet blocking, remote access, network, router, security (A), Shortcuts, settings. |

Screens marked **(A)** below, or sections and actions inside screens marked so, only show with Advanced mode on.

## Onboarding

1. **Welcome**: what the app does, in two lines, and that it isn't from Swisscom. Two buttons: *Get started* and *Try the demo*.
2. **Local network**: explain why the app needs to reach devices on the home network, then trigger iOS's *Local Network* permission prompt (the first request to the router does it). If it's denied, explain how to allow it in Settings.
3. **Find the router**: automatic (02 › *Discovery*). Show what was found, e.g. "Internet-Box 4 found at 192.168.1.1", with the model from the router. If nothing is found: "Connect to your home Wi-Fi", *Try again*, *Enter address* (a host name or IP address), and *Report a problem* (*Reporting a problem*), as Settings can't be reached yet.
4. **Password**: "The password of your router's web page, internetbox.swisscom.ch." The user name defaults to `admin`; a small *Other user* link reveals the field. Check it by logging in. If it's wrong: "The router didn't accept this password." After 5 wrong passwords in a row the router refuses logins for a moment (03 › *Login*): "Too many wrong passwords. Try again in 15 seconds.", with the router's wait counting down, and the button turned off until then. For a router without encryption, the Internet Box 2 (02 › *Discovery*, *Plain HTTP*), a second note: "This router doesn't encrypt its connection: your password and settings cross your home network unencrypted, as they do on its web page." More › Router says it too, under the model.
5. **Name it**: suggest the router's model, e.g. "Internet-Box 5 Pro", or "Home" in the user's language, e.g. "Zuhause", when the router doesn't say (08, 2026-12-09 and 2026-12-10), editable. The router is remembered by its serial number.
6. **Done**: Home tab. A one-time tip: "Away from home? Set up a VPN in More › Remote access."

**Acceptance**: a new user with the password gets from first launch to the Home tab in under a minute on an Internet Box 4, without typing an address, when the phone uses the router's DNS. When it doesn't (e.g. a Pi-hole), discovery still finds the router by its address.

## Home

The answer to "is everything OK?" in one screen.

- **Status line**, colour plus words:
    - "Internet is working": `nmc.wan_status` has `LinkState` `up` and `ConnectionState` `Bound` (seen on fibre; DSL may differ: 08 › H12). The app uses the web interface's rule, which also accepts `Connected` (PPP) and `Renewing` (DHCP), unless the IPv4 address is 0.0.0.0 (`WANStatus.isConnected`).
    - "No internet connection": the router answers, but not with that.
    - "Can't reach your router": the router doesn't answer (*Connection states*).
    - "Can't tell whether the internet works": the router answers, but its internet status couldn't be read.

    Underneath: the connection type ("Fibre" for `LinkType` `gpon`, "DSL" for a DSL line; other values as the router names them), the public IPv4 address (tap to copy) and the router's uptime ("Running for 3 days"). No speed: the line's rate isn't the subscription's, and the speed test is one tap away.
- **Internet now**: ↓ download and ↑ upload, in Mbit/s, with the last 15 minutes as a small chart. Tap: Live.
- **Devices**: "13 connected · 4 on Wi-Fi, 9 wired", and "2 new since you last looked" when there are any. Tap: Devices.
- **Wi-Fi**: "Wi-Fi on · Guest off" and a guest Wi-Fi switch. *Share Wi-Fi* (QR code) is in the quick actions.
- **Router**: the CPU with "Normal" or "Busy", the hottest temperature with "Normal" or "Hot" (08 › Q7), and memory used in %, without a word. Tap: Router health.
- **Alerts**, only when there are any, most important first:
    - IP address conflicts (`nmc.ip_conflicts`)
    - "The router restarted 20 minutes ago", with the reason from the boot history: power cut, restart or watchdog
    - "Wi-Fi is off until 06:00", while the Wi-Fi schedule has it off
    - Devices blocked right now by their schedule (*Devices*). Used-up time limits show in *Internet blocking*.
    - A weak fibre signal (thresholds: 08 › Q4)
    - (A) A device in the DMZ: "“NAS” is exposed to the internet", with "It gets every connection from the internet that no rule forwards (DMZ)."; UPnP on: "UPnP is on", with "Devices can open ports to the internet by themselves." Both open *Security*.
- **Quick actions**: *Speed test*, *Share Wi-Fi*, *Restart router*.

**States**: while loading, the cached snapshot and "Updated 2 h ago". When the router can't be reached: the connection banner (*Connection states*), with the cached data dimmed.

## Live

A segmented control at the top: **Now** and **Usage**. What data exists, how often it updates and how speeds are calculated is in 04; this section is about what the screen shows.

### Now

- **Internet**: large ↓ and ↑ figures (the average of the last few seconds), and a chart with the last ~16 minutes from the router, extended live while the screen is open. "Live · every 2 s". The figures are side by side; a size smaller where they don't fit, e.g. on a 375-point iPhone, and one above the other with large text. Each takes the room of the widest speed ("88.8 Mbit/s"), so they don't move or stack as the speeds change.
- **Breakdown**: a stacked chart and a list: *Wired*, *Wi-Fi 2.4 GHz*, *Wi-Fi 5 GHz*, *Wi-Fi 6 GHz* (when there is one) and *Guest*, each with its current ↓/↑. Filter chips: **All · Wired · Wi-Fi · 2.4 · 5 · 6 · Guest**, for the parts the router has, with a chip for each band only when there's more than one; they filter the breakdown's chart and list. "Wired" includes traffic inside the home, e.g. from a NAS to a TV, so the breakdown can add up to more than the internet figure: say so in a footnote.
- **Top devices**: the 10 busiest, sorted by current speed.
    - Wi-Fi devices: speed every few seconds, the guest Wi-Fi's too, with "Guest Wi-Fi" under their name (04 › *Guest Wi-Fi*).
    - Wired: by port. When a port has one device, the row is the device ("Apple TV", with "Ethernet · ETH3" under it). When it has several, the row is the port ("ETH4 · 9 devices"); expanding it lists the devices but has no speed for each, because the router doesn't measure them. Say so once, in plain words.
- **Router health**: CPU % (all cores and each core), memory used, load, temperatures. Tap: a detail screen with a chart of what was gathered while the app is open.
- **(A) Wi-Fi radios**: for each band, the channel, channel load %, interference % and noise. Tap: the radio screen in Wi-Fi.

Tapping a band opens its devices with their speeds, signal and link rate: those on the main Wi-Fi, as the band's total; the guest Wi-Fi's are under *Top devices* and in Devices. Tapping a port opens **Port**: its link speed and duplex ("1 Gbit/s, full duplex"), its traffic over the last ~18 minutes, and the devices behind it.

### Usage

How much each **Wi-Fi** device received and sent over the last day, week and month, as bars, sorted by the selected period. The router only counts Wi-Fi devices (04 › *Sources*, S13): say "The router doesn't count data for wired devices." It adds to the totals every 10 minutes (08 › H8): say "The router updates these totals every 10 minutes.", here and under the device screen's *Data used*.

**Acceptance**:

- Opening Live shows the internet chart with history within 2 seconds on the home network.
- With a download running on a Wi-Fi device, that device tops *Top devices* within 10 seconds.
- Leaving the tab or the app stops every request Live makes.

## Devices

**List**

- Sections: *Connected* and *Offline* (collapsed, sorted by when last seen).
- Each row: an icon for the device type (*Names and icons*), the name, and how it's connected: "Wi-Fi 5 GHz · Excellent signal", "Ethernet · ETH3", "Guest Wi-Fi", or "Offline · seen 2 days ago". At the end of the first line, as Mail shows a date: the current download speed if the router measures it (Wi-Fi devices, the guest Wi-Fi's too, and wired devices alone on their port), or a "Blocked" badge.
- **Blocked** means the device's schedule is on and blocks it now: `scheduler.complete_schedules("ToD")` has every device's schedule in one call, with `enable` and `value` (`Disable` while blocked). A used-up daily time limit shows in *Internet blocking* and on the device's screen, not in the list: it takes two calls for each device.
- **This iPhone** gets a badge: the app finds itself in the list by its own IP address (02 › *This iPhone*).
- Search: name, IP address, MAC address, manufacturer. Filters: **All · Wi-Fi · Wired · Guest · Blocked**. Sort: *Name*, *Activity*, *Last seen*.
- "New" badge for devices first seen since the app last showed the list.

**Device**

- **Header**: icon, name (tap to rename), type (tap it or the icon: the icon picker with the router's types, 05 › `devices.set_type`), "Connected via Wi-Fi 5 GHz for 8 h" or "Offline since Tue 14:02".
- **Now** (connected devices):
    - Wi-Fi: ↓/↑ speed with the last ~25 minutes from the router and live updates; signal strength with a word and its last 25 minutes; link rate ↓/↑, Wi-Fi standard ("Wi-Fi 6"), channel width, signal-to-noise ratio. On the guest network the same, but the router keeps no history for guest devices: the speed and signal start when the screen opens (04 › *Guest Wi-Fi*).
    - Wired: the port and its link speed. The port's traffic if the device is alone on it; otherwise "Shares ETH4 with 8 other devices".
- **Usage** (Wi-Fi): last day, week, month.
- **Internet blocking** works like the router's own switch, "Internet block" in its web interface (`devices.block` and `unblock`). It's the same whether or not the device has a schedule of its own, one that isn't simply "all week":
    - **Block internet**: a switch, on while the device's schedule is on. On: `devices.block`, which turns the schedule on, giving the device one that blocks it all week if it has none, ends an *Allow* below, and turns on its daily time limit, creating one without a limit if it has none. Off: `devices.unblock`, which turns both off and keeps them. Under the section: "Blocks this device's internet until you turn this off." without a schedule of its own, "Blocks this device's internet at the schedule's times." with one, and "It also turns the daily time limit on and off." when the device has a time limit.
    - **Schedule**: when it blocks. "Always" without a schedule of its own (none, or the all-week one *Block internet* makes); otherwise its times ("Sun–Thu, 21:00–07:00"). Tap: the schedule editor, which starts from all week for "Always". With a schedule of its own: the state now while it's on ("Blocked now, until 07:00" or "Allowed now, until 21:00"), and *Delete schedule* (`scheduler.remove_device_schedule`).
    - **Right now**, while the schedule is on: one button, for the opposite of what the schedule does now, which ends by itself when the schedule next changes (`scheduler.override_device_schedule` with `until_next_change`). While the schedule blocks: *Allow until the schedule next blocks*; while it allows: *Block until the schedule next allows*. The other one would change nothing. While an override is on, the state says so ("Blocked until the schedule next allows") and the button is *Follow the schedule*, which ends it (access `schedule`, without `until_next_change`). An override that lasts until it's set back, e.g. one made with pyinternetbox, shows as "Allowed until you choose *Follow the schedule*" (or "Blocked …"), also on *Block internet*'s schedule, which otherwise has no button: it never changes.
    - *Daily time limit*: "2 h on weekdays, 4 h at weekends", the same for every day or per day; today's use and what's left (`mst.stats`). A limit of 1440 minutes on every day is no limit: show "No time limit". `devices.block` creates one like that, and the router may have them for many devices. Tap: its editor, with *No time limit*, *Every day*, *Weekdays and weekends* or *Each day*, and a time for each, from 0 minutes to *No limit*. Saving sends `mst.set` for every day, which turns the limit on ("This time limit is off now. Saving turns it on."); *No time limit*, or *No limit* on every day, sends `mst.delete`.
- **Network**: IPv4 and IPv6 addresses, MAC address, manufacturer. *Always use the same IP address* (fixed IP), on the network the device is on, home or guest, with the address to use: suggest its current one, or its last one when it's offline. Check that the address is in that network's range before sending it: the home network's from `nmc.lan_ip`, the guest network's is 10.128.0.0/16; and that it isn't the network's own address, its broadcast address, the router's, or another device's fixed IP. Off deletes the fixed IP without asking. Tapping the fixed IP opens the same sheet, with that address, and *Save* changes it in place (`dhcp.change_static_lease`): the router refuses a second fixed IP for a device ("Lease is already static"). Its menu has *Copy IP address* (*Look*). A fixed IP on the other network shows too ("Fixed IP on the guest network"). (A) *Port forwarding* to this device: its rules, and *Add a rule* when port forwarding can send connections to it (*Security (A)*).
- **Actions**: *Wake up* (Wake-on-LAN): "Sent. The device shows as connected once it's awake." *Forget device* (offline only: also deletes its fixed IPs, on the home network and the guest Wi-Fi, its schedule and time limit, and says so): "Forget “Lena's laptop”? Its fixed IP addresses, schedule and daily time limit are deleted too. If it connects again, it shows up as a new device." Then back to the list.

**Schedule editor**: a week grid, Monday to Sunday by 24 hours, where the user drags over the blocked hours (15-minute steps): a drag covers the same times on each day it crosses, and allows them again when it starts on a blocked time. Presets: *School nights* (Sun–Thu, 21:00–07:00), *Every night* (21:00–07:00), *All week*, and *Clear*. Under the grid, what it blocks in words ("Blocked Sun–Thu, 21:00–07:00", or "Nothing blocked", which can't be saved). A schedule's times that aren't on 15-minute steps widen to them. For VoiceOver, each hour of each day is an element ("Monday, 21:00 to 22:00", "Blocked") whose action blocks or allows the whole hour. Periods across midnight, including Sunday to Monday, are fine; the app splits them for the router (03 › *Quirks to keep*, Schedules). For a device, saving turns its schedule on, and so *Block internet* ("Block internet is off now. Saving turns it on."). The same editor sets the Wi-Fi schedule, for when Wi-Fi is off: without *All week*, which only Wi-Fi's switch does ("Wi-Fi can't be off all week on a schedule. Its switch turns it off."), with "Wi-Fi off every night, 21:00–07:00" or "Wi-Fi always on" under the grid, and "Wi-Fi off" or "Wi-Fi on" for VoiceOver. Saving turns the Wi-Fi schedule on ("The Wi-Fi schedule is off now. Saving turns it on.").

## Wi-Fi

- **Wi-Fi switch**: on or off for all networks. Turning it off asks first (*Safety*). It stays busy until the router shows the change, as the guest switch does: an Internet Box 5 Pro switches a few seconds after it answers (*Safety*).
- **Home network** card: the name; the password, hidden until Face ID or the passcode reveals it, with *Copy*; the bands and their channels, or "off" for a band whose network is down ("6 GHz, off"); how many devices are connected. Buttons: *Share*, *Edit*. *Edit* waits until the router's settings are read, as the cached ones have no password.
    - When the bands have separate settings, a card for each band, each with its own *Edit*, 6 GHz's too on a router with 6 GHz Wi-Fi of its own, e.g. an Internet Box 5 Pro. On a router without, e.g. an Internet Box 4, new 5 GHz settings also go to its 6 GHz network for WLAN-Box 3 extenders, as in the web interface (03 › *Quirks to keep*).
- **Guest network** card: a switch, the same as on Home. Turning it on asks how long first: *1 hour*, *4 hours*, *1 day*, *Until I turn it off*. Turning it off asks first (*Safety*). While Wi-Fi is off, the guest Wi-Fi is off too, and its switch says "Turn on Wi-Fi first." When on: when it turns off by itself, "After 3 hours", "After 1 day", "After 40 minutes" or "Stays on": the time left on its timer, to the nearest hour, or in minutes under an hour (03 › *Quirks to keep*); name, password, devices. *Share*, *Edit*.
- **Share Wi-Fi**: a full-screen QR code (`WIFI:T:WPA;S:<name>;P:<password>;;`, escaped) that phone cameras recognise, with the name and password in large type underneath, and *Share* (image) and *Print*. Opening it needs Face ID or the passcode, as it shows the password. With several networks, the home network's cards and the guest network's while it's on, a picker at the top chooses one. Networks whose QR codes would be the same are one: an Internet Box 5 Pro's 6 GHz network is WPA3 only, so it has a card of its own, but phones join it with the same name and password as the other bands. A name that's in the picker twice, e.g. with another password on 6 GHz, shows its bands too: "Home · 6 GHz".
- **Edit network**: the name, a new password, and for the home network *Hidden network* (the guest network can't be hidden: `wifi.set_guest_network` has no such setting). The current password doesn't show: the field is for a new one, shown as it's typed, and left empty it keeps the current one. The password rules show as a live checklist: 12 to 63 characters, a lower-case letter, an upper-case letter, a digit, a symbol, no accents or emoji. A new name is checked too (2 to 32 characters, without accents or emoji, no space at either end), neither may be the other network's, and bands with the same name need the same password. A network without encryption has no password field. Save asks first, and sends only what changed. After a new name or password, a page says whether it worked ("Reconnecting…" while this iPhone reconnects, then "Saved"), how devices join again ("Devices must now join “Müller” with the new password."), "This iPhone too: open Settings › Wi-Fi and choose “Müller”." when the change cut it off, and offers *Share new Wi-Fi* so devices can join again quickly.
- **Wi-Fi schedule**: when Wi-Fi is off, e.g. at night. With one: its switch, its times ("Wi-Fi off: Every night, 21:00–07:00"), which open the week editor (*Schedule editor*), and *Delete schedule*, which asks first ("Delete the Wi-Fi schedule? Wi-Fi then stays on."). Without one: *Set a schedule*. Turning it on, and saving times, asks first. A schedule without times can't be turned on.
- **(A)**:
    - **Radios**: a row for each band, with its channel and width ("Channel 52, automatic · 160 MHz"), or "Off". Tap: the band's radio screen, which Live's *Wi-Fi radios* open too:
        - A switch for the band, "Wi-Fi 6 GHz", as on the router's web page: "Turning it off moves its devices to another band. Those that can't move lose their connection, on the guest network too." Turning it off asks first; on doesn't. It stays busy until the radio shows the change: a band takes about 20 seconds to come back on. While it's off, the band's network shows as off on its card ("2.4 GHz, off"), and *Find a better channel now* is off. Here rather than on the Wi-Fi tab, for Advanced mode only (owner, 08): on an Internet Box 5 Pro, a band that's off has side effects (03 › *Quirks to keep*).
        - The channel (or automatic) and the channel width. *Change channel* opens a sheet: *Automatic* or one of the channels the web interface offers (5 GHz: 36 to 64 and 100 to 112; 2.4 GHz: the radio's, usually 1 to 13; 6 GHz: the radio's, 1 to 93, every fourth, on an Internet Box 5 Pro), and its widths (2.4 GHz: 20 or 40 MHz; 5 GHz: 80 MHz or *Automatic*, 80 or 160 MHz; 6 GHz: 80 or 160 MHz, or *Automatic*, 160 or 320 MHz). A channel or width the router has that isn't offered, e.g. one it chose itself, is listed too. *Save* asks first, and sends the width only when it changed. A new channel affects every network on the band, the guest Wi-Fi's too, as they share the band's radio.
        - *Find a better channel now*, while the channel is automatic: the router looks for the least busy channel, and moves there if it finds a better one. It asks first. "Finding a better channel…" shows while the router looks.
        - On a 5 GHz channel from 52 to 144, the router listens for radar, and moves to another channel by itself when it hears one: a note says so.
        - *Now*: how busy the channel is (%), interference (%), noise (dBm) and the devices connected, from Live while the screen is on show (S11, 04).
    - **Nearby networks**: a scan with a band's radio when it opens, 2.4, 5 or 6 GHz, as the router has them, in a segmented control: the strongest first, each with its name or "Hidden network", its channel and width, and its signal with a word and in dBm. The footer has this router's channel and width, to compare. *Scan again* scans once more; a band scanned in the last minute shows as it was. A scan takes a few seconds, up to 40 on an Internet Box 5 Pro.
    - **Band steering**: a switch, "Moves devices between 2.4 and 5 GHz, to the band that suits them best." Turning it on asks first; it needs the same name and password on 2.4 and 5 GHz, and until they have them, the switch is off and says "Give 2.4 and 5 GHz the same name and password first." Turning it off doesn't ask.

## More

### Internet

Connection type and state ("Fibre · connected"), protocol, public IPv4 and IPv6, gateway and the provider's DNS servers (each copies, *Look*), and traffic since the router started (GB). Fibre: received and sent optical power in dBm with a word, the line's maximum rates, the PON mode.

### Speed test

*Start test*, with a warning under it: "It takes about a minute and uses the whole connection, so everyone's internet slows down meanwhile." While it runs: live ping, download and upload, as gauges, whose scales follow this connection's results rather than the line's rate. Then a result card. The app keeps its own list of results on the phone, since the router doesn't keep them; it can be deleted. A test that's already running, e.g. one started in the web interface, is shown instead of starting another.

### Internet blocking

The devices with blocking set up: always, on a schedule with blocked periods, or after a daily time limit below 24 hours on some day (1440 minutes every day is no limit). In two sections:

- **On**: its schedule or its time limit is on.
- **Off**: a schedule or time limit is kept, but turned off. Except the all-week one of *Block internet*: the router keeps it, turned off, after *Block internet* is turned off (03 › *Quirks to keep*), so every device that was ever blocked would stay in the list.

Each row: the device, with the device list's *Blocked* badge while it's blocked now, by its schedule or by a used-up time limit. Under the name, when it blocks ("Always", or the schedule's times), an override ("Allowed until you choose *Follow the schedule*"), and the time limit ("Time limit: 1 h every day") with today's use. In *On*, only what's on; in *Off*, what's kept. *Add a device* opens a device picker, then the schedule editor. Tapping a device opens its screen.

### Security (A)

All of it needs Advanced mode.

- **Firewall**: one mode for IPv4 and IPv6, as on the router's web page, which sets both levels together (03): *Off* (IPv4 *Low*, IPv6 *Off*), *Standard* (both *Medium*) and *Strict* (both *High*), each with a line on what it lets in: "The internet can reach your devices over IPv6. Not recommended.", "The internet can reach your devices over IPv6, except for some common services." and "Over IPv6, only your devices can start connections." Under them: "Over IPv4, the internet reaches your devices only through port forwarding or the DMZ, whatever the mode." Choosing a mode doesn't ask. The mode shown is the IPv6 level's, as on the web page; when IPv4 has another mode's level: "IPv4 is set to Standard. Choosing a mode sets IPv4 and IPv6 alike, as the router's web page does." When the router is set to *Custom*, show "Custom (set on the router's web page)" and don't offer it: custom rules are left out (D3). Under it: "Choosing a mode turns the custom rules off. The router keeps them." One picker, not one for each level (08).
- **UPnP** on or off, without asking: "Lets devices such as game consoles open ports by themselves."
- **Port forwarding**: the rules that the router's web page shows, in its order, by their first port (03). Each has its name, "TCP 25565 → Raspberry Pi" (", port 8096" when the port on the device is another), and its switch. A port that a device opened itself says "Opened by the device itself (UPnP)". The router's own rules aren't shown. *Add a rule*, or tap a rule to change it: name, device (picked from the device list, not typed as an IP address), port or range, the port on the device (the same by default, "Same"), protocol (*TCP*, *UDP* or *Both*: "If you're not sure, choose Both."), and *On*. The checks are the web page's (03), with the problem in red under the field:
    - The name: up to 40 letters, digits, spaces or symbols, not another rule's: "Up to 40 letters, digits, spaces or symbols, without accents or emoji.", "There's already a rule named “minecraft”." The editor's title is the rule's name. A new name makes the rule again, as the name is in its ID (03); *Rename* in the rule's menu opens the editor with the name ready to change.
    - The ports: from 1 to 65535, not the router's own 7547 ("The router keeps port 7547 for itself."), and none that another rule, on or off, forwards with one of the protocols: "The rule “ssh” forwards this port already." A range goes to one port on the device, or to the same range.
    - Only rules made on the web page or in the app can be changed, unless they're only for some addresses ("Only from …"): the app doesn't show that field. Others made there have the switch and *Delete*. Ports that devices opened themselves have only the switch, as on the web page.
- **Delete**, a swipe or the rule's menu, asks first: "Delete “minecraft”? Port 25565 is then no longer forwarded to “Raspberry Pi”." The red button: *Delete*.
- **Fixed IP**: if the device has no fixed IP, the editor offers *Always use the same IP address* first, since the rule stops working when its address changes. Each device's screen shows its own rules too, with *Add a rule*.
- **The VPN's port**: a rule that's on and forwards the VPN's port while the VPN is on (*Remote access*) asks first, as saving it turns the VPN off: "The router's VPN uses port 51820. Turn off the VPN and save this rule? VPN devices that are connected lose their connection." The red button: *Turn off VPN and save*. Turning such a rule on asks the same, with "Turn off the VPN and turn on this rule?" and *Turn off VPN and turn on rule*. With the *This iPhone* warning when this iPhone may be using the VPN (*Safety*).
- **The devices** for port forwarding and the DMZ: connected ones, and offline ones that have a fixed IP, each with the address its connections go to: its fixed IP, or else its IPv4 address now. As on the web page, not devices on the guest Wi-Fi, VPN devices or TV boxes: "Devices on the guest Wi-Fi, VPN devices and TV boxes can't be chosen. An offline device can, if it has a fixed IP address." A search finds a device by name, IP or MAC address.
- **DMZ**: one device that gets every connection from the internet that no rule forwards: *Exposed device*, *None* or a device. Choosing a device asks first: "Expose “Raspberry Pi” to the internet? It then gets every connection from the internet that no rule forwards." The red button: *Expose*. *None* doesn't ask. When the device has no fixed IP: "“Raspberry Pi” has no fixed IP address. If its address changes, another device may get its connections." There's no offer to give it one, as a fixed IP at another address would leave the DMZ with the old one (08).

### Remote access

- **VPN (WireGuard)**: the server switch, with a plain explanation ("Use your home network from anywhere, and reach your devices at home"). The clients (VPN devices): name, connected or not, data sent and received. Each opens its screen: *Can connect*, *Can reach devices at home*, *Show configuration* when this iPhone added it (below), and *Delete VPN device*, which is also a swipe in the list.
- **The VPN's port**, with port forwarding (07 › P4.2): the VPN takes UDP port 51820 from the internet (the router's `ListenPort`), which a port forwarding rule may already send to a device, e.g. to a VPN server of one's own. The router doesn't reliably stop the clash: one of the two can stop working without a word (08 › H23). So, also without Advanced mode:
    - Turning the VPN on while a rule that's on forwards that port asks first, naming the rule and its device: "Port 51820 is forwarded to “Raspberry Pi” (“WireGuard”). Turn off this rule and turn on the VPN? Whatever uses the rule from outside, e.g. a VPN server of your own, stops working." The red button: *Turn off rule and turn on VPN*. If the VPN doesn't come on, the rule is turned on again.
    - A port that a device opened itself (UPnP) is turned off the same way, as in the web interface, but the device may open it again while UPnP is on, and the VPN may then stop working. The question ends: "The device opened the port itself (UPnP). While UPnP is on, it may open it again, and the VPN may then stop working." With several rules: "A device opened the port itself (UPnP). …" (08).
    - A clash that exists already, e.g. from the web interface, shows under the switch while the VPN is on: "Port forwarding sends the VPN's port, 51820, to “NAS” too (“wireguard”). The VPN or the rule may stop working." With several rules: "Port forwarding sends the VPN's port, 51820, to other devices too: “wireguard” to “NAS” and “Teredo” to “Nintendo Switch”. The VPN or the rules may stop working." *Turn off rule* (*Turn off rules*) asks first: "Turn off “wireguard”? Whatever uses the rule from outside, e.g. a VPN server of your own, stops working." For a port that a device opened itself, it adds "The device opened the port itself (UPnP). While UPnP is on, it may open it again." The red button: *Turn off*.
- **Add a VPN device**: a name (3–16 letters, digits, `-` or `_`), whether it may reach devices at home (on by default), and where it finds the router: the public IP address by default, or a DynDNS host name when there is one; suggest it. Without one, warn: "Set up DynDNS first, unless you have a fixed IP address.", with *Set up DynDNS in My Swisscom* (its router settings, `https://www.swisscom.ch/myswisscom/d?useCase=routerSettings`), as the public IP address can change and the device then can't connect until it's added again; coming back to the app reads the host names again. Face ID or the passcode first (*Secrets*). The result: a QR code to scan with the WireGuard app on another device, and *Send to WireGuard*, which shares the `.conf` file to the WireGuard app on this iPhone. "Keep it safe. It's kept on this iPhone only, so you can show it again on the VPN device's screen."
- **The configuration, again**: the router doesn't keep a VPN device's private key, so its configuration comes only once, when it's added. The app keeps the one it got, in the Keychain on this iPhone only (*Secrets*), and the device's screen offers *Show configuration*: after Face ID or the passcode, the same QR code and *Send to WireGuard*, which close in the background. "Keep it safe. It's kept on this iPhone only: the router doesn't keep the private key." VPN devices added elsewhere, e.g. in the web interface or on another iPhone, have none. Deleting the VPN device deletes it, and so does removing the router from the app. So does reading the VPN devices when one is gone from the router, e.g. deleted in the web interface, or when the router has another key for its name, e.g. after the web interface deleted it and added it again: its configuration no longer works. If the Keychain doesn't take it, the result says "Keep it safe. It's shown only now: the router doesn't keep the private key."

### Network

The router's address, the network and the range of addresses it gives out (each copies, *Look*; read only: changing them is left out on purpose). Fixed IP addresses, on the home network and on the guest network: listed by device, and deleted here. They're added and changed on a device's screen (*Always use the same IP address*).

**(A) DNS servers for devices**: the DNS servers the router gives devices, for IPv4 and IPv6, e.g. a Pi-hole. Up to two addresses each, or *The router (default)*: devices ask the router, which asks Swisscom's servers with Internet-Guard, as it's set up at first. *Public DNS services* fills in both with a well-known service's: Swisscom's with Internet-Guard (193.5.23.23, 193.247.204.23) or without (193.5.23.6, 193.247.204.6), for IPv4 only; Cloudflare, Google or Quad9 (based in Switzerland). The app only changes what the router gives devices, not the servers the router itself asks (`dns.set_upstream_servers`, left out). Say under it: "If these servers don't answer, devices can't open websites. Devices use the new servers when they next reconnect." A row for each version shows *The router* or the addresses, which its menu copies; tapping it opens an editor: *The router* or *Other servers*, with two fields checked as they're typed, as the web page's are (03). Saving doesn't ask.

### Router

Model, firmware, serial number and MAC address (each copies, *Look*), uptime, number of starts and why it last started ("after a power cut"); *Restart* (asks first; then a "Restarting…" screen that waits until the router answers again, about 3 minutes). Lights: the brightness of the status and Wi-Fi lights, a slider each: off, then 30 to 100 % in steps of 10 %, as below 30 % the lights are off (08 › H24). Temperatures.

**(A) Backups**: save the settings to a file in Files, after Face ID or the passcode (*Secrets*), e.g. "internetbox-2026-12-03.cfg"; and restore from a file. A file that isn't a backup is refused before anything is sent; then it asks, naming the file, and the router restarts, with the "Restarting…" screen. If the router didn't restart (its count of starts didn't go up), the restore didn't happen either: "Nothing was restored. The router didn't restart, though it normally does after a restore. This can happen in the first few minutes after it starts: try again in a few minutes." (08 › H28). Say under them: "A backup holds all the router's settings, with its passwords. Keep it somewhere safe. Restoring one replaces every setting, and the router restarts."

### Shortcuts

Where the app's actions are (in the Shortcuts app, by searching for Netzli), ideas for automations, how to put a shortcut on the Action button or in Control Center, and *Open Shortcuts*: 06 › *More › Shortcuts*.

### Settings

- **Routers**: the saved routers (name, model, address), add, remove, rename, and which one is active. The app switches by itself when it finds a different saved router.
- **Advanced mode** switch, with one line about what it shows.
- **Live updates**: *Gentle* (5 s), *Normal* (2 s, the default), *Fast* (1 s, the internet figure only).
- **Alerts**: a switch for each alert, off until turned on; the row says *On* while one is: 06 › *Alerts*.
- **App lock**: Face ID or the passcode when the app opens. Off by default.
- **Demo mode**: enter or leave.
- **About**: version, *Report a problem* and *Suggest an idea* (*Reporting a problem*), source code, pyinternetbox, licences, the disclaimer, the privacy policy, "Want weeks of history? pyinternetbox's exporter and Grafana dashboards do that" (link), and "Need a setting that isn't here? The router's web page and pyinternetbox have the rest" (links).

## Safety

1. **Ask before disruptive changes.** 05 › *Questions to ask first* has each question and when to ask it, from pyinternetbox. The sheet shows the question, what will change (secrets masked) and a red confirm button, kept in sight at its bottom.
2. **Warn when this iPhone will be cut off.** The app knows which network this iPhone is on (*This iPhone*, 02). Add "This iPhone will lose its connection to the router too." when the change affects it:
    - Wi-Fi off, or the Wi-Fi schedule turned on, while the iPhone is on Wi-Fi
    - A new name or password on the iPhone's network or band, or band steering turned on while the iPhone is on the home Wi-Fi
    - A new channel, or a search for one, or the band turned off, on the iPhone's band, also on the guest Wi-Fi
    - Guest Wi-Fi off, or its settings changed, while the iPhone is on the guest network
    - The VPN turned off, while the iPhone isn't on the home network: it may be connected through the VPN
    - A restart or a restore, always
   For these changes, a lost connection right after is expected: show "Reconnecting…" and check again, rather than an error. The Wi-Fi schedule turned on cuts it off only when its times have Wi-Fi off right then; otherwise later, at its times.
3. **Deleting** asks first when it can't be undone, e.g. deleting a port forward or a VPN device, or forgetting a device.
4. **Read back.** After every change, read the setting again and show the router's state. Never assume a change worked. Where the router switches after it answers, e.g. an Internet Box 5 Pro turning Wi-Fi off, read again until it shows the change, for a while, and keep the control busy meanwhile.
5. **One change at a time.** Changes queue; the control shows progress and is disabled until the router has answered.
6. **Errors in plain words**, with the router's own reason under *Details*, e.g. "The router didn't accept this rule. Details: Invalid port-range (InternalPort, ExternalPort)".

## Secrets

- Wi-Fi passwords, the WireGuard configuration and backups show only after Face ID or the passcode (LocalAuthentication), for 1 minute.
- *Copy* puts them on this device's pasteboard only (not Handoff), for 2 minutes.
- The router password lives in the Keychain (02), and so do the configurations of the VPN devices this iPhone added (*Remote access*): on this iPhone only, so they don't move to another iPhone or to iCloud. Backups aren't kept by the app.
- Screenshots of secret screens are allowed (people share Wi-Fi that way), but the app hides them in the app switcher.

## Connection states

One banner at the top of every screen, under its navigation bar, with cached data dimmed below. Connecting and reconnecting are quieter, as Mail's "Checking for Mail…" is: a spinner and the line under the screen's title, with the screen as it is below. That needs iOS 26; before, they're banners too.

| State | Banner | Action |
| --- | --- | --- |
| Connecting | "Connecting to Home…" (under the title) | — |
| Not at home | "Can't reach your router. Connect to your home Wi-Fi, or turn on your VPN." | *Try again* |
| Wrong password | "The router didn't accept the password." | *Enter password* |
| Logins blocked | "Too many wrong passwords. Trying again in 15 seconds…", with the router's wait | tries again by itself |
| Router busy | "The router isn't answering. Trying again…" | backs off by itself |
| Reconnecting | "Reconnecting to Home…" (under the title), after a change that cut this iPhone off (*Safety*) | waits for the router, up to a minute |
| Restarting | "Your router is restarting. This takes a few minutes." | progress |
| A different router | "This isn't Home, it's another Internet-Box." | *Add it* |
| Certificate | "This router's certificate can't be checked." | *Details*: the certificate, and "Trust this router?" (02 › *TLS*) |
| Demo | "Demo: these aren't real devices." | *Leave demo* |

A function the router doesn't have (HTTP 404, or a missing capability) isn't an error: its feature is hidden (02 › *Capabilities*). Which state applies is decided as in 02 › *Discovery* (*Not at home, or busy?*).

## When something's missing

The banner is for the connection as a whole. Inside a screen:

- **First launch, nothing cached yet**: each section shows its shape as a placeholder (`.redacted(reason: .placeholder)`) until its data arrives. Never a blank screen with only a spinner.
- **One section fails** while the rest works: that section keeps its cached data, dimmed, with "Couldn't update" and *Try again*. Without cached data, one line: "Couldn't load this." The other sections carry on.
- **Not available** (404) or **not permitted** (a 401 that stays after a new login): the section or row is hidden, and the reason goes to the log.
- **Empty lists** say what's normal and offer the next step: "No device is blocked" with *Add a device*; "No port forwarding rules yet." with *Add a rule*; "No VPN devices yet." with *Add a VPN device*.
- **Live, away from home**: "Live needs your home network or your VPN." Live keeps nothing on the phone, so there's nothing cached to show.

## Learn more

Settings that need some knowing have *Learn more…* at the end of the grey note under their section, as iOS Settings does, rather than a button next to each, or a setting to show or hide them (owner, 08). It's 44 points tall, as the accessibility audit asks of what can be tapped, so it sits a paragraph's gap below the note. It opens a sheet, full height so all of it shows, with the topic's name and three short parts, *What is it?*, *Why use it?* and *Good to know*, in the app's plain words, and *Done*. Each shows only where its setting does, so the Advanced ones only in Advanced mode:

| Topic | Where |
| --- | --- |
| Band steering (A) | Wi-Fi tab, band steering |
| Bands and channels (A) | A band's radio screen, under its switch |
| Guest network | Wi-Fi tab, the guest network |
| Fixed IP address | A device's *Network*; *Network*'s fixed IP addresses |
| Wake-on-LAN | A device's *Wake up* |
| DNS servers (A) | *Network*, DNS servers for devices |
| VPN | *Remote access*, under the VPN's switch |
| Port forwarding (A) | *Security*; a device's port forwarding |
| DMZ (A) | *Security* |
| Firewall (A) | *Security* |
| UPnP (A) | *Security* |

## Reporting a problem

People who need help should be able to give everything that's needed in a few taps, without looking anything up, and nothing about their home (07 › P10, 00 › D13). *Settings › About › Report a problem*, and in onboarding when no router is found. Netzli sends nothing itself: people post the report on GitHub, in an issue, where everyone can read it.

The screen, from the top:

1. "Netzli writes a report for its developers: which iPhone, router and version of Netzli you have, and what went wrong lately. Nothing about your home: no names, addresses, passwords, Wi-Fi networks or settings. Netzli doesn't send it: you post it on GitHub, where everyone can read it. You need a GitHub account."
2. **The report**, in full, as it will be posted, in monospaced text, and *Copy*. It's in English, whatever the app's language, for the people who read it on GitHub; the screen around it is in the app's language. It's made again as the router's answers come in, e.g. its capabilities after a login.
3. **Add the router's answers**, a switch, off at first. Its note: "For a screen that shows something wrong, or a router Netzli doesn't know yet. Netzli asks your router again for everything it can show, and saves the answers in a file for you to add to the issue. Names, addresses and keys in it are replaced, and the settings you made, such as port forwarding, are left out." While it asks, "Asking your router… 23 of 61"; then *Save the file*, with its size, which opens the share sheet. Only with a router that answers; in the demo, the demo's router answers.
4. **Open on GitHub**: GitHub's form for a problem opens, with the report filled in, in Safari, or in GitHub's app if iOS gives it the link. With the router's answers, its note says to add the file to the issue on GitHub.
5. On a router Netzli hasn't been tested on (00 › *Supported routers*: *Tested* isn't ✅): "Netzli hasn't been tested on an Internet-Box 3 yet. Tell us how it goes, even if everything works." and *Report how it goes*, which opens the form for routers instead, with the report and a title filled in. Not in the demo.

*Suggest an idea*, in About, opens GitHub's form for ideas, without a report.

**What the report holds**, and nothing else. Each line is made from values of a known kind, e.g. a version, a number, a state or a function's name; never from text the router or a person wrote, which can hold anything:

- **Netzli**: its version and build, the app's language, Advanced mode, Live's pace, how many routers are saved, and whether it's the demo.
- **iPhone**: the model's identifier, e.g. `iPhone15,2`, the iOS version, how it's connected (Wi-Fi, mobile data, a VPN), and whether it may reach the local network. On an iPad, *iPad*; as the iPad app on a Mac, *Mac (iPad app)*, with the Mac's identifier, e.g. `Mac15,7`, and the macOS version, as the system tells the app an iPad's there.
- **Router**: its model (`ProductClass`, e.g. `IB5-P-00`) and its firmware and hardware versions; how Netzli reaches it, as a kind, not the address (its name, a private address or a public one; HTTPS or plain HTTP; a certificate the user chose to trust); and the connection's state (*Connection states*), e.g. "not at home".
- **What it has** (02 › *Capabilities*): fibre, DSL or Ethernet, and the link type; the Wi-Fi bands and guest access points; how many Ethernet ports and WLAN-Boxes; WireGuard; and the functions it doesn't have.
- **What went wrong** in the last 7 days, newest first, at most 20: when, as a time ago; where (a read, a change, the connection, Live, the speed test, finding the router, the password); the router function's name, as in 05; the kind of error (02 › *Errors*), with the HTTP status and the router's error numbers; and how often it happened. Not the error's text: the router's and the app's messages can repeat what was sent or read, such as a name.
- **Alerts**, when one is on: which; whether iOS lets Netzli refresh in the background (on, off, not allowed, or off in Low Power Mode); how many background checks there were in the last 7 days, how many reached the router, and when the last one was (06 › *Alerts*).
- **The last crash**, if Netzli crashed in the last 7 days: when, which build, the kind of exception, and where it happened in the code, as offsets into the app and the system's libraries, for the build's symbols (02 › *Release*); and how many more crashes there were.

For example:

```text
Netzli report
Netzli: 1.0.0 (310), German, Advanced mode on, Live updates Normal, 1 router
iPhone: iPhone15,2, iOS 27.2, Wi-Fi, local network allowed
Router: IB5-P-00, firmware 15.21.34, hardware 1.0, by its name, HTTPS, connected
Internet: fibre (gpon, XGS-PON)
Has: 2.4, 5 and 6 GHz; guest Wi-Fi on 2.4 and 5 GHz; 5 Ethernet ports; WireGuard; no WLAN-Box
Doesn't have: mitigation.status
Went wrong:
- 2 min ago: read wifi.steering: unexpected answer
- 1 h ago, 3 times: change wifi.set_enabled: refused, HTTP 500, router error 196618
- yesterday: connection: not at home
Crashed: 2 days ago, build 305: EXC_BAD_ACCESS (SIGSEGV)
  Netzli +0x1a2b3c
  SwiftUI +0x44d0f8
```

**Never in a report**, nor in the router's answers: names of devices, Wi-Fi networks (the neighbours' too) and routers; MAC addresses; IP addresses, public and private, and IPv6 prefixes; serial numbers and other IDs; passwords, keys, VPN configurations and QR codes; port forwarding, the DMZ, DNS servers, DynDNS names and fixed addresses; schedules and time limits; traffic, usage and when devices came and went; screenshots. They can tell who someone is, where they live or when they're home, and a GitHub account names the person who posts.

**The router's answers** are a file in the format of this repository's fixtures (07 › P0.5), so the developers can test with it: Netzli's version, the router's model and firmware, and for each read function 05 puts in the app, the request and the router's answer. Personal data is replaced as in the fixtures (02 › *Tools and pyinternetbox*), and private IP addresses too; dates and times become 1 January 2000, and traffic and data used 0, as they tell when someone was home. The answers that hold the household's own settings keep only their shape, without values: DNS servers, the DMZ, port forwarding, fixed addresses, DynDNS, schedules, time limits and the VPN. Backups, event channels, device logs and the settings of single devices aren't asked for (02 › *Problem reports*). What's left is how the router works: its model, radios, channels and interfaces, and for each device its kind and maker, as the router names them ("iPhone", "Apple"). The file is a ZIP file named after the router, e.g. `netzli-IB5-P-00-15.21.34.zip`, with the `.json` of the same name in it: GitHub's iPhone app adds a `.zip` to an issue, but not a `.json`, and it's a tenth of the size. It's kept only until the report's screen closes.

## Look

Stock iOS, so it feels at home and stays easy to build:

- System lists and grouped forms; on Home, simple cards (rounded, grouped background). SF Symbols, Swift Charts with their standard styles, the system font, system colours, the system blue as accent. Light and dark mode.
- Status in colour **and** words or a symbol: green when fine, orange when something needs a look, red when it isn't working.
- Addresses copy: tapping a row with an IP address, a network or a MAC address copies it, and "Copied" shows for a moment. A list, e.g. the DNS servers, copies whole, one address per line. Where tapping a row opens a screen or a sheet, e.g. a fixed IP address in *Network* or on a device's screen, its menu (touch and hold) has *Copy IP address*.
- No custom fonts, illustrations or animations beyond the system's.
- App icon: the owner's (08, decided on 2026-11-29). One 1024 × 1024 image, square and without transparency: iOS rounds its corners.

### Names and icons

- **Device icons**: each of the router's device types (`DEVICE_TYPES` in pyinternetbox's `devices.py`) has an SF Symbol, in one table in the app; unknown types get the generic one. A test checks that every type has a symbol. The icon picker shows the same symbols with plain names, e.g. "Tablet" for `tablette` and "Smart plug" for `ha-switch`.
- **Router models**: `ModelName` from `DeviceInfo:get` shows as "Internet-Box 4" for `IB4-…`, "Internet-Box 3" for `IB3-…`, and so on, with "Pro" for `IB5-P-…`; the Internet Box 2's `SG2-NP-00` as "Internet-Box 2"; anything else as the router names it. `IB4-00`, `IB5-P-00` and `SG2-NP-00` have been seen so far (pyinternetbox's models page).

## Demo mode

Required for App Review, and used by previews and UI tests (02 › *Demo*).

- A made-up household, the Müllers: an Internet Box 4 on fibre, about 18 devices (phones, laptops, a TV, a NAS, two kids' iPads with schedules and time limits, smart plugs, a printer), a guest network, port forwards to the NAS, UPnP on with a port that Plex on the Raspberry Pi opened itself, two WireGuard clients (this iPhone added Thomas's laptop, so its configuration shows again; Anna's iPhone was added in the web interface). Device names that are words are in the app's language, e.g. "Lenas iPad" and "Kaffeemaschine"; product names, e.g. "Apple TV", and the networks' names stay.
- Live traffic is simulated: a TV streaming, a laptop downloading, quiet periods, so every chart moves believably.
- Changes work, in memory, and are gone when the demo is left.
- A "Demo" banner is always visible, except on the App Store's screenshots (02 › *Release*). Entered from Welcome or Settings.

## Accessibility and languages

- Dynamic Type everywhere, VoiceOver labels for every control, chart summaries for VoiceOver (Swift Charts' accessibility, and audio graphs where easy), information never by colour alone, Reduce Motion respected.
    - At the accessibility text sizes, rows put what ends them, e.g. a speed, under the name rather than cut either. The charts' labels and the banner stop growing at a size where they still fit (08, 2026-12-03).
    - Placeholders are hidden from VoiceOver too, as their sample values aren't real.
- English, German, French and Italian from 1.0 (07 › P9). The text is in string catalogs: the app's, its Info.plist's, and InternetBoxKit's for the messages people see, e.g. an address that isn't one. A new string is translated in the same change, and CI checks that every string has all four (`tools/check-strings.py`). Numbers, dates and units use the formatters of the user's locale, e.g. de-CH writes 1’000. Names from the router (networks, devices) are never translated.
    - German in Swiss spelling (ss, not ß); French and Italian as written in Switzerland. People are spoken to as iOS does: *du* in German, *vous* in French, *tu* in Italian. Quotes are «…», without spaces, and French has no space before : ; ? !, as on the router's web page.
    - Words: iOS's for what iOS has, e.g. *WLAN* in German and *Wi-Fi* in French and Italian, as English says *Wi-Fi* where the router says *WLAN*; the router's web page's for the router's features, e.g. *Portweiterleitung*, *Redirection de port*, *Inoltro porte*. Bands stay "2.4 GHz", as on the router.
    - Details from the router or about its answers, e.g. its reasons for refusing a change, stay as they come.
