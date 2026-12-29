---
name: netzli-new-router
description: Add a Swisscom Internet-Box model that Netzli hasn't been tested on - record its answers (read only), check the file for personal data, add it as a fixture with decoder tests, fix what differs, update the table of supported routers, and open a pull request. Use with a Mac on the same network as an Internet-Box that docs/00-overview.md doesn't list as tested.
---

# A router Netzli hasn't been tested on

Every Internet-Box runs the same software, but models and firmware differ in details. Recording a model's answers
lets Netzli's tests cover it. Read `AGENTS.md` first, and set up with the `netzli-contribute` skill. Everything here
only reads from the router.

## 1. Which router

```sh
cd Packages/InternetBoxKit
swift run ibox-probe info          # its model (ProductClass, e.g. IB5-P-00) and firmware; needs no password
```

Look it up in `docs/00-overview.md` › *Supported routers*. If it's *Tested* ✅ with the same firmware, there's
nothing to add: say so. The person sets the router's password in their own terminal (`read -s IB_PASSWORD; export
IB_PASSWORD`) and starts you from there: never in the chat, never printed. If the router refuses it, stop: no second
try.

## 2. Record

In pyinternetbox's environment, in a checkout next to this one:

```sh
git clone https://github.com/oregonpillow/pyinternetbox ../pyinternetbox    # if it isn't there
cd ../pyinternetbox && uv sync
uv run python ../netzli/tools/capture_fixtures.py
```

It calls every function Netzli reads, replaces personal data, checks that none is left, and writes
`Packages/InternetBoxKit/Sources/DemoRouter/Resources/Fixtures/<model>.json`. If it finds something personal it
can't replace, it writes `<model>.local.json` at the top of the repository instead (git ignores it) and fails: say
what it found, by kind, and don't commit it. It ends with a list of text it left that may still hold a name.

## 3. Check the file

It goes into a public repository. Go through the list `capture_fixtures.py` printed, and search the file for the
person's names, their Wi-Fi's name, their street or town, e-mail addresses, and anything else that looks personal.
Show the person what you found and what you'd change; replace what's left with stand-ins like the others ("Device 7",
"Network 2"). When unsure, leave the entry out.

## 4. Test with it

- Add decoder tests in `Packages/InternetBoxKit/Tests/InternetBoxKitTests/` that read the new model's answers, as
  `RecordedAnswerTests` does for `IB4-00.json` (`DemoRouter(fixture:)` answers with a fixture file): device list,
  Wi-Fi, internet, capabilities. `InternetBox5ProTests` shows what one model answers differently.
- `swift test`. Where a decoder fails or reads a value wrong, fix the decoder (leniently: the other models must still
  pass), with what you learned in `docs/03-router-protocol.md`.
- Functions this model doesn't have answer HTTP 404: Netzli hides their features. Note them.

## 5. Update the docs

- `docs/00-overview.md` › *Supported routers*: the model's `ProductClass` and firmware. *Tested* stays 🟡 until
  someone has used Netzli on one, to read and to change settings.
- `docs/08-open-questions.md` › *Decided during implementation*: what differed, and what you changed.

## 6. The pull request

Commit, run `tools/ci-local.sh`, and open the pull request (the `netzli-contribute` skill): the model, its firmware,
what differed, and *Tested* with `tools/ci-local.sh`'s summary. Mention in it that you checked the file for personal
data; the owner reads it too before merging.

## Never

- Change the router's settings, use `--allow-writes`, or send a second wrong password. Never run `ibox-probe
  wrong-password` or `sessions`: they test the router's limits, and are for the project's owner on their own router.
- Commit a recording before reading it, or `*.local.json` at all.
