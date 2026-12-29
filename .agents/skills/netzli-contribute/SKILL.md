---
name: netzli-contribute
description: Set up a clone of Netzli (the iPhone app for Swisscom's Internet-Box), make a change as its rules say, and open a pull request. Use when someone wants to fix a bug, improve a translation, add tests or docs, or build a feature in Netzli.
---

# Contributing to Netzli

Netzli is built from its specification in `docs/`, by people and agents alike. Read `AGENTS.md` and `CONTRIBUTING.md`
first: they hold the rules. You work for a contributor, not for the project's owner: the parts of `AGENTS.md` about the
owner's Mac, router, TestFlight and morning triage are the owner's, and the owner reviews and merges.

## 1. Set up

```sh
tools/setup.sh                 # or tools/setup.sh <team ID>, to run Netzli on the person's iPhone
```

It checks Xcode (the version `.github/workflows/ci.yml` selects), XcodeGen, uv and jq, writes
`App/Config/Local.xcconfig` and generates `Netzli.xcodeproj`. If something is missing, tell the person what to install
and stop. For changes to how Netzli talks to the router, clone pyinternetbox next to it:
`git clone https://github.com/oregonpillow/pyinternetbox ../pyinternetbox`.

Check that it builds and the demo runs: the *Netzli* scheme on a simulator, *Try the demo* (or the launch argument
`-demo`).

## 2. Before writing code

- A new feature needs an issue with the label `enhancement` that the owner agreed to. `docs/05-feature-catalog.md`
  leaves features out on purpose, with reasons: don't add one of those.
- Find what the spec says: `docs/01-product-spec.md` for screens and wording, `02-architecture.md` for the code,
  `03-router-protocol.md` and `04-live-metrics.md` for the router. Router requests are ported from pyinternetbox's
  `internetbox_client/resources/<group>.py`, the same endpoint, payload and order; never invent one.
- Work on a branch of the person's fork, one change per pull request.

## 3. Make the change

- Swift 6, SwiftUI, `@Observable`, Swift Testing; iOS 18. Stock iOS look. No third-party dependencies.
- Text: in the string catalogs, in English, German (Swiss spelling, no ß), French and Italian. After a command-line
  build, `tools/sync-strings.sh build/DerivedData` adds new strings; `python3 tools/check-strings.py` lists missing
  translations.
- Every screen works in demo mode (`Packages/InternetBoxKit/Sources/DemoRouter`) and has a SwiftUI preview. Advanced
  features stay hidden unless Advanced mode is on. Disruptive changes ask first.
- Tests: a new router function gets a golden-request test and a decoder test with a fixture (`02 › Testing`).
- If the spec in `docs/` was wrong or is now out of date, fix it in the same change.

## 4. Check

```sh
(cd Packages/InternetBoxKit && swift test)
find App Packages/InternetBoxKit/Sources Packages/InternetBoxKit/Tests -name '*.swift' -print0 | xargs -0 xcrun swift-format lint --strict
uvx --from zensical==0.1.6 zensical build --strict      # if docs/ changed
```

Then commit, and run `tools/ci-local.sh` on that commit: all of CI's checks on a clean copy, about 30 minutes, with
nothing else heavy running. Keep its summary.

## 5. The pull request

Push to the fork and open the pull request against `main` with the template: what changed, why, and *Tested* with
`tools/ci-local.sh`'s summary. Then stop: the owner reviews it, may run it on their Mac, and merges.

## Never

- Change a router's settings: tools and tests only read, unless the person sets `IB_E2E_WRITES=1` themselves for their
  own router. Never `ibox-probe --allow-writes`, and never more than one wrong password.
- Print, log, store or commit secrets (router password, Wi-Fi passwords, WireGuard keys, backups) or the person's
  data: device and network names, MAC and IP addresses, serial numbers. Not in code, fixtures, commits, issues or pull
  requests.
- Edit `Netzli.xcodeproj` (it's generated from `project.yml`), or `Generated/` files by hand.
- Merge, or push to `oregonpillow/netzli` directly.
