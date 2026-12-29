# AGENTS.md

Instructions for anyone, human or AI, implementing Netzli from this specification.

## Read first

Contributing to Netzli, e.g. from a fork? Start with *Contributors* below and [CONTRIBUTING.md](CONTRIBUTING.md); this section and the roadmap's phases are how the owner builds Netzli.

1. [docs/development.md](docs/development.md), then the docs in order: 00 → 08. 05 is a long reference table: skim it, then look things up as you need them.
2. Work one phase of [docs/07-roadmap.md](docs/07-roadmap.md) at a time. A phase is done when every item on its checklist is. Steps marked **[owner]** are the owner's: prepare them, say exactly what to do, and leave them (07 › *Who does what*).

## The reference implementation

pyinternetbox (`../pyinternetbox`, or https://github.com/oregonpillow/pyinternetbox) already talks to the router correctly. **Port from it; don't guess.**

- For every router function, read the Python method in `internetbox_client/resources/<group>.py`. Send the same endpoint and the same payload, in the same request form (`/ws` or `/sysbus/...`), and in the same order when a method makes several calls.
- Docstrings hold what was learned about the router, e.g. "the router silently drops a period that wraps past Sunday midnight". Keep those rules, and keep them in a doc comment on the Swift function.
- Port the input checks too, e.g. Wi-Fi names and passwords, MAC addresses, schedule times, DNS server addresses and WireGuard client names. Their error messages explain the rule to the user: keep the meaning, in the app's words.
- `utils/APIClient.py` is the session: login, a new login after HTTP 401, logout, file transfers. `utils/confirmations.py` holds the questions to ask before a disruptive change (05 shows them, in the app's wording where it differs). `utils/helpers.py` hides secrets and normalizes MAC addresses. `internetbox_client/mcp_server/server.py` combines functions into overviews (`router_overview`, `firewall_overview`, ...) and has the speed test's polling loop; those are good models for screens.
- **Port only the functions [docs/05-feature-catalog.md](docs/05-feature-catalog.md) puts in the app** (Everyday, Advanced or Internal). The others are left out on purpose (00 › D3). To add one, move it in the generator's map first (05 › *Keeping this up to date*).
- `docs/API_MAP.md` lists every endpoint the router has. Don't call endpoints, or send parameters, that pyinternetbox doesn't: they go into pyinternetbox first, with its tests, so both projects stay in step. pyinternetbox is the owner's project: propose the change, don't make it.
- Proposals for pyinternetbox, and anything else you notice about it, go into `../pyinternetbox/TODO.md`, the owner's list for later. Don't commit that file, and don't change anything else in pyinternetbox.

## Rules

- **The real router: read, don't change.** With `IB_PASSWORD` set (and `IB_HOSTNAME`, which defaults to `https://internetbox.swisscom.ch`, as in pyinternetbox), reading from the owner's router is fine: `ibox-probe`, the fixture script, the E2E tests' reads, the app's UI test with the router (`tools/router-ui-test.sh`). Never change its settings: don't set `IB_E2E_WRITES` or `IB_E2E_DISRUPTIVE`, don't use `ibox-probe --allow-writes`, and never send more than one wrong password (08 › H2). The E2E tests that change something run only with `IB_E2E_WRITES=1`, disruptive ones (Wi-Fi off, restarts, new passwords) only with `IB_E2E_DISRUPTIVE=1` too, and only the owner sets them. pyinternetbox's disruptive tests need `IB_E2E_DISRUPTIVE=1` too; it has no `IB_E2E_WRITES`.
- **Never log, print, store in plain files or send secrets**: the router password, Wi-Fi passwords, WireGuard keys and configurations, backup files. Logs go through the redaction in 02 › *Security and privacy* (Logging).
- **No third-party dependencies** without a short written reason in [docs/00-overview.md](docs/00-overview.md) › Decisions. Apple's frameworks cover what's needed.
- **No servers, analytics or crash reporters** that send data off the phone.
- **Swift 6 with strict concurrency**, SwiftUI, Observation (`@Observable`), Swift Testing. Minimum iOS 18.
- **The project file is generated**: edit `project.yml` (XcodeGen), never `*.xcodeproj` by hand.
- **The docs are the website** (02 › *Release*): what's in `docs/` is published. Write it as Zensical reads it: a nested list indented by 4 spaces, a blank line before a list, and links out of `docs/` as full GitHub addresses. `uvx --from zensical==0.1.6 zensical build --strict` checks it.
- **Everything works in demo mode**: every screen, without a router. App Review depends on it, and so do previews and UI tests.
- **The look is stock iOS** ([docs/01-product-spec.md](docs/01-product-spec.md) › *Look*): system components and colours, nothing custom without a reason.
- **Advanced features stay hidden** in the app unless Advanced mode is on. [docs/05-feature-catalog.md](docs/05-feature-catalog.md) says which features are Advanced. Shortcuts can't hide actions, so Advanced actions refuse to run while Advanced mode is off ([docs/06-shortcuts-alerts.md](docs/06-shortcuts-alerts.md) › *Advanced*).
- **Disruptive changes ask first**, and warn when they'll cut off this iPhone too (01 › *Safety*).

## Writing for users

The app's text follows pyinternetbox's documentation style: plain words, short sentences, what happens rather than how it works.

- "Block internet", not "Enable ToD schedule". "Turns off in 3 hours", not "ActivationTimeout: 3".
- Say what a change does to people: "Every device on Wi-Fi will lose its connection, including this iPhone."
- Units: speeds in Mbit/s or Gbit/s, amounts in MB or GB (decimal), signal in dBm with a word for it: "Excellent", "Good", "Fair" or "Weak".
- Use string catalogs (`Localizable.xcstrings`). The app is in English, German, French and Italian: translate a new string in the same change, as [docs/01-product-spec.md](docs/01-product-spec.md) › *Accessibility and languages* says.

## Done means

For every phase:

- `xcodegen generate` and a clean build succeed, with no warnings in our code.
- `swift test` in `Packages/InternetBoxKit` and the app's tests pass.
- `tools/ci-local.sh` passes on the commit you push, and its summary is in the pull request (02 › *CI*).
- New router functions have a golden-request test (02 › *Testing*) and a decoder test with a fixture.
- The new screens work in demo mode and have SwiftUI previews.
- What you learned about the router goes into the docs: into [docs/03-router-protocol.md](docs/03-router-protocol.md) or [docs/04-live-metrics.md](docs/04-live-metrics.md), and the checks you did in [docs/08-open-questions.md](docs/08-open-questions.md) have their answers there.
- If the spec was wrong or unclear, it's fixed in the same change.

## Contributors

Working for someone other than the owner, e.g. on a fork? The rules above hold for you too; *Working with the owner* below and *A new machine* are about the owner's Mac, router and accounts, and aren't yours. Start with [CONTRIBUTING.md](CONTRIBUTING.md), not with the roadmap's phases. Proposals for pyinternetbox are an issue or a pull request there, not its `TODO.md`. The skills in `.agents/skills/` (also `.claude/skills/` and `.github/skills/`) walk through the common jobs: `netzli-contribute`, `netzli-troubleshoot` and `netzli-new-router`. The router is the person's own: read only, and never a second wrong password. You don't merge, and you don't push to `oregonpillow/netzli`: the owner reviews pull requests.

## Working with the owner

How the work runs day to day, as agreed with the owner. It holds for every session, on any machine.

- **One step per pull request**, from its own branch. Commit in sensible steps, signed (`git commit -S`, with the SSH key GitHub knows as a signing key). **Never merge**: the owner merges, with a merge commit, when they say so for that pull request. After a merge, pull `main`, run `xcodegen generate` and delete the local branch; GitHub deletes the remote one.
- **CI runs on the Mac you work on.** Commit first, then run `tools/ci-local.sh` on that commit, with no other heavy builds while it runs (about 30 minutes). Its summary goes into the pull request's *Tested*. One run per pull request, at the end: bundle small string and doc changes rather than testing each one. A commit that changes only docs or code comments, on top of one that passed, needs no new run: say so in *Tested*. Nor does a small fix, a few lines, on top of one that passed, when the tests it touches pass, run on their own (owner, 2026-12-29): list them in *Tested*; the next full run, at the latest the release's, covers it. Tests on a simulator run on the Mac, not on GitHub: it's faster, and costs nothing. Before a release, `tools/ci-local.sh --new-simulator` (02 › *Release*).
- **The router**: the owner may allow a change to the real router. Ask first, every time: a permission covers only what was asked. Don't retry in a loop when the router doesn't answer: stop and say so.
- **Check, don't assume, whether the router can be reached.** Away from home, the Mac may still be on the home network through the owner's VPN: an unfamiliar network or address says nothing. Try the router, e.g. `ibox-probe info`, before saying it's out of reach.
- **The owner's data stays out of git**: device names, MAC addresses, neighbours' Wi-Fi, public addresses and serial numbers don't go into committed docs, fixtures or pull request text. Delete temporary files that hold router data once you're done with them. Never commit the router's web page files or its translations: they're Swisscom's.
- **TestFlight**: after a merge that testers should get, upload a build with `tools/testflight.sh` (02 › *Release*).
- **Ask only what's the owner's to decide**: what the app does and says, and anything with their accounts, money or router. Decide the rest with common sense and write it down (*When something is unclear*). Explain in plain words: what changed, what the owner has to do, and why.
- **Clean up**: shut down the simulators you started, stop servers, delete your temporary files. The temporary folder can be emptied at any time, e.g. when the Mac restarts for an update, so anything that matters goes into git.

### A new machine

It must be a Mac on the owner's home network: Xcode builds the app, and the agent reads the router on the home network. Besides P0.0 in [docs/07-roadmap.md](docs/07-roadmap.md), copy or set up what git doesn't hold:

- Xcode 27.2 with the iPhone 17 simulator (iOS 27.2) for CI, and the iPhone 18 Pro and iPhone Duo simulators for the App Store's screenshots ([docs/app-store.md](docs/app-store.md)). `brew install xcodegen uv jq imagemagick gh`.
- `App/Config/Local.xcconfig` (the signing team) and `../pyinternetbox/TODO.md`, both not committed.
- An SSH key, added on GitHub as an authentication key and as a signing key, with git set to sign with it; `gh auth login`.
- The App Store Connect API key in the login keychain, for TestFlight (`tools/testflight.sh --store-key`, 02 › *Release*): on a new machine, a new key, as Apple lets you download one only once; `IB_PASSWORD` in the agent's environment.

## When something is unclear

Look for the answer in this order: this spec, the pyinternetbox source and docstrings, pyinternetbox's `docs/`. If it's still open, choose the simplest option that keeps the rules above, write it down in [docs/08-open-questions.md](docs/08-open-questions.md) › *Decided during implementation*, and carry on.
