---
name: netzli-troubleshoot
description: Help someone whose Netzli app (for Swisscom's Internet-Box) shows something wrong, can't find or log in to the router, or lacks a feature, when a Mac is on the same network as the router. Reads the router with ibox-probe, read only, compares its answers with what Netzli expects, and writes a GitHub issue with Netzli's report and, if needed, the router's answers.
---

# Troubleshooting Netzli with the router

You have a Mac on the same network as the person's Internet-Box (at home, or through the router's VPN). Read
`AGENTS.md` first. Everything here only reads from the router.

## 1. What happens

Ask what they see, on which screen, and what they expected. Ask for Netzli's report: in Netzli, *Settings › About ›
Report a problem*, then *Copy*. It has the router's model, firmware, Netzli's version and what went wrong lately,
nothing personal. If a screen shows something wrong, the same screen's *Add the router's answers* makes a file of
the router's answers that's safe to post.

## 2. Reach the router

```sh
cd Packages/InternetBoxKit
swift run ibox-probe info          # model, firmware; needs no password
swift run ibox-probe discover      # if info doesn't answer: where Netzli looks for the router
```

`IB_HOSTNAME` sets the address, if it isn't `https://internetbox.swisscom.ch`. If nothing answers, the Mac isn't on
the router's network: say so, and stop.

## 3. The password

The other commands need the router's password in `IB_PASSWORD`. **The person sets it in their own terminal**, e.g.
`read -s IB_PASSWORD; export IB_PASSWORD`, and starts you from there; never ask them to type it into the chat, and
never print, log or save it. If the router refuses it, **stop**: don't try again, as the router blocks logins after a
few wrong passwords. Ask the person to check it in a browser at the router's address first.

## 4. Read

```sh
swift run ibox-probe capabilities                    # what Netzli finds the router can do
swift run ibox-probe functions                       # the functions, with their arguments
swift run ibox-probe call wifi.summary               # one function's answer, secrets hidden
```

`docs/05-feature-catalog.md` says which functions are behind each screen. Never use `--allow-writes`: it changes the
router. `call`'s output hides passwords and keys, but not names or addresses: don't paste it anywhere public.

## 5. Compare

Find where the answer and Netzli disagree: the decoders in `Packages/InternetBoxKit/Sources/InternetBoxKit/Models`,
what `docs/03-router-protocol.md` and `docs/04-live-metrics.md` say, and the demo's answers in
`Packages/InternetBoxKit/Sources/DemoRouter/Resources/Fixtures/IB4-00.json`. A missing field, another type, an error
number, or a function this model doesn't have (HTTP 404) are the usual causes. If it's clear, a failing test with
the recorded answer (`ibox-probe call <function> --record answer.json` replaces personal data; read the file first)
makes the issue easy to fix, and can become a pull request (the `netzli-contribute` skill).

## 6. The issue

Draft the "Something doesn't work" issue for the person to post: what happens, what was expected, how to see it,
Netzli's report, and what you found: the function, the field, and how its answer differs, with values replaced
by their kind ("a MAC address", "the device's name"). For a router Netzli hasn't been tested on, use the form "Netzli
on a router we haven't tested" instead.

If the answers are needed, `swift run ibox-probe record router.json` writes the same safe file as the app: names,
addresses and keys replaced, the household's settings only as their shape. **Read it with the person before they
attach it.** Delete the recordings you made once the issue is posted.

## Never

- Change the router's settings, or send a second wrong password. Never run `ibox-probe wrong-password` or `sessions`:
  they test the router's limits, and are for the project's owner on their own router.
- Post or commit anything personal: passwords, Wi-Fi and device names, MAC and IP addresses, serial numbers, settings.
- Post the issue yourself without the person reading it first.
