---
hide:
  - navigation
---

# Privacy policy

*1 January 2027*

**Netzli collects no data.** It has no servers, no accounts and no analytics, it doesn't send crash reports, and it
doesn't track you.

## What stays on your iPhone

- Netzli talks only to your Internet-Box: on your home network, or through your router's VPN when you're away. What it
  reads from the router, e.g. the names of your devices, stays on your iPhone, so Netzli can show it at once next time.
- If you turn on alerts, in *Settings › Alerts*, Netzli checks your router from time to time in the background, when
  iOS lets it. The notifications come from your iPhone itself, not from a server. To tell what's new, Netzli keeps what
  it saw last: the devices it has seen, the router's last restart and firmware version, IP address conflicts, and your
  public IP address. It also keeps when it checked in the last 7 days, and whether it reached your router, for
  *Settings › Alerts* and the report below.
- Your router's password, and the configurations of the VPN devices you add in Netzli, are in the iPhone's Keychain, on
  this iPhone only: not in iCloud, and not moved to another iPhone.
- Live speeds are kept only while Netzli is open. Speed test results are kept on your iPhone. The router runs the speed
  test itself, with your provider's servers.
- Face ID and the passcode are handled by iOS: Netzli only learns whether they succeeded.
- Netzli adds to Photos only the QR code for your Wi-Fi, when you choose *Save Image*.
- When you share a QR code or a VPN configuration, it goes where you send it.
- Links in Netzli open in Safari.

## Reporting a problem

*Report a problem*, in *Settings › About*, writes a report for Netzli's developers: which iPhone, router and version of
Netzli you have, and what went wrong lately, e.g. which of the router's functions failed, and how. It holds nothing
about your home: no names, addresses, passwords, Wi-Fi networks or settings.

- Netzli shows you the report in full, and doesn't send it. You choose whether to post it, on GitHub, where everyone can
  read it, and you need a GitHub account for that.
- For the report, Netzli keeps on your iPhone what went wrong in the last 7 days, as a short list of kinds and numbers,
  and, if Netzli crashed, the kind of crash and where in Netzli's code it happened, as iOS hands it over after a crash.
  Nothing else, and nothing that names you or your home.
- If you turn on *Add the router's answers*, Netzli asks your router again for everything it shows and saves the
  answers in a file (a .zip) for you to add to the report. Names, MAC and IP addresses, serial numbers, keys and passwords in it
  are replaced, and so are dates, times and how much data was used; the settings you made, such as port forwarding,
  DNS servers, schedules and the VPN, are left out, except for their shape. What's left is how your router works: its
  model, its Wi-Fi channels and the like, and for each device its kind and maker, such as "iPhone" and "Apple". Netzli
  doesn't send the file either: it stays on your iPhone until you leave the report, unless you save or share it.

## Removing it

In Netzli, *Settings › Routers*, swipe a router and tap *Remove*: Netzli forgets its password and what it saved about
it. Deleting the app deletes what Netzli saved. iOS can keep Keychain items after an app is deleted, so remove your
routers first to delete their passwords and VPN configurations too.

## Contact

Questions about this policy: see [Support](support.md). If this policy changes, this page will say what changed and
when.

## Changes

- *1 January 2027*: alerts, and what Netzli keeps on your iPhone for them.
- *29 December 2026*: *Reporting a problem*, what Netzli keeps on your iPhone for it, and the file of the router's
  answers.
