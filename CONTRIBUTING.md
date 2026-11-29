# Contributing

Thank you for helping. This repository works a little differently from most, so please read this first.

Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## How this repository is made

SwitchStation Rail is developed in a private SSS Flow repository that it shares with other SwitchStation apps.
This public repository is **generated** from it by an exporter that copies an allowlist of files and checks them
(no secrets, no network code, no private paths) before anything is published. `OSS_SOURCE.json` records the
source commits each export came from, and `OSS_FILE_MANIFEST.json` lists every file with its hash.

The history here is its own. It does not contain the private commits.

## Issues

Bug reports and ideas are welcome as GitHub issues; the issue forms ask for what we need. Please include your
macOS version, the Rail version (Settings > About), whether you use Claude Code, Codex or both, and the app the
agent runs in. Do not paste prompts, transcripts or anything private. For security issues, see
[SECURITY.md](SECURITY.md) instead.

## Pull requests

1. Open a pull request here as usual. Keep it small and focused, and add or update tests.
2. A maintainer reviews it here, in public.
3. When it is accepted, the maintainer ports the change into the private source by hand, keeping your
   authorship, and the next export brings it back here.
4. The pull request is then closed with a link to the export or release that contains it, and you are credited
   by name or handle, with the pull request number, in that release's notes.

A pull request is never overwritten or dropped silently. If a change cannot be taken as it is, or only in part,
the maintainer says why in the pull request.

Because of the port-back step, a merged change can take a little longer to appear here than in other projects.

## Sign your commits (DCO)

Every commit in a pull request needs a `Signed-off-by` line, which `git commit -s` adds:

```
Signed-off-by: Your Name <you@example.com>
```

With it you certify the [Developer Certificate of Origin 1.1](https://developercertificate.org): that you wrote
the change, or otherwise have the right to submit it under the project's license. We use the DCO instead of a
contributor license agreement: there is nothing to sign up front, your contribution stays yours and is licensed
under the Apache License 2.0 like the rest of the code, and the sign-off gives the clear record of origin we need
when a change is ported into the private source.

## Ground rules

- **No network.** The Rail, the hook bridge and the core never connect to the internet. Changes that add network
  code will not be accepted, and the exporter would refuse them anyway.
- **The hook bridge stays harmless.** It always exits with status 0, prints nothing (Claude Code and Codex can
  feed hook output to the model) except the empty JSON reply `{}` an agent requires (Antigravity), which never
  makes a decision, never executes anything from the payload and never relaunches the app.
- **No private data.** No prompt, reply, transcript or file content is stored, logged or sent. Logs use the
  short session tag, not ids or paths, in release builds.
- **Never touch your real config in tests.** Tests use temporary folders as the home directory. A debug build
  of the app reads `AR_INTEGRATION_HOME` (an absolute path) and installs hooks there instead of in your home.
- **Changes to the UI** start from the design, so for a visible change please open an issue first and describe
  what you have in mind.
- Write comments and messages in plain English. Do not use the em dash; a spaced hyphen ( - ) is fine.

Some comments in the code mention internal ids, such as `ADR-nnn`, `Batch nnn`, `U04` or short design frame ids. They point to SSS
Flow's private design notes. You do not need them, and your changes do not need to add them.

## Development setup

You need macOS 14 or later and Swift 6.0 or later: Xcode, or only the Command Line Tools
(`xcode-select --install`). There are no third-party package dependencies, so there is nothing else to install.

```bash
git clone https://github.com/sssflow/switchstation-rail-mac.git
cd switchstation-rail-mac
swift build                    # development build (data in ~/Library/Application Support/SwitchStationDev)
swift run SwitchStationRail    # run the development Rail; it never touches an installed Rail
scripts/send-test-event.sh claude Stop my-session "$PWD"   # fake hook event into the running Rail
scripts/bundle.sh              # stable app bundle in dist/
```

The development build installs its own hook entries (marked `--channel dev`) from its Integrations window. Remove
them there with Uninstall Integration when you are done. `send-test-event.sh` sends to the development Rail by
default; set `RAIL_TEST_CHANNEL=stable` to send to an installed Rail through the hook in `dist/`.

## Tests

```bash
swift test
```

The suites use [Swift Testing](https://github.com/swiftlang/swift-testing) (`import Testing`), not XCTest, so
they also run with only the Command Line Tools. Most logic lives in `SwitchStationCore` and the kit, without
AppKit, so it can be tested without a window server. Please add a test with every fix or feature: session state
rules, hook packet parsing and the config editing code in particular are covered closely.

## License

By contributing, you agree that your contributions are licensed under the [Apache License 2.0](LICENSE). The
SwitchStation name and icons are not part of that license: see [TRADEMARKS.md](TRADEMARKS.md).
