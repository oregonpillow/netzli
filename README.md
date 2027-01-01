<div align="center">
  <img src="docs/images/logo.png" width="128" alt="Netzli's icon: a cow with a Wi-Fi symbol above its head" />
  <h1>Netzli</h1>
  <p><b>Your Swisscom Internet-Box, on your iPhone.</b></p>
  <p><a href="https://oregonpillow.github.io/netzli/"><b>Website and documentation</b></a></p>
</div>
<br>

<p align="center">
  <img src="docs/images/home.jpg" width="230" alt="Home: whether the internet works, its speed now and the devices connected" />
  &nbsp;&nbsp;
  <img src="docs/images/live.jpg" width="230" alt="Live: the speed over the last 15 minutes, split by wired, Wi-Fi and guests" />
  &nbsp;&nbsp;
  <img src="docs/images/devices.jpg" width="230" alt="Devices: who's connected, and how much each one uses" />
</p>

Netzli, Swiss German for "little network", is an iPhone app to look after a Swisscom Internet-Box. See what's on your
home network and what the internet is doing right now, and change the everyday settings without the router's web page:

- **Live**: the router's traffic, split by wired, Wi-Fi and guests, with the last 15 minutes already there.
- **Devices**: who's connected and how much they use. Rename them, block their internet, give them a bedtime schedule
  or a daily time limit.
- **Wi-Fi**: the Wi-Fi and the guest Wi-Fi, their names and passwords, and a QR code to share them.
- **Shortcuts**: the app's actions in Shortcuts, for automations, the Action button and Control Center, e.g. the guest
  Wi-Fi on for 4 hours from an NFC tag by the door, or the router's lights off at bedtime.
- **And more**: speed tests, the router's own VPN, restarts and the router's lights. Advanced mode adds firewall
  levels, port forwarding, DNS servers and backups.

It's made for Swisscom's Internet-Box, from the Internet-Box 2 to the 5 Pro: see which ones it's tested on in
[Supported routers](https://oregonpillow.github.io/netzli/00-overview/#supported-routers). It talks only to your
router: no account, no servers, no tracking. It's free, in English, German, French and Italian, for iOS 18 or later,
and coming to the App Store. No router at hand? Tap *Try the demo*.

## Documentation

On the [website](https://oregonpillow.github.io/netzli/):

- [Support](https://oregonpillow.github.io/netzli/support/): questions and problems
- [Privacy policy](https://oregonpillow.github.io/netzli/privacy/)
- [Development](https://oregonpillow.github.io/netzli/development/): how to build and test the app, and the
  specification it's built from. AI agents start with [AGENTS.md](AGENTS.md).
- [Contributing](CONTRIBUTING.md): fixes, routers, translations and ideas are welcome; this says how.

Netzli is built on what [pyinternetbox](https://github.com/oregonpillow/pyinternetbox) learned about the router,
rewritten in Swift.

## Disclaimer

Not affiliated with or endorsed by Swisscom. The router's API isn't public: this app uses it the way the router's web
interface does, as pyinternetbox does. Use at your own risk.

## Licence

MIT: see [LICENSE](LICENSE).
