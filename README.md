# Netzli

Netzli, Swiss German for "little network", is an iPhone app to look after a Swisscom Internet Box: see what's on the network and what the internet is doing right now, and change the router's settings. It's built on what [pyinternetbox](https://github.com/oregonpillow/pyinternetbox) learned about the router, rewritten in Swift.

> **Status: planning.** This repository holds the specification only; there is no code yet.

## What it will do

- **Live traffic**: internet speed right now, split by wired, Wi-Fi band, guest network and device, with the last 15 to 25 minutes already drawn when the app opens. The router keeps that history itself.
- **Devices**: who's connected, how, how well, and how much they use. Rename them, block their internet, give them schedules and daily time limits, a fixed IP, or wake them up.
- **Wi-Fi**: names and passwords, a QR code for guests, the guest network with a timer, a schedule for turning Wi-Fi off, and, in Advanced mode, channels and band steering.
- **VPN, internet and router**: the router's WireGuard VPN with QR codes, the fibre signal, a speed test, restarts, the router's lights and temperatures.
- **A few advanced settings**, behind an *Advanced mode* switch: firewall levels, UPnP, port forwarding and DMZ, DNS servers for devices, and backups.
- **Not everything pyinternetbox can do**: telephony, custom firewall rules, logs and the rest of the long tail stay with [pyinternetbox](https://github.com/oregonpillow/pyinternetbox) and the router's web page.
- **Later**: Shortcuts actions and automations (also on the Action button), alerts about new devices and restarts, iPad and Mac, and German, French and Italian. No Siri and no widgets.

It talks only to the router, on the home network or through the router's own WireGuard VPN. There's no server and no account, and nothing is tracked.

## The specification

Read in this order:

| Document | What it covers |
| --- | --- |
| [AGENTS.md](AGENTS.md) | Rules for whoever implements this, human or AI. **Start here.** |
| [docs/00-overview.md](docs/00-overview.md) | Goals, decisions made so far, supported routers, glossary |
| [docs/01-product-spec.md](docs/01-product-spec.md) | What the app does: screens, Everyday and Advanced mode, safety, demo mode |
| [docs/02-architecture.md](docs/02-architecture.md) | How it's built: Swift package, app, security, testing, release |
| [docs/03-router-protocol.md](docs/03-router-protocol.md) | How to talk to the router: login, requests, answers, quirks |
| [docs/04-live-metrics.md](docs/04-live-metrics.md) | Live traffic and health: which data exists, how often, and how to turn it into speeds |
| [docs/05-feature-catalog.md](docs/05-feature-catalog.md) | The pyinternetbox functions the app uses and where, and those it leaves out |
| [docs/06-shortcuts-alerts.md](docs/06-shortcuts-alerts.md) | Shortcuts, automations and alerts (later phases) |
| [docs/07-roadmap.md](docs/07-roadmap.md) | Phases, tasks and when each one is done |
| [docs/08-open-questions.md](docs/08-open-questions.md) | Decisions still to make, things to check on a router, risks |

## How to build it with an AI

1. Do the owner's steps first ([docs/07-roadmap.md](docs/07-roadmap.md) › P0.0): a GitHub repository, Xcode selected, XcodeGen, pyinternetbox's environment, and the router's password in the agent's environment, so it can read from the router. It never changes the router's settings: steps that need that, or an iPhone, are marked **[owner]**.
2. Give the AI this repository and a checkout of [pyinternetbox](https://github.com/oregonpillow/pyinternetbox) next to it, at `../pyinternetbox`. pyinternetbox is the reference for every request the app sends.
3. Ask it to read `AGENTS.md`, then do **one phase** of [docs/07-roadmap.md](docs/07-roadmap.md), e.g. *"Implement phase P0. Stop when its checklist is done."*
4. Review the result, do the phase's **[owner]** steps, try it in the simulator (demo mode) or on your phone at home, and commit.
5. Next phase. When something in the spec turns out wrong, fix the spec in the same change, so it stays true.

Phases are small enough to review, and each ends with something that runs.

## Disclaimer

Not affiliated with or endorsed by Swisscom. The router's API isn't public: this app uses it the way the router's web interface does, as pyinternetbox does. Use at your own risk.

## Licence

MIT: see [LICENSE](LICENSE).
