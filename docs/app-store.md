# App Store

What goes into App Store Connect for Netzli 1.0, in English (07 › P5.5, 02 › *Release*). The owner approved the texts
(2026-12-04) and enters them. German, French and Italian come with P9.

Each text is in a code block, ready to copy. Apple's limits, in characters, are in brackets.

## App information

- **Name** [30]: `Netzli`
- **Category**: Utilities. No secondary category.
- **Age rating**: 4+. In the questionnaire, *No* or *None* everywhere:
  - *Parental controls*: No. Apple means controls over what the app itself shows. Netzli's internet blocking controls
    the router, not the app's content.
  - *Unrestricted web access*: No. Links open in Safari, not in the app.
- **Privacy**: *Data Not Collected* (02 › *Security and privacy*).
- **Privacy policy URL**: https://oregonpillow.github.io/netzli/privacy/
- **Support URL**: https://oregonpillow.github.io/netzli/support/
- **Marketing URL** (optional): https://oregonpillow.github.io/netzli/
- **Copyright**: `2026 Timothy Pillow`
- **Price**: free. No in-app purchases.

## Texts

### Subtitle [30]

Says which routers Netzli is for, the first thing people need to know.

```text
For your Swisscom Internet-Box
```

### Promotional text [170]

It can change without a new version.

```text
See what's on your Wi-Fi and what the internet is doing right now. Block a device's internet at bedtime, and share the Wi-Fi with guests as a QR code.
```

### Keywords [100]

Comma-separated, without spaces. App Store search already uses the name and the subtitle, so their words aren't
repeated; *internetbox* catches the name written without its hyphen.

```text
router,wifi,wlan,network,home,devices,guest,parental,speed test,vpn,wireguard,internetbox,fibre
```

### Description [4000]

```text
Netzli looks after your Swisscom Internet-Box from your iPhone. See what's on your home network and what the internet is doing right now, and change the everyday settings without the router's web page.

IS EVERYTHING OK?
Home answers that on one screen: whether the internet works, how fast it is right now, how many devices are connected, and anything that needs you, e.g. a device that's blocked now or a router that restarted.

LIVE
The internet's speed right now, with the last 15 minutes already drawn when Netzli opens. Split by wired, Wi-Fi band, guest Wi-Fi and device, with how much each Wi-Fi device has used.

DEVICES
Who's connected, how, how well and how much they use. Rename them, block their internet, give them a bedtime schedule or a daily time limit, always the same IP address, or wake them up.

WI-FI
Turn the Wi-Fi and the guest Wi-Fi on and off, change their names and passwords, and share them as a QR code. The guest Wi-Fi can turn itself off after a few hours, and the Wi-Fi at night.

AND MORE
A speed test. The router's own VPN, for when you're away, with a QR code for each device. Restarts, the router's lights and temperatures, and the fibre signal. Advanced mode adds firewall levels, port forwarding, DNS servers for your devices, and backups.

SAFE
Changes that cut someone off ask first, and say so when they'll cut off this iPhone too. After every change, Netzli reads the setting back from the router.

PRIVATE
Netzli talks only to your router: on your home network, or through the router's VPN. No account, no servers, no tracking, and nothing is collected. Passwords stay hidden until Face ID or the passcode shows them.

No router at hand? Tap Try the demo.

Works with the Internet-Box 4, and should with the Internet-Box 3 and 5. Netzli isn't from Swisscom, and isn't affiliated with or endorsed by Swisscom.
```

### What's new

Not needed for 1.0.

## App Review

- **Sign-in required**: No. Netzli has no account; the router's password is the household's own.
- **Notes** [4000]:

```text
Netzli manages a home router, the Swisscom Internet-Box, on the local network. It has no account and no server.

Without the router, tap "Try the demo" on the first screen: every feature works, with a made-up household and simulated traffic. A banner at the top says it's the demo; "Leave demo" there goes back to the first screen.

To see the advanced settings too (firewall, port forwarding, DNS servers, backups), turn on More > Settings > Advanced mode.

Showing a Wi-Fi password, a VPN configuration or a backup asks for Face ID or the passcode. Photos is used only to save the Wi-Fi's QR code, from the share sheet's "Save Image".
```

- **Contact**: the owner's name, e-mail and phone, which only Apple sees.

## TestFlight

For P5.7 (07): a few households test a build before the release, ideally one with a DSL line (Internet-Box 3 or 5),
one with an Internet-Box 5, and one with WLAN-Boxes (08 › H12 to H15). They're *external* testers: Apple reviews the
first build for TestFlight (*Beta App Review*, usually within a day), and the later ones of the same version mostly
not.

`tools/testflight.sh` uploads a build of `main`, version 1.0.0 with the number of commits on `main` as its build
number (02 › *Release*). The agent runs it after each merge that testers should get (08, 2026-12-04). **[owner]** In
App Store Connect › Netzli › TestFlight:

- **Test Information**: the texts below; the feedback e-mail is the owner's. *Privacy Policy URL* stays empty until
  the pages are online (P5.8): it isn't required for TestFlight.
- **Beta App Review Information**: the contact, and the App Review notes above.
- **External Testing**: a group, *Households*, with the build. Testers join by e-mail invitation or a public link;
  each needs an iPhone with iOS 18 or later and the TestFlight app.

### Beta App Description [4000]

```text
Netzli shows and manages your Swisscom Internet-Box from your iPhone: what's connected, your Wi-Fi and guest Wi-Fi, how fast the internet is right now, when your children's devices are online, and more.

This test is for households with an Internet-Box. Netzli was built with an Internet-Box 4 on a fibre line: does it work just as well with yours?

Without a router, tap "Try the demo" on the first screen.
```

### What to Test [4000]

```text
Thank you for testing Netzli!

1. At home, on your Wi-Fi, open Netzli and log in with the password of your router's web page (internetbox.swisscom.ch).
2. Look around: Home, Live, Devices, Wi-Fi and More. Is anything missing, wrong or hard to understand?
3. Try something you can easily undo, such as the guest Wi-Fi on and off, or a new name for a device.

Especially helpful: an Internet-Box 3 or 5, a DSL (copper) line, or WLAN-Boxes. Please send screenshots of Home, Live, and More > Router, which shows your model.

To send feedback, take a screenshot in Netzli and tap "Share Beta Feedback", or open the TestFlight app > Netzli > "Send Beta Feedback". Screenshots show your devices' names: crop them out if you prefer.

Netzli talks only to your router, and sends nothing anywhere else. TestFlight sends crash reports to the developer.
```

### Feedback

TestFlight's feedback, with its screenshots, is in App Store Connect › TestFlight › *Feedback*, and crashes under
*Crashes*. It shows testers' devices and networks: it stays there, and only what was learned about their routers goes
into the docs (08), as for the owner's router, without names or addresses. The build number gives the commit.

## Screenshots

`tools/app-store-screenshots.sh` makes them with the UI test `AppStoreScreenshots`: the demo without its banner
(`-screenshots`), at 9:41 with a full battery, in light mode. They're saved in `build/app-store/`, which git ignores.

| Order | Screen |
| --- | --- |
| 1 | Home |
| 2 | Live |
| 3 | Devices |
| 4 | A device: Noah's iPad, watching videos |
| 5 | The schedule editor: Lena's iPad, every night |
| 6 | Share Wi-Fi, with the QR code |
| 7 | Speed test, with its result |

The script makes both sets App Store Connect asks for, about 3 minutes each:

- **6.3-inch iPhone** ("iPhone with Dynamic Island, medium display"), the one size App Store Connect requires: the
  iPhone 18 Pro simulator, 1206 × 2622 pixels. App Store Connect scales them for the other iPhones. The 6.9-inch size
  (1320 × 2868) is optional: App Store Connect didn't take those for the required size (08, 2026-12-06).
- **iPhone Duo**, its outer display: 1398 × 2034 pixels. App Store Connect requires them from April 2027 for apps
  built with the iOS 27.1 SDK or later, as Netzli is, and the store then shows a "made for iPhone Duo" badge. Netzli
  runs on it as on any iPhone, without a layout of its own (P8). **[owner]** try it on the Duo simulator before the
  release.
