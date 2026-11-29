# Privacy

SwitchStation Rail runs only on your Mac.

**The Rail never connects to the internet.** The app, the hook bridge and the core contain no network code, and
the export that produces this repository fails if network APIs appear in them. There is no telemetry, no
analytics, no crash reporting and no automatic update check. Links in the app (website, download page, privacy
page, Check for Updates, Report an Issue, GitHub) open in your browser only when you click them.

This page describes what the code in this repository does. If you find a difference, please report it (see
[SECURITY.md](SECURITY.md)).

## What the hook bridge reads

Claude Code and Codex run the hook bridge, `SwitchStationHook`, on six events: SessionStart, UserPromptSubmit,
Stop, SessionEnd, PermissionRequest and PostToolUse. Antigravity runs it on three: SessionStart, PreInvocation and
Stop. Each event arrives as JSON on standard input. An event larger than 16 MB is ignored. The hook parses the
JSON and keeps only:

- `session_id`, `cwd` (the working folder) and `hook_event_name` (for Antigravity: `conversationId`, `cwd` and
  `hookEventName`);
- on SessionStart: `source`, only when it is `startup`, `resume`, `clear` or `compact`;
- on Stop: how many entries of `background_tasks` have the status `running` (a number from 0 to 99);
- on PermissionRequest and PostToolUse: a one-way 16-digit hash of `tool_name` and `agent_id`, used only to match
  a permission request with the tool call that answers it. The names themselves are not kept.

It adds three things from its own environment:

- `CLAUDE_PROJECT_DIR` (Claude Code only): the folder the agent was started in;
- `SWITCHSTATION_TERMINAL_ID`, only when it is a UUID (SwitchStation Workspace sets it in its terminals);
- the process IDs of its parent processes, numbers only, so the Rail can tell which app hosts the session.

Everything else in the event, including the prompt, the agent's reply, the transcript path, tool input and tool
output, is dropped when the hook exits. The hook writes no file. It sends one packet of at most 8 KB to the Rail's
local socket and always exits with status 0. It prints nothing, except the empty JSON reply `{}` that
Antigravity requires from every hook.

## What the Rail reads

- Packets from the hook bridge. Each one is checked (size, version, known event names, field lengths); a bad
  packet is dropped.
- With the Accessibility permission: window titles, positions and app names, to find and raise the window of a
  session, and to move windows beside the Rail when you ask it to. This stays in memory and is not saved.
- From the window server: the owner, layer and bounds of on-screen windows, never their titles, to hide the Rail
  over full-screen apps.
- The process list: process ID, parent process ID and the short executable name (for example `codex`), to know
  which agents are still running. Never arguments or environment.
- `~/.claude/settings.json`, `~/.codex/hooks.json` and `~/.gemini/config/hooks.json` (Antigravity), to show
  whether the integration is installed.
- `~/.codex/config.toml`, read only, to show whether Codex has approved the hooks.
- In the folder of a session or project: whether a folder contains `.git` (to find the project root); a logo
  file at a few fixed paths such as `favicon.png` or `public/logo.svg` (at most 1 MB each, no recursive scan);
  and, for projects that use SwitchStation Harness, `.harness/harness.json` and the session files it points to,
  to show the session phase.
- An image file you choose as a project icon.
- In a stable build, only while its own data folder does not exist yet: the data folder and preferences of the
  app's earlier names (Attention Rail, Sidepulse), if they exist, so your projects and settings carry over. They
  are copied; the old copy is left where it was.

## What the Rail writes

Everything stays in your user account.

- `~/Library/Application Support/SwitchStation/` (a development build uses `SwitchStationDev/` instead). The Rail
  sets this folder so only your user can open it.
  - `projects.json`: the projects you pin or add: name, folder path, icon and color choices, and their settings.
  - `icons/`: copies of the images you picked as project icons.
  - `agent-sessions.json`: agent sessions: a SwitchStation id, the provider (Claude Code, Codex or Antigravity), the provider's
    session id, the project id, the Workspace terminal id, start, last-seen and end times, and a Mission id when
    Workspace links one. No folder paths and no text from the agents.
  - Local sockets: `runtime.sock` (hook bridge to Rail), `ipc/core.sock` (the Rail's) and `ipc/terminal.sock`
    (Workspace's), with `.lock` files next to them. Sockets can only be used by your user.
- `~/Library/Logs/SwitchStation/switchstation.log` (development: `~/Library/Logs/SwitchStationDev/`). It is
  rotated at launch when it passes 1 MB, keeping one older file. It records app events: launch, socket state,
  each hook event's provider and type with a short tag that cannot be turned back into the session id, window
  switch results with the name of the app that hosts the session (for example Terminal or Cursor), integration
  results, and error codes. In a release build the working folder is written as `<redacted>`; a debug build
  writes the folder path. Prompts, replies and file contents are never logged.
- Preferences (macOS user defaults; a development build uses its own set): the Rail's position and display
  options, notification and voice switches, pinned project folders and icon choices.
- A temporary image of a project icon in the system's temporary folder (`SwitchStation-banner`), attached to a
  notification banner.
- Only when you click **Install**, **Repair** or **Uninstall Integration**: `~/.claude/settings.json`,
  `~/.codex/hooks.json` or `~/.gemini/config/hooks.json`. Before each change, a copy of the file is saved next to it as
  `<file>.switchstation.backup.<date-time>`. Only SwitchStation's own entries are added or removed.

Notification banners and spoken alerts go through macOS Notification Center and the system voice, on your Mac.

## What the Rail shares

Nothing leaves your Mac.

If SwitchStation Workspace runs on the same Mac, the two apps exchange messages over the local sockets above:
the project list (names, folders, settings), session status (for example working or waiting for you), and
requests to focus, open or stop a project. SwitchStation Workspace is a separate app with its own privacy policy.
