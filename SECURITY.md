# Security

## Reporting a vulnerability

Please report security problems privately by email to **switchstation@sssflow.com** with the subject
"Rail security". Do not open a public issue for them.

Please include the Rail version (Settings > About), your macOS version, what you found and the steps to
reproduce it. Leave out real prompts, transcripts and other private data; a made-up example is enough.

You will get a reply within a few working days. We will tell you what we plan to do, fix confirmed problems in a
new release, and credit you in the release notes unless you prefer not to be named.

Security fixes go into the latest release only.

## Scope

This repository: the Rail app, the hook bridge and the core. In particular:

- **The hook bridge** (`Sources/SwitchStationHook`). Claude Code, Codex and Antigravity run it on their lifecycle
  events with JSON on standard input. It must treat that input as untrusted: events over 16 MB are ignored, only a few fields
  are kept (see [PRIVACY.md](PRIVACY.md)), nothing from the payload is executed, and it always exits with status
  0. It prints nothing, except the empty JSON reply `{}` Antigravity requires, which carries no decision; the
  Antigravity PreToolUse hook, whose reply can allow a tool, is never installed.
- **The local sockets.** `runtime.sock` (hook bridge to Rail) and `ipc/core.sock` / `ipc/terminal.sock`
  (Rail and SwitchStation Workspace) live in `~/Library/Application Support/SwitchStation/` (development builds:
  `SwitchStationDev/`). The Rail sets that folder to 0700 and the sockets to 0600, so only your user can reach
  them. Every packet is checked for size, version and known values; a bad packet is dropped. A lock file makes
  sure only one Rail serves a socket.
- **Config editing.** When you click Install, Repair or Uninstall Integration, the Rail edits
  `~/.claude/settings.json`, `~/.codex/hooks.json` or `~/.gemini/config/hooks.json`: it saves a backup next to the file first, writes the new
  file atomically, keeps its permissions, edits the real file behind a symlink, leaves a file that is not valid
  JSON alone, and changes only its own entries. `~/.codex/config.toml` is only read.

Not in scope:

- Other processes running as your own macOS user. They can already read and change your files, so the Rail
  cannot defend against them. (One exception we do care about: a debug build listens for a local notification
  that asks it to save a screenshot of the Rail; it only writes `.png` files and never follows a symlink. Release
  builds do not have it.)
- SwitchStation Workspace and SSS Flow's websites. They are separate products, but you can report problems with
  them to the same address.
- Claude Code, Codex and Antigravity themselves. Please report those to Anthropic, OpenAI or Google.
