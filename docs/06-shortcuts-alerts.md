# 06 · Shortcuts and alerts

What the app offers outside its own screens. This comes after v1: Shortcuts is phase P6, alerts are P7 (07). v1 already prepares for them: the router client is a package (D8), and storage is in one place (02 › *The app*).

There's no Siri, no widgets and no Control Center controls (00 › *Not goals*). People can still put the app's actions on the Action button or in Control Center through Shortcuts (*The Action button and Control Center*).

## What people get

- Use the app's actions in Shortcuts and in automations: dim the router's lights at bedtime, turn on the guest Wi-Fi with an NFC tag by the door.
- Press the Action button to turn on the guest Wi-Fi, through a shortcut made with the app's actions.
- Hear about new devices on the network, a restart of the router, an IP address conflict or a new public IP address, when iOS lets the app check.

## The limits, said plainly

They come from iOS and from the router. The app explains them where they matter.

1. **Only at home or on the VPN.** Every action talks to the router directly (D4). An automation that runs while the iPhone is elsewhere, without the router's VPN on, fails with "Can't reach your router". It fails within a few seconds; it doesn't hang.
2. **The router's own schedules are more reliable.** A device schedule or the Wi-Fi schedule runs on the router, whether this iPhone is at home, turned off or on holiday. An automation only runs when this iPhone runs it. So for "every night", recommend a schedule, and say so in the descriptions of the block and Wi-Fi actions.
3. **30 seconds.** iOS gives an action about 30 seconds in the background. Each action is a few requests to the router, done within 20 seconds (*RouterAccess*).
4. **Background checks are rare.** iOS decides when the app may check the router in the background: a few times a day at best, never on a schedule. So alerts can be hours old.
5. **No secrets where others can see them.** Passwords never show on the Lock Screen or in notifications. Actions that reveal one need Face ID or the passcode.

## How it's built

### Where the code goes

Everything is in the app target; there's no extension (02 › *Repository layout*):

```text
App/Sources/
├── RouterAccess/   # short jobs outside the screens: actions and background refresh
├── Intents/        # from P6: the actions (App Intents), their entities, and what they do (Actions.swift)
└── Alerts/         # from P7: background refresh and notifications
```

- **Actions run in the app.** When one runs while the app isn't open, e.g. from an automation, the Action button or a shortcut on the Home Screen, iOS starts the app in the background to run it, without showing it. Only *Open device* opens the app.
- **Actions don't use the screens' stores.** They go through `RouterAccess` and `InternetBoxKit` only, so they behave the same whether the app is open or not.
- **The intents only pass their parameters on.** What an action does and says is in `Actions`, which tests run without Shortcuts (*Testing*); `ActionHost` is what it needs from the app besides `RouterAccessHost`: how this iPhone is connected to the router, for the warning (*Asking first*), and what the app found the router can do.

### RouterAccess

One entry point for code that isn't a screen of the app: actions and background refresh.

```swift
/// Connects to a saved router for one short job, then logs out. (06)
@MainActor
struct RouterAccess {
    init(host: any RouterAccessHost)              // the app's model (`AppModel`), or a test's
    func run<T: Sendable>(
        on serialNumber: String? = nil,            // nil: the active router, or else any saved one that answers
        within limit: Duration = .seconds(20),     // finding the router and the job together
        _ job: @escaping @Sendable (InternetBox, RouterProfile) async throws -> T,  // also (InternetBox) alone
        cache: ((T, inout Snapshot) -> Void)? = nil
    ) async throws -> T
    func router(_ serialNumber: String? = nil) async throws -> RouterProfile  // found, without logging in
}
```

`RouterAccessHost` is what it needs from the app: the saved profiles and which is active, the passwords, the demo's router, and the snapshot cache.

1. **Find the router.** The one asked for; otherwise every saved profile at once, and the active one wins when it answers, so an automation doesn't wait 3 seconds for it before asking the others. A router answers when `DeviceInfo:get` (no password needed) returns within 3 seconds with the profile's serial number, at its home address or its saved address; the home address wins, as on the screens (02 › *Discovery*). If none does: `unreachable`, or `certificate` when one answered with a certificate that fails the check.
2. **Log in** with the password from the Keychain, **run the job**, and **log out**, also when the job fails (02 › *Session*). A job has its own session, separate from the one the app's screens use, even when the app is open; the Internet Box 4 allowed 50 sessions at once (08 › H1).
3. **A refused password isn't tried again** in the background. After one refused login, the profile is marked "password needed", and only the app's password screen clears that, when the user enters the password. Retrying in a loop would block logins: 5 wrong passwords in a row block them for 15 s (08 › H2). A blocked login (`loginBlocked`: someone tried too many wrong passwords) isn't a wrong password: the job fails with the router's wait (*Errors*), and the profile isn't marked.
4. **Update the snapshot cache** with what the job read or changed, e.g. the guest Wi-Fi is now on, so the app and the device pickers show it: the job's `cache`, only after it worked. While the app shows that router, it reads it again too.
5. **Demo mode**: while the app is in demo mode, `RouterAccess` uses the app's `DemoRouter`, so App Review can try every action. When iOS starts the app just for an action, the demo starts fresh. That's fine.

Tests inject a `ScriptedConnection` or a `DemoRouter` instead of the network.

### Errors

Actions say the same things as the app, in the words of 01 › *Connection states*. Actions throw an error with a localized message (`CustomLocalizedStringResourceConvertible`), which Shortcuts shows. Their titles, parameter names, dialogs, alerts and messages are in string catalogs, in English, German, French and Italian from the start: P9 came first (07).

| Case | Message |
| --- | --- |
| No router set up | "Set up your router in the app first." |
| `unreachable` | "Can't reach your router. Connect to your home Wi-Fi, or turn on your VPN." |
| `wrongPassword`, or the profile needs a password | "The router didn't accept the password. Open the app to enter it again." |
| `loginBlocked` | "Too many wrong passwords. Try again in \<seconds\> seconds." |
| `notAnswering`: it answered who it is, but not the job, or not within the limit | "The router isn't answering. Try again in a moment." |
| `certificate` (02 › *TLS*) | "This router's certificate can't be checked. Open the app to see why." |
| `notAvailable`, `notPermitted` | "Your router doesn't have this." |
| `rejected` | "The router didn't accept this: \<its reason\>." |
| `unexpectedAnswer` | "Netzli doesn't understand the router's answer." |
| `invalidInput` | the check's own message, e.g. the Wi-Fi password rules |
| A device that's gone | "\<name\> isn't on your router's list any more." |

### Entities

| Entity | ID | Shown as | Properties, for Shortcuts | Where the list comes from |
| --- | --- | --- | --- | --- |
| `DeviceEntity` | `<serial>/<MAC>` | its name, its network ("Wi-Fi 5 GHz", "Ethernet (ETH3)", "Offline") and its icon | name, MAC address, IP address, type, connected, network, blocked | the snapshot cache |
| `RouterEntity` | serial number | the profile's name ("Home") and model | name, model, address | the saved profiles |
| `PortForwardEntity` | `<serial>/<rule ID>` | the rule's name and what it forwards ("TCP 25565 → Raspberry Pi"), as Security shows the rules | name, device, ports, protocol, on | the snapshot cache |
| `VPNClientEntity` | `<serial>/<name>` | the WireGuard client's name, and whether it's on | name, on | the snapshot cache |

- **Pickers work away from home.** The cache holds every device the router lists, without secrets. A list the cache doesn't have yet, e.g. the VPN devices before Remote access was first opened, is read from the router when it answers, within 10 seconds, and kept. In demo mode, the lists come from the demo's router.
- **Search** (`EntityStringQuery`): devices by name, IP or MAC address; rules by name, device or port; VPN devices by name. Ignoring case and accents.
- **Suggested first**: connected devices, by name; then offline devices with a schedule; then the others, the most recently seen first. The active router's first; with more than one router, the subtitle names the router: "Wi-Fi 5 GHz · Home".
- A device chosen in a shortcut is stored by its ID, so renaming it doesn't break the shortcut. One the router no longer lists, e.g. a forgotten device, keeps its ID, named by its MAC address, with "The router doesn't list it any more.": the action says what's wrong (*Errors*), not Shortcuts.
- **One router is the usual case.** Actions that aren't about a device have an optional *Router* parameter. Left empty, `RouterAccess` picks the router.
- **Results** that have several values are entities too (`TransientAppEntity`), so Shortcuts can use each value: `InternetStatus` (working, connection type, public IPv4 address, download and upload now in Mbit/s, router uptime) and `GuestWiFiStatus` (on, name, when it turns off, the devices on it).
- **Choices** are `AppEnum`s: `GuestDuration` (*for 1 hour*, *for 4 hours*, *for 1 day*, *until I turn it off*: 1, 4, 24 and 0 hours, worded to read in the sentence), `RouterLight` (*Status light*, *Wi-Fi light*, *Both lights*), `DeviceFilter` (*All*, *Wi-Fi*, *Wired*, *Guest*), `ScheduleChoice` (*Follow the schedule*, *Allow until the schedule next blocks*, *Block until the schedule next allows*: 01 › *Devices*), `WiFiNetworkChoice` (*Home network*, *Guest network*).

## Actions

Phase P6. Each action has a `parameterSummary` that reads as a sentence in Shortcuts, e.g. "Turn **on** the guest Wi-Fi for **4 hours**". Its result is something Shortcuts can use, and a short sentence that Shortcuts shows when it runs, e.g. from the Action button (`ProvidesDialog`).

### Everyday

| Action | Parameters | Result, and the sentence shown | Router functions (05) |
| --- | --- | --- | --- |
| **Check internet** | router | `InternetStatus`. "Your internet is working. Right now it's using 85 Mbit/s down and 12 Mbit/s up.", or "Your internet isn't working." The speed now is Home's: the router's history, averaged the same way (04 › *The figure shown*), on the internet interface the app found | `nmc.wan_status(details: true)`, `devices.info` (uptime), `devices.network_xt` |
| **Get devices** | which (`DeviceFilter`), connected only (on), router | the devices. "13 devices are connected: 4 on Wi-Fi and 9 wired." for all the connected ones, otherwise "4 devices" | `devices.summary`, `scheduler.complete_schedules` (blocked) |
| **Is device connected** | device | true or false. "Anna's iPad is connected, on Wi-Fi 5 GHz.", or "Anna's iPad isn't connected." | `devices.summary` |
| **Block internet** | device | — Like the switch on the device's screen (01 › *Devices*): a device without a schedule is blocked until *Allow internet*; one with a schedule follows it again. The sentence says which: "Anna's iPad can't use the internet now." or "Anna's iPad follows its schedule again. It's allowed now." | `devices.block` |
| **Allow internet** | device | — Turns the schedule and the time limit off, and keeps them. "Anna's iPad can use the internet again." | `devices.unblock` |
| **Change schedule for now** | device, choice (`ScheduleChoice`) | — "Anna's iPad is allowed until its schedule next blocks.", or "…is blocked until its schedule next allows."; *Follow the schedule* says what *Block internet* says. Fails with "\<name\> has no schedule." when it has none, or for *Allow* and *Block* when its schedule never changes (*Block internet*'s, all week), and with "\<name\>'s schedule is off." when it's off | `scheduler.device_schedule`, then `scheduler.override_device_schedule` |
| **Turn guest Wi-Fi on or off** | on, for how long (`GuestDuration`, 4 hours by default), ask first (when off), router | — "The guest Wi-Fi is on. It turns off at 22:15.", "…tomorrow at 09:00." or, later, "…on \<the day and time\>."; "The guest Wi-Fi is on." until it's turned off; "The guest Wi-Fi is off." Turning it on fails while Wi-Fi is off: "Wi-Fi is off, and the guest Wi-Fi can only be on with it. Turn on Wi-Fi first." (03 › *Quirks to keep*) | `wifi.set_guest_enabled` |
| **Get guest Wi-Fi** | router | `GuestWiFiStatus`, and the same sentence | `wifi.guest`, `wifi.activation_timer`, `wifi.summary` (name), `devices.summary`, `scheduler.complete_schedules` |
| **Share Wi-Fi** | network: *Home* or *Guest*; by default the guest network when it's on, otherwise home; router | shows the Wi-Fi tab's card: the QR code, the name and the password; returns the card as a PNG image | `wifi.summary`, `wifi.guest` |
| **Get Wi-Fi password** | network (*Home* by default), router | the password, as text | `wifi.summary`, `wifi.guest` |
| **Wake device** | device | — "Sent. The device shows as connected once it's awake." | `devices.wake_on_lan` |
| **Set router lights** | light (`RouterLight`, both by default), brightness in % (100 by default), router | — Below 30 %, the lights are off (08 › H24): it's sent as 0, as the app's sliders do. | `led.set` |
| **Turn Wi-Fi on or off** | on, ask first (when off), router | — | `wifi.set_enabled` |
| **Turn VPN device on or off** | VPN client (`VPNClientEntity`), on | — | `wireguard.set_client` |
| **Restart router** | ask first, router | — "Your router is restarting. Internet and Wi-Fi are back in about 3 minutes." | `nmc.reboot` |
| **Open device** | device | opens its screen in the app (`OpenIntent`), on its router, which the app shows if it doesn't already | — |

- **A device the cache doesn't list** (*Entities*) may still be on the router's list: an action for it reads `devices.summary` first, and fails with "\<name\> isn't on your router's list any more." if it isn't there.
- **What an action changed goes into the cache** (*RouterAccess*), e.g. a device's schedule as `devices.block` answers it, or the guest Wi-Fi on, so the app and the pickers show it.
- **The passwords aren't cached**: *Share Wi-Fi* and *Get Wi-Fi password* read them from the router each time, so they work only at home or on the VPN.

### Advanced

For settings that are Advanced in the app (05). **They only run while Advanced mode is on** (08 › Q9). Otherwise they fail with "Turn on Advanced mode in the app to use this."

| Action | Parameters | What it does |
| --- | --- | --- |
| **Turn port forwarding on or off** | rule (`PortForwardEntity`), on | `firewall.enable_port_forwarding`, which keeps the rest of the rule. Turning on a rule for the VPN's port while the VPN is on fails with the kit's refusal: the app asks to turn the VPN off first, an action doesn't (01 › *Security (A)*). Then `firewall.port_forwarding`, for the cache |
| **Set DNS servers for devices** | first server, second server (IPv4 addresses, both optional; none means "the router"), router. E.g. a Pi-hole on and off again. | `dns.set_device_servers`, after the kit's check of the addresses, so a wrong one fails before the router is asked. "Devices use the new DNS servers when they next reconnect.", or "Devices ask the router again when they next reconnect." |

Advanced mode can't hide actions from Shortcuts, which reads its list when the app is installed; refusing to run is the next best thing. A shortcut made while Advanced mode was on stops working when it's turned off, and says why. Each Advanced action checks the setting first, before it contacts the router.

### Asking first, and Face ID

- **Ask first.** Actions whose router function has a question (05 › *Questions to ask first*) have an *Ask first* parameter, on by default. When it's on and the question's condition applies, the action asks with `requestConfirmation`, using the same question and button as the app, plus "This iPhone will lose its connection to the router too." when that applies (01 › *Safety*): from how the app last saw this iPhone connected to that router, and never on mobile data. It asks only once the router answers who it is, so it doesn't ask, and then fail. An automation that must run unattended, e.g. a restart at night, can turn *Ask first* off; that's the user's own choice.
- **Cut off by its own change.** Wi-Fi off from this iPhone on Wi-Fi, the guest Wi-Fi off from the guest Wi-Fi, and a restart can cut the action's connection before the router answers. For those, a connection lost during the change means the router is making it: the action says it's done.
- **Authentication** (`authenticationPolicy`):
    - Face ID or the passcode every time (`.requiresLocalDeviceAuthentication`): *Share Wi-Fi*, *Get Wi-Fi password*.
    - Allowed while locked (`.alwaysAllowed`): *Check internet*, *Get guest Wi-Fi*.
    - An unlocked iPhone (`.requiresAuthentication`): every other action. So nobody can unblock a device or turn on the guest Wi-Fi from a locked iPhone, e.g. with the Action button.

### No Siri

No Siri phrases (*App Shortcuts*), no spoken answers and no Siri tips in the app (00 › *Not goals*). So the actions don't show as ready-made shortcuts in Spotlight or on the app's page in Shortcuts: people find them in Shortcuts' list of actions by searching for the app's name. iOS itself still lets Siri run a shortcut someone made, by its name; there's nothing to build or stop for that.

What Shortcuts shows doesn't name Apple's products, in any language: App Store Connect refuses a build whose action descriptions do, e.g. "even while this iPhone is away" (ITMS-90626, 08). Say "you" instead: "even while you're away".

### More › Shortcuts

A short page in the app, in More above Settings (`ShortcutsView`), the same for every router and in demo mode:

- where the actions are: in the Shortcuts app, by searching for Netzli in its list of actions; they reach the router at home, or away from home with the VPN on;
- *Open Shortcuts* (the `shortcuts://` URL);
- *Ideas*: the automation ideas below, each with the actions' names in italics, as Shortcuts shows them, e.g. *Turn on the guest Wi-Fi for 4 hours*; under them, that an automation at a set time fails away from home without the VPN, and that a schedule works better for every night;
- *Action button and Control Center* (*The Action button and Control Center*), with the two examples.

On an iPad, also as the iPad app on a Mac, the page leaves out what it doesn't have: the Action button, and *Guest Wi-Fi by the door*, as an iPad can't read NFC tags. Its *Wake the PC* is "In Control Center: *Wake device*.", and its last section is *Control Center*, without a header.

## Automations

Ideas for More › Shortcuts and for the README. Each one is a Shortcuts personal automation, made of the app's actions.

| Idea | When | Actions |
| --- | --- | --- |
| Guest Wi-Fi by the door | An NFC tag is held | *Turn guest Wi-Fi on* for 4 hours, then *Share Wi-Fi* |
| A dark bedroom | 22:00, or the Sleep Focus starts | *Set router lights* to 0 %; at 07:00, back to 100 % |
| Homework time | A button on the Home Screen | *Change schedule for now* › *Block until the schedule next allows* for the children's tablets (*Block internet* for a tablet without a schedule); a second button sets *Follow the schedule* again |
| Wake the PC | The Action button | *Wake device* |
| A restart at night | Every day at 04:00, *Ask first* off | *Restart router* |

- An automation that runs on a time runs wherever the iPhone is. Away from home, without the VPN, it fails, and Shortcuts shows the message.
- For the same thing every school night, a schedule (01 › *Devices*) is better: the router keeps it, even when no iPhone is at home.
- Whether Shortcuts runs an automation without asking is the user's setting in Shortcuts. It's separate from the action's own *Ask first*.

## The Action button and Control Center

The app has no widgets or controls of its own (00 › *Not goals*), but people can put any of its actions there:

- **Action button**: make a shortcut with the action, then choose it in Settings › Action Button › Shortcut.
- **Control Center and the Lock Screen**: add Shortcuts' own control and choose the shortcut.

More › Shortcuts explains this, with two examples: *Turn on the guest Wi-Fi for 4 hours*, and *Block internet* for a chosen device. Actions that change something need an unlocked iPhone (*Asking first, and Face ID*), so nothing changes from a locked one. An iPad has Control Center, but no Action button; on a Mac, Control Center takes the Shortcuts control from macOS 26.

## Alerts

Phase P7, in the app. Settings › **Alerts** (`AlertsView`): a switch for each, off until turned on, with a line under its name:

- **New device**: "When a device connects for the first time."
- **Router restarted**: "With why, e.g. a firmware update or a power cut."
- **IP address conflict**: "When two devices use the same IP address."
- **Public IP address changed**: "VPN devices set up with your router's address then need a new configuration."

Turning one on asks iOS for permission to send notifications, which iOS asks only the first time. While notifications are off for Netzli in the Settings app, the switch stays off, and the screen says "Notifications are off for Netzli. Turn them on in the Settings app to get alerts.", with *Open Settings* (`UIApplication.openNotificationSettingsURLString`). In demo mode the switches work, and the screen adds "The demo sends no alerts: they come from your own router." With a router, it says when background refresh last reached it, e.g. "Last checked 2 hours ago." When iOS doesn't let Netzli refresh in the background (`BackgroundRefresh.Status`), the screen says why: Background App Refresh is off for Netzli (with *Open Settings*), isn't allowed on this iPhone, or Low Power Mode is on. It checks again when the app comes back from the Settings app.

The notifications (`AlertNotifications`) have the switch's name as their title, and, with more than one router saved, the router's name under it. Tapping one opens what Home's alert of the same kind opens, on the notification's router, which the app shows if it doesn't already (`AppModel.open(_:on:)`); nothing for a router removed since. The app shows them as banners too while it's open.

- **New device**: "New on Home: Galaxy-S24, on Wi-Fi 5 GHz.", or "New on Home: Galaxy-S24." when it left again. Buttons: *Block internet* (needs an unlocked iPhone; a new device has no schedule, so it's blocked until allowed again) and *Show*, which opens the device's screen through the app's navigation (02 › *The app*). *Block internet* works like the action of that name (`Actions.block(mac:name:isListed:on:)`), without opening the app, and a second notification says how it went, in the action's words, e.g. "Galaxy-S24 can't use the internet now." or an error of *Errors*. It acts only on the notification's router: in demo mode, where actions reach the demo, it says "Leave the demo first: the alert is about your own router." instead. More than 3 new devices at once are one notification, "4 new devices on Home.", which opens Devices.
- **Router restarted**, with why, from `nmc.reboot_info` and `nmc.reboot_history` (`BootRecord.Cause`, as the Router screen words it); tapping it opens More › Router:
    - a firmware update: "Your router restarted at 03:12 for a firmware update, to 15.21.40." Swisscom installs updates by itself, usually at night, and an update always restarts the router: the start before has the `ShutdownReason` "Upgrade" (03 › *Quirks to keep*). The new version is `DeviceInfo:get`'s `SoftwareVersion` (`devices.info`); a version other than the profile's means an update too, should the history not say so, or without a version, "Your router restarted at 03:12 for a firmware update.";
    - a power cut: "Your router restarted at 03:12, after a power cut.";
    - the router itself: "Your router restarted itself at 03:12, after a problem.";
    - a restart someone asked for, e.g. in the web interface: "Your router was restarted at 03:12." One from Netzli, in the app or from a shortcut, isn't announced: Netzli gives the router the reason "Netzli" (`nmc.reboot`), which the history keeps, and whoever asked knows;
    - anything else: "Your router restarted at 03:12."; without the time in the history, "Your router restarted."
- **IP address conflict**: from `nmc.ip_conflicts`, in Home's words: "Anna's iPad and Lena's laptop use 192.168.1.10." Tapping it opens Devices, searched for the address.
- **Public IP address changed**: "Your public IP address changed." While the router's VPN is on (`wireguard.server_status`, read only when the address changed), also "VPN devices set up with the old one can't connect until they get a new configuration. DynDNS avoids this.", as a VPN device without DynDNS finds the router by its public IPv4 address (01 › *Remote access*). From `nmc.wan_status(details: true)`. The IPv4 address only: a home's IPv6 prefix rarely changes, and devices change their own IPv6 addresses all the time on purpose. The address isn't in the notification, so it doesn't show on the Lock Screen: *Show* opens More › Internet, which has it. No address, e.g. while the line is down, isn't a change: it compares addresses it saw.

How it works:

- **Background refresh** (`BackgroundRefresh`): a `BGAppRefreshTask`, asked for whenever the app goes to the background while an alert is on and a router is saved, at the earliest 30 minutes later, and again each time it runs. iOS chooses when it actually runs. Not in demo mode. Info.plist: `UIBackgroundModes` with `fetch`, and the task's identifier, `io.github.oregonpillow.netzli.refresh`, in `BGTaskSchedulerPermittedIdentifiers`. SwiftUI's `.backgroundTask(.appRefresh(_:))` runs it, also when iOS starts the app just for it.
- The task runs `RouterAccess` with a limit of 20 seconds, on the router that answers, the active one first (`AppModel.refreshInBackground`). It reads only what the alerts that are on need (`AlertReading.read`); a function the router doesn't have is left out, and any other failure ends the task without alerts:
    - new device: `devices.summary`;
    - router restarted: `nmc.reboot_info`, and `devices.info` for the firmware version, as `RouterAccess`'s check of who's there doesn't pass it on; `nmc.reboot_history` only when the boot counter changed;
    - IP address conflict: `nmc.ip_conflicts`, and `devices.summary` for the devices' names when there's a new one;
    - public IP address changed: `nmc.wan_status(details: true)`, and `wireguard.server_status` only when the address changed.
- **The comparison** (`AlertCheck.compare`) is with what's known, kept with the router's profile: the MAC addresses already seen (`seenDevices`), the boot counter, the firmware version, the addresses with a conflict, and the public IPv4 address. What the app didn't know before isn't a change: a router's first device list (as for the "New" badges), the first boot counter, the first public address. A conflict is announced when its address wasn't in the last list, so again after it ended. Then it notes what it read in the profile, sends notifications and updates the cache. When iOS says the time is up, it stops.
- The same comparison runs after each refresh of the app, without notifications, from what that refresh read (`RouterStore.noteForAlerts`; the devices through `noteDevices`): what the app has shown isn't announced later. A value from the cache isn't used, as it may be older than what's known. Home's "2 new since you last looked" uses the devices seen (01), and that part is in v1.
- Under the switches: "Alerts come when iOS lets the app check, which can be hours later, and only while this iPhone is at home or on the VPN."
- Phones with a rotating private Wi-Fi address look new whenever their address changes. The alert says "new device", which is what the router sees.

No Live Activity: it would need a widget extension.

## Testing

- **Actions**: what each one does, says and asks (`Actions`, `ActionTests`), against the demo's household, in demo mode and as a saved router with its cache; including the errors of *Errors* (`RouterAccessTests`: unreachable, wrong password, a blocked login, not available; a device that's gone) and a change that cuts its own connection.
- **Entity queries**: from a cache fixture, with renamed and forgotten devices, and two routers.
- **What Shortcuts reads** (`ShortcutsMetadataTests`): the App Intents metadata in the app (`Metadata.appintents`), which the build extracts and Shortcuts reads when the app is installed. It lists exactly the actions above, by their titles, each with a description; each has its authentication (*Asking first, and Face ID*); every text in it, down to the choices and the sentences actions read as, is in German, French and Italian; there are no Siri phrases (*No Siri*); and no text names Apple's products, e.g. Siri or the iPhone, in any language, the iPad's wording included (*No Siri*). An action the build can't describe is left out of Shortcuts without an error, so this catches what a build alone doesn't.
- **Background refresh** (`AlertCheckTests`): the comparison (new devices, a new boot counter with each cause, a new firmware version, IP address conflicts, a new public IPv4 address, and none while the line is down) from made-up readings; what the task reads, against the demo's router; and that the app's refresh notes the same. On a device, start the task from the debugger with `BGTaskScheduler`'s `_simulateLaunchForTaskWithIdentifier:`.
- **Notifications** (`AlertNotificationTests`): what each alert says, in the words of *Alerts*, and more than 3 new devices as one; where tapping one leads, on its router; *Block internet* against the demo's household, with the notification that says how it went. Settings › Alerts in the demo (`DemoTests.testAlerts`): the switches, with iOS's question the first time. The notifications as iOS shows them (`AlertTests`), which the demo sends with `-demoAlert` (02 › *Demo*): tapping one opens its screen, *Show* opens the device, and *Block internet* blocks it without opening the app, then says so.
- **The iPad** (`IPadTests.testShortcuts`): More › Shortcuts without the Action button and NFC.
- **On a device**, before each release with P6 or P7 work (07): an automation at home and one away from home; a shortcut on the Action button; the actions in Shortcuts from a TestFlight build; the alerts after a day of normal use.

## iPad and Mac

P8.2. The actions and the alerts are the same on an iPad, with Face ID or Touch ID and its passcode, Background App Refresh and Low Power Mode as on an iPhone; only More › Shortcuts differs (*More › Shortcuts*). A notification or *Open device* opens the device in the window in front, next to the list (P8.1).

A Mac with Apple silicon runs the iPad app (00 › *Not goals*). macOS tells it it's an iPad, so it uses the iPad's words, and the Mac's own entry in Devices is *This iPad*. Checked with the app on a Mac (08, 2027-01-01): it finds the router, also on a cable, and logs in; iOS's background refresh is there and takes the app's request; without Touch ID, e.g. with the lid closed, the Mac's password confirms what needs it. Whether macOS runs the refresh, and Netzli's actions in the Shortcuts app on a Mac, are the owner's check (07 › P8): Settings › Alerts says when background refresh last reached the router.
