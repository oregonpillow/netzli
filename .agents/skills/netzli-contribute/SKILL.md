---
name: netzli-contribute
description: Set up a clone of Netzli (the iPhone app for Swisscom's Internet-Box), make a change as its rules say, and open a pull request. Use when someone wants to fix a bug, improve a translation, add tests or docs, or build a feature in Netzli.
---

# Contributing to Netzli

Netzli is built from its specification in `docs/`, by people and agents alike. Read `AGENTS.md` and `CONTRIBUTING.md`
first: they hold the rules. You work for a contributor, not for the project's owner: the parts of `AGENTS.md` about the
owner's Mac, router and TestFlight are the owner's, and the owner reviews and merges.

## 1. Set up

```sh
tools/setup.sh                 # or tools/setup.sh <team ID>, to run Netzli on the person's iPhone
```

It checks Xcode (the version `.github/workflows/ci.yml` selects), the simulator CI tests on, XcodeGen, uv and jq,
writes `App/Config/Local.xcconfig` (or adds the team to it) and generates `Netzli.xcodeproj`. A ✗ means it can't go
on: tell the person what to install, and stop. A ! is fine for building, but `tools/ci-local.sh`, which every pull
request needs, wants it: the exact Xcode (developer.apple.com/download/all has older ones), that simulator, uv and jq.
No signing team is needed for the simulator.

Check that it builds and the demo runs. From the command line, with the simulator `ci.yml` names (`xcrun simctl list
devices available` gives its ID):

```sh
xcodebuild build -quiet -project Netzli.xcodeproj -scheme Netzli -derivedDataPath build/DerivedData \
    -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.2'
xcrun simctl boot <ID>
xcrun simctl install <ID> build/DerivedData/Build/Products/Debug-iphonesimulator/Netzli.app
xcrun simctl launch <ID> io.github.oregonpillow.netzli -demo     # with your team: your NETZLI_BUNDLE_ID
xcrun simctl io <ID> screenshot demo.png                          # Home, with the demo's banner and data
```

Keep `build/DerivedData`: `tools/sync-strings.sh` reads it (step 3). In Xcode: the *Netzli* scheme on a simulator,
then *Try the demo*. Shut the simulator down when you're done (`xcrun simctl shutdown <ID>`).

pyinternetbox is only needed to change how Netzli talks to the router, or the generated files (below): clone it next
to this repository, `git clone https://github.com/oregonpillow/pyinternetbox ../pyinternetbox`, then `uv sync` in it.

## 2. Before writing code

- A new feature needs an issue with the label `enhancement` that the owner agreed to. `docs/05-feature-catalog.md`
  leaves features out on purpose, with reasons: don't add one of those.
- Find what the spec says: `docs/01-product-spec.md` for screens and wording, `02-architecture.md` for the code,
  `03-router-protocol.md` and `04-live-metrics.md` for the router. Router requests are ported from pyinternetbox's
  `internetbox_client/resources/<group>.py`, the same endpoint, payload and order; never invent one. A request
  pyinternetbox doesn't send goes into pyinternetbox first: an issue or a pull request there, with its tests (its
  `TODO.md`, which AGENTS mentions, is the owner's own list). The Netzli change waits for it.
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
(cd Packages/InternetBoxKit && swift test -Xswiftc -warnings-as-errors)
find App Packages/InternetBoxKit/Sources Packages/InternetBoxKit/Tests -name '*.swift' -print0 | xargs -0 xcrun swift-format lint --strict
python3 tools/check-strings.py                          # every string in all four languages
xcodebuild test -quiet -project Netzli.xcodeproj -scheme Netzli -derivedDataPath build/DerivedData \
    -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.2' -only-testing:NetzliTests     # the app's unit tests
uvx --from zensical==0.1.6 zensical build --strict      # if docs/ changed
```

`swift test` prints three runs: count the "Test run with N tests" lines, about 340 tests in all; the "Executed 0 tests"
lines are XCTest's, which has none. The suite "Against the router" skips itself without `IB_PASSWORD`: that's expected,
so don't ask for the router's password. The app's UI tests take about 20 minutes: `tools/ci-local.sh` runs them.

Then commit, and run `tools/ci-local.sh` on that commit: all of CI's checks on a clean copy, with the UI tests, about
30 minutes, with nothing else heavy running. It needs network access, as it clones pyinternetbox. Keep its summary.

## 5. The pull request

Push to the fork and open the pull request against `main` with the template: what changed, why, and *Tested* with
`tools/ci-local.sh`'s summary. Then stop: the owner reviews it, may run it on their Mac, and merges.

## Never

- Change a router's settings: tools and tests only read, unless the person sets `IB_E2E_WRITES=1` themselves for their
  own router. Never `ibox-probe --allow-writes`, and never more than one wrong password.
- Print, log, store or commit secrets (router password, Wi-Fi passwords, WireGuard keys, backups) or the person's
  data: device and network names, MAC and IP addresses, serial numbers. Not in code, fixtures, commits, issues or pull
  requests.
- Edit `Netzli.xcodeproj` (it's generated from `project.yml`: `xcodegen generate`), or by hand the generated files:
  `docs/05-feature-catalog.md`, `Packages/InternetBoxKit/Sources/InternetBoxKit/Generated/`,
  `Fixtures/golden-requests.json` and `Fixtures/anonymizer-sample.json`. `docs/development.md` › *Generated files*
  says how to write them again, in pyinternetbox's environment.
- Merge, or push to `oregonpillow/netzli` directly.
