# Contributing to Netzli

Thanks for helping! Netzli is a small project, looked after by one person in their spare time, so a few things make a
contribution easy to take.

## What's welcome

- **Fixes**: something that doesn't work, or shows something wrong. For a problem, an issue first is fine: in Netzli,
  *Settings › About › Report a problem* fills it in.
- **Routers**: Netzli is made for every Internet-Box, but hasn't been tried on each ([Supported
  routers](https://oregonpillow.github.io/netzli/00-overview/#supported-routers)). Telling us how it goes on yours
  helps everyone with the same router, even if everything works: *Report a problem › Report how it goes* in the app.
  With a Mac at home, you can add your router's answers as test data (the `netzli-new-router` skill, below).
- **Translations**: Netzli is in English, German, French and Italian. A better word is an issue (*Translation issue*) or
  a pull request to `App/Resources/Localizable.xcstrings`.
- **New features**: an [idea](https://github.com/oregonpillow/netzli/issues/new?template=idea.yml) first, please,
  before any code. Netzli leaves some of the router's features out on purpose, each for a reason ([05 · Feature
  catalog](https://oregonpillow.github.io/netzli/05-feature-catalog/)), and the app stays simple for people who aren't
  into networks.

Security problems: privately, as [SECURITY.md](SECURITY.md) says, not in an issue.

## How

1. Fork the repository and clone it, on a Mac with the Xcode CI uses (27.2, in `.github/workflows/ci.yml`; older
   ones are at developer.apple.com/download/all), its iPhone 17 simulator with iOS 27.2, and Homebrew.
2. `tools/setup.sh` checks your tools and generates the Xcode project; it says what to install if something's missing.
   With your signing team, `tools/setup.sh ABCDE12345`, Netzli runs on your iPhone too, under a bundle ID of yours.
3. Run the *Netzli* scheme on a simulator and tap *Try the demo*: everything works there without a router.
4. Make your change, with tests: `(cd Packages/InternetBoxKit && swift test)` and the app's tests in Xcode
   (⌘U). New text goes into the string catalogs, in all four languages.
5. `tools/ci-local.sh` runs all of CI's checks on a clean copy of your commit (about 30 minutes, with the Xcode and
   simulator above, uv and jq, and a network to fetch pyinternetbox). Put its summary in the pull request, which asks
   what changed, why, and how you tested it.

[Development](https://oregonpillow.github.io/netzli/development/) says more: the specification Netzli is built
from, how to test with your own router, and the tools.

## The rules

They're in [AGENTS.md](AGENTS.md), for people and AI agents alike. The ones that matter most:

- **Your router: read, don't change.** Tests and tools only read from a real router, unless you set
  `IB_E2E_WRITES=1` yourself. Never more than one wrong password: the router blocks logins after a few.
- **Nothing personal**: no passwords, Wi-Fi names, device names, MAC or IP addresses, serial numbers or settings in
  code, test data, issues or pull requests. `ibox-probe record` and the app's *Add the router's answers* replace them
  for you; read the file before you post it anyway.
- **Port from [pyinternetbox](https://github.com/oregonpillow/pyinternetbox)**, which talks to the router: the
  same requests, in the same order. A request it doesn't send goes into pyinternetbox first: open an issue or a pull
  request there, and the Netzli change waits for it.
- **No third-party dependencies, no servers, no analytics.** Apple's frameworks cover what's needed.
- **Stock iOS**: system components and colours. **Demo mode** works everywhere. **Advanced** features stay hidden
  unless Advanced mode is on.
- **The docs are the specification**: if your change makes them wrong, fix them in the same pull request.

## With an AI agent

The repository has skills for agents in `.agents/skills/` (also in `.claude/skills/` and `.github/skills/`), which
OpenCode, Claude Code, Codex, Copilot and others find by themselves:

- `netzli-contribute`: from `tools/setup.sh` to a pull request.
- `netzli-troubleshoot`: a problem with Netzli, and a Mac on the router's network: read the router, compare its
  answers with what Netzli expects, and write the issue.
- `netzli-new-router`: record a router Netzli hasn't been tested on, and add it as test data.

Ask your agent, e.g. *"Use the netzli-new-router skill with my Internet-Box."* It reads AGENTS.md first.

## Licence

By contributing, you agree that your contribution is under the project's [MIT licence](LICENSE).
