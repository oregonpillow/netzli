# Netzli

Netzli, Swiss German for "little network", is an iPhone app to look after a Swisscom Internet Box: see what's on the network and what the internet is doing right now, and change the router's settings. It's built on what [pyinternetbox](https://github.com/oregonpillow/pyinternetbox) learned about the router, rewritten in Swift.

> **Status: P3, the everyday controls, is built.** It finds an Internet Box 4, logs in, and shows what's on the network, the Wi-Fi, the internet connection and the router, with live traffic. It changes the everyday settings, and asks first when a change could cut someone off: devices (names, blocking, schedules, time limits, fixed IPs), the Wi-Fi and the guest Wi-Fi, the VPN and its devices, restarts and the lights. It runs speed tests too. A demo household works without a router. Advanced mode comes with P4 ([docs/07-roadmap.md](docs/07-roadmap.md)).

## What it will do

- **Live traffic**: internet speed right now, split by wired, Wi-Fi band, guest network and device, with the last 15 to 25 minutes already drawn when the app opens. The router keeps that history itself.
- **Devices**: who's connected, how, how well, and how much they use. Rename them, block their internet, give them schedules and daily time limits, a fixed IP, or wake them up.
- **Wi-Fi**: names and passwords, a QR code for guests, the guest network with a timer, a schedule for turning Wi-Fi off, and, in Advanced mode, channels and band steering.
- **VPN, internet and router**: the router's WireGuard VPN with QR codes, the fibre signal, a speed test, restarts, the router's lights and temperatures.
- **A few advanced settings**, behind an *Advanced mode* switch: firewall levels, UPnP, port forwarding and DMZ, DNS servers for devices, and backups.
- **Not everything pyinternetbox can do**: telephony, custom firewall rules, logs and the rest of the long tail stay with [pyinternetbox](https://github.com/oregonpillow/pyinternetbox) and the router's web page.
- **In English, German, French and Italian.**
- **Later**: Shortcuts actions and automations (also on the Action button), alerts about new devices and restarts, iPad and Mac. No Siri and no widgets.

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
| [docs/app-store.md](docs/app-store.md) | What goes into App Store Connect: texts, answers, App Review notes, screenshots |

## How to build it with an AI

1. Do the owner's steps first ([docs/07-roadmap.md](docs/07-roadmap.md) › P0.0): a GitHub repository, Xcode selected, XcodeGen, pyinternetbox's environment, and the router's password in the agent's environment, so it can read from the router. It never changes the router's settings: steps that need that, or an iPhone, are marked **[owner]**.
2. Give the AI this repository and a checkout of [pyinternetbox](https://github.com/oregonpillow/pyinternetbox) next to it, at `../pyinternetbox`. pyinternetbox is the reference for every request the app sends.
3. Ask it to read `AGENTS.md`, then do **one phase** of [docs/07-roadmap.md](docs/07-roadmap.md), e.g. *"Implement phase P0. Stop when its checklist is done."*
4. Review its pull request, do the phase's **[owner]** steps, try it in the simulator (demo mode) or on your phone at home, and merge it.
5. Next phase. When something in the spec turns out wrong, fix the spec in the same change, so it stays true.

Phases are small enough to review, and each ends with something that runs.

## Building

You need Xcode 27.2 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The Xcode project is generated from `project.yml` and isn't committed:

```sh
xcodegen generate
open Netzli.xcodeproj
```

Run the *Netzli* scheme on a simulator. Without a router, tap *Try the demo*, or pass `-demo`, as the UI tests do.

To run it on an iPhone, put your signing team in `App/Config/Local.xcconfig` (not committed), then run `xcodegen generate` again. The app's bundle ID, `io.github.oregonpillow.netzli`, is registered to the owner's team: with another team, choose one of your own there too:

```text
DEVELOPMENT_TEAM = ABCDE12345
NETZLI_BUNDLE_ID = com.yourname.netzli
```

**Tests.** CI runs the same:

```sh
(cd Packages/InternetBoxKit && swift test)
xcodebuild test -project Netzli.xcodeproj -scheme Netzli -destination 'platform=iOS Simulator,name=iPhone 17'
find App Packages/InternetBoxKit/Sources Packages/InternetBoxKit/Tests -name '*.swift' -print0 | xargs -0 xcrun swift-format lint --strict
```

Before pushing, `tools/ci-local.sh` runs all of CI's checks on a clean copy of the current commit, with the Xcode and the simulator CI uses (it needs XcodeGen, uv and jq, and about 30 minutes). `--new-simulator` runs it on a new simulator, as on a clean machine. Put its summary in the pull request: CI's macOS job only runs when started by hand ([docs/02-architecture.md](docs/02-architecture.md) › *CI*).

`xcrun swift-format format --in-place` formats a file; leave `Generated/FunctionCatalog.swift` alone, as its generator writes it.

**Text.** The app's text is in `App/Resources/Localizable.xcstrings`, and InternetBoxKit's messages in `Packages/InternetBoxKit/Sources/InternetBoxKit/Resources/Localizable.xcstrings`, in English, German, French and Italian. Xcode adds new strings to them when it builds; `xcodebuild` doesn't, so after a build on the command line run `tools/sync-strings.sh` (it builds the app first) or `tools/sync-strings.sh <DerivedData folder>`. Then translate the new strings: `python3 tools/check-strings.py` lists what's missing ([docs/01-product-spec.md](docs/01-product-spec.md) › *Accessibility and languages*). CI fails if a catalog is out of date or a translation is missing.

**The router.** With the router's password in `IB_PASSWORD` (and `IB_HOSTNAME` if it isn't `https://internetbox.swisscom.ch`), on the home network:

```sh
cd Packages/InternetBoxKit
swift run ibox-probe info                       # model, firmware, serial number; needs no password
swift run ibox-probe call wifi.summary          # any function of the app, with secrets hidden
swift run ibox-probe help                       # the other commands
swift test --filter E2ETests                    # reads from the router (skipped without IB_PASSWORD); changes on the demos
```

They only read. Functions that change something need `--allow-writes`. The E2E tests make their changes on the router too with `IB_E2E_WRITES=1`, and the disruptive ones, e.g. Wi-Fi off and on, or a restart, with `IB_E2E_DISRUPTIVE=1` as well. Each test undoes what it changed ([docs/02-architecture.md](docs/02-architecture.md) › *Testing*). Only the owner sets these two.

The app with the router: `tools/router-ui-test.sh` runs the UI test that goes through onboarding in the simulator and opens every tab. It only reads, and logs in once. It hands the password to the app through a named pipe, as Xcode keeps the environment in its test results and logs, and it runs the test in a simulator of its own, which it deletes afterwards with the router's data:

```sh
tools/router-ui-test.sh                         # or tools/router-ui-test.sh 'iPhone 16'
```

**Fixtures.** Demo mode and the decoder tests use the router's real answers, with personal data replaced: `Packages/InternetBoxKit/Sources/DemoRouter/Resources/Fixtures/IB4-00.json`. To record them again, on the home network with `IB_PASSWORD` set (it only reads), then check the file before committing it, as it goes into a public repository:

```sh
cd ../pyinternetbox
uv run python ../netzli/tools/capture_fixtures.py
```

Next to it, `IB4-00-*.json` hold answers the capture doesn't record, as it only reads: the Wi-Fi scans (`IB4-00-scan-0.json` for the radio `wifi0_bcm`), and a device on the guest Wi-Fi (`IB4-00-guest.json`), which needs the guest Wi-Fi on. The demo merges them into the model's. Each is one call, recorded with `ibox-probe call wifi.scan --arg id=0 --allow-writes --record <file>`; `--allow-writes` is the owner's (AGENTS). The guest device's needs no `--allow-writes`: `ibox-probe call wifi.station_stats --arg id=wlguest2 --record <file>`.

**Generated files.** `docs/05-feature-catalog.md`, `FunctionCatalog.swift`, `Fixtures/golden-requests.json` and `Fixtures/anonymizer-sample.json` are written by the scripts in `tools/`, in pyinternetbox's environment (`uv sync` in a checkout at `../pyinternetbox`). CI fails if they're out of date:

```sh
cd ../pyinternetbox
uv run python ../netzli/tools/gen_feature_catalog.py ../netzli/docs/05-feature-catalog.md
uv run python ../netzli/tools/export_golden_requests.py
uv run python ../netzli/tools/anonymize.py --write-sample
```

## Disclaimer

Not affiliated with or endorsed by Swisscom. The router's API isn't public: this app uses it the way the router's web interface does, as pyinternetbox does. Use at your own risk.

## Licence

MIT: see [LICENSE](LICENSE).
