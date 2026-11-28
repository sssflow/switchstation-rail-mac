# SwitchStation Rail

**Keep your terminal. Keep your IDE. Stop babysitting your agents.**

SwitchStation Rail is a small menu bar app for macOS, by SSS Flow. A thin rail at the edge of your screen shows
which Claude Code and Codex sessions are working and which one needs you. Click a session and the Rail brings
its window to the front, in the app it runs in: a terminal app, VS Code, Cursor or another editor.

The Rail is not an IDE or a terminal. It watches the agents where you already run them.

- Free, with every feature and no session or project limit.
- Never connects to the internet. There is no network code in the app, the hook bridge or the core (see
  [PRIVACY.md](PRIVACY.md)).
- Never stores or sends your prompts, the agents' replies or your transcripts.
- Works on its own. SwitchStation Workspace, a separate app, can use it too (see below).

## Screenshots

[[TBD: screenshots before publishing]]

1. The rail collapsed at the screen edge: one session working, one waiting for you.
2. The rail expanded: sessions grouped by project.
3. A notification banner for a session that needs you.
4. The Integrations window with Claude Code and Codex installed.
5. Settings > About with the build origin row.

## Requirements

- macOS 14 (Sonoma) or later.
- Claude Code and/or the Codex CLI. The Rail learns about sessions through their lifecycle hooks.
- To build from source: Swift 6.0 or later (Xcode, or the Command Line Tools: `xcode-select --install`).

## Install

Official builds: [[TBD: download link and signing / notarization wording, once the first signed release exists]].

Or build it yourself, below.

## Build from source

```bash
git clone https://github.com/sssflow/switchstation-rail-mac.git
cd switchstation-rail-mac
swift build
swift test
scripts/bundle.sh             # makes dist/SwitchStation Rail.app (release build)
scripts/install.sh            # copies it to /Applications and opens it
```

`scripts/install.sh --dest ~/Applications` installs into another folder, and `--no-open` skips opening the app.
An older copy at the destination is moved to the Trash, never deleted.

**Signing.** `scripts/bundle.sh` signs with the identity in `RAIL_SIGN_IDENTITY` if you set it (a self-signed
code-signing certificate in your keychain is enough). Without one, the app is ad-hoc signed and macOS asks for
Accessibility permission again after every rebuild.

**Development builds.** `swift build` and `swift run` make a development build. It keeps its own data folder
(`~/Library/Application Support/SwitchStationDev`), its own sockets, preferences and log, and its own hook
entries (marked `--channel dev`), so it never touches an installed Rail. Settings > About says
"Development build". `scripts/bundle.sh` makes the stable build that you install.

**Try it without an agent.** With a Rail running, `scripts/send-test-event.sh claude UserPromptSubmit` sends a
fake hook event through the real hook bridge.

## Permissions

- **Accessibility** (System Settings > Privacy & Security > Accessibility): needed to bring the exact window of a
  session to the front. Without it, clicking a session opens its app only.
- **Notifications** (optional): for banners when a session needs you or finishes.

## Hooks: install, repair, remove

Open the Rail's menu bar icon > **Integrations…**. There is one row for Claude Code and one for Codex.

- **Install** adds one entry per event to `~/.claude/settings.json` (Claude Code) or `~/.codex/hooks.json`
  (Codex), for six events: SessionStart, UserPromptSubmit, Stop, SessionEnd, PermissionRequest and PostToolUse.
  Each entry runs the hook bridge inside the app: `'<app>/Contents/MacOS/SwitchStationHook' --provider claude`.
- **Repair** appears when the entries are incomplete or point at an app that moved. It replaces them.
- **Uninstall Integration** (in the row's "…" menu) removes them.

What these actions do and do not do:

- Before every change, a copy of the file is saved next to it as `<file>.switchstation.backup.<date-time>`.
  **Reveal Last Backup** shows it in Finder.
- Only SwitchStation's own entries are added or removed. Your other settings and other hooks are kept. A
  development build only touches its own `--channel dev` entries, and an installed build only its own.
- A file that is not valid JSON is never changed; the Rail tells you instead.
- The file is written atomically. If it is a symlink (for example into a dotfiles folder), the file it points
  to is edited and the link stays. The file is saved as formatted JSON with sorted keys, so its layout can change.
- Codex asks you to trust new hooks: run `codex`, type `/hooks` and approve the SwitchStation hooks. The Rail
  reads `~/.codex/config.toml` (read only) to tell you whether that is still needed.

The hook bridge always exits with status 0 and prints nothing, so it never blocks or changes an agent, even when
the Rail is not running.

## SwitchStation Workspace

SwitchStation Workspace is a separate, commercial app by SSS Flow: a workspace for projects, terminals and
prompts. It is not part of this repository and you do not need it to use the Rail.

When both run on the same Mac, they talk over local sockets: Workspace shows the Rail's session status and
project list, and the Rail can bring a Workspace terminal to the front. A Rail built from this repository works
with the official Workspace the same way an official Rail does: the two apps agree on a local protocol version
when they connect, and if they cannot, the Rail shows "Update needed" instead of failing quietly. Licenses and
purchases live only in Workspace; the Rail has no paid features to unlock.

## Privacy, in short

Nothing leaves your Mac. The hook bridge keeps the session id, the working folder and the event name from each
hook event, plus a few counts and a one-way hash, and drops the rest (prompt, response, transcript, tool input
and output) without storing it. The Rail keeps a project list, a list of agent sessions and a log on your Mac.
Every detail, with the files involved: [PRIVACY.md](PRIVACY.md).

## Repository layout

| Path | What |
|---|---|
| `Sources/SwitchStationRail` | the app (AppKit + SwiftUI) |
| `Sources/SwitchStationCore` | logic without UI: session state, hook packets, local sockets, hook integration |
| `Sources/SwitchStationHook` | the hook bridge that Claude Code and Codex run |
| `Sources/SwitchStationKit`, `Sources/SwitchStationKitUI` | the part of the shared SwitchStation kit the Rail uses: project model, local protocol, session registry |
| `Tests/` | Swift Testing suites |
| `scripts/` | `bundle.sh`, `install.sh`, `send-test-event.sh` and its fake payloads |
| `OSS_SOURCE.json`, `OSS_FILE_MANIFEST.json` | where this tree was generated from, and a hash of every file |

There are no third-party package dependencies.

## Contributing and security

- How changes get in: [CONTRIBUTING.md](CONTRIBUTING.md). This repository is generated from SSS Flow's
  source, so accepted pull requests are ported back and come out in the next export.
- Security issues: please report privately, see [SECURITY.md](SECURITY.md).

## License and trademarks

The source code is licensed under the [Apache License 2.0](LICENSE) (see also [NOTICE](NOTICE)).

The names "SwitchStation" and "SwitchStation Rail" and the app icons are trademarks of SSS Flow and are not
covered by that license. You can build and run the code as it is. If you distribute your own build, give it
your own name and icons. Details: [TRADEMARKS.md](TRADEMARKS.md).
