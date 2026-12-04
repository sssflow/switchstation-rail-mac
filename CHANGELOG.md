# Changelog

All notable changes to SwitchStation Rail are listed here. Versions follow the app version shown in
Settings > About.

## 1.1.1

2026-12-04

- No changes to Rail itself; fixes in SwitchStation Workspace share this release number.

## 1.1.0

2026-12-04

- No changes to Rail itself. Rail and SwitchStation Workspace are released together and share one version number;
  this release brings new features to Workspace and its phone app.

## 1.0.5

2026-12-04

- Pop Up When Needed: for a project you choose, a session that is done or waiting for you comes to the front
  instead of a banner, once you stop typing. Gentler than Super Focus.
- Mark Still Working keeps the mark until the agent's next Stop; the new Mark Not Working undoes it.
- Mark Reviewed, Mark Still Working and Mark Not Working can also come from SwitchStation Workspace and its phone
  app, SwitchStation Remote.
- A Set up tile shows while no agent is connected yet; it opens Integrations.
- The collapsed Rail handle shows only active projects, with +N for the rest.

## 1.0.4

2026-11-30

- About: Get the Guide links the website's Guide section.
- Check for Updates always opens the download page.

## 1.0.3 (first public source release)

2026-11-30

The first version of SwitchStation Rail published as source code.

- A rail at the right edge of the main screen. Collapsed, it shows three counts (waiting for you, done,
  working). Expanded, it lists every agent session, sorted by state or grouped by project.
- Session states come from the agents' lifecycle hooks: Waiting for you (a permission request), Done (the agent
  finished its turn), Working and Idle.
- Click a session to bring its window to the front, in the app it runs in (needs the Accessibility permission).
- Notification banners and spoken alerts when a session is done or waiting for you, with editable phrases.
- Projects: sessions grouped by git repository or working folder, pinned projects, project icons.
- Supported agents: Claude Code and Codex (Full), Antigravity (Partial: working and done, no Waiting for you).
  Agents plug in through a provider adapter; see SUPPORT.md for the levels and the roadmap.
- Integrations window to install, repair and remove each agent's hooks, with a backup of each file before every
  change, and a "What Rail can see" table per agent.
- Super Focus: route your attention to one project for a while; other projects stay quiet until it ends, then a
  recap.
- The Rail hides over full-screen apps and follows the macOS light or dark appearance.
- Works with SwitchStation Workspace on the same Mac over a versioned local protocol.
- A short Welcome on first launch explains what the Rail does and why it asks for each permission, before it
  asks.
- When opened from the disk image or Downloads, the Rail offers to move itself to Applications first.
- When SwitchStation Workspace is installed, it can tell the Rail about a newer version and install it when you
  choose Update Rail. The Rail itself downloads nothing.
- No network code in the app, the hook bridge or the core. No telemetry.
