# Supported agents

SwitchStation Rail is designed to support any AI agent that can expose lifecycle, event, notification or process
signals. Today it works with **Claude Code**, **Codex** and **Antigravity**. Other agents are on the roadmap below; they are not
supported yet.

Rail shows the same levels in its Integrations window (menu bar > Integrations…, then "What Rail can see").

## Support levels

- **Full** - Rail sees when the agent is working, done or waiting for you, and brings you back to the session.
- **Partial** - Rail sees when the agent is working and done; some signals are missing.
- **Basic** - Rail only sees whether the agent is running.
- **Planned** - not supported yet; on the public roadmap.

A level is only shown as supported when it is covered by tests. Nothing is listed as Full before it works.

## What Rail can see

| | Claude Code | Codex | Antigravity |
|---|---|---|---|
| Support level | **Full** | **Full** | **Partial** |
| Working | ✓ | ✓ | ✓ |
| Done | ✓ | ✓ | ✓ |
| Waiting for you | ✓ | ✓ | - |
| Background tasks | ✓ | - | - |
| Back to the session's window | ✓ | ✓ | ✓ |
| Back to the Workspace column | ✓ | Partial | - |

- Codex doesn't report background tasks, so its sessions show Done when the turn ends.
- Codex runs its hooks in a shared background process. Rail finds its Workspace column by the codex process, and leaves the session unbound when two columns of one project run Codex.
- Antigravity has no hook for approval requests, so its sessions don't show Waiting for you.
- Antigravity doesn't report background tasks, so its sessions show Done when the turn ends.
- Antigravity runs its agent in its own app, not in a Workspace column.

"Back to the Workspace column" applies to agents run inside SwitchStation Workspace. In any other terminal or
editor, Rail brings you back to the window the session runs in.

## Planned

| Agent | Status |
|---|---|
| Cursor | planned |
| Gemini CLI | later (Google ended personal sign-in for Gemini CLI; for API-key users) |
| OpenCode, GitHub Copilot CLI | later |
| Aider and other CLI agents | later, through a notification or process bridge |

New agents are chosen by how many people ask for them and by how good their signals are: whether Rail can tell a
session apart, see its project, know when it is working, done or waiting, and bring you back to it. Popularity alone
does not decide. To ask for an agent, open a feature request and say which agent and how you run it.

## Getting help

- Bugs and questions: open an issue (the forms ask for what we need). Please include your macOS version, the Rail
  version (Settings > About) and the agent you use. Do not paste prompts, transcripts or anything private.
- Security issues: see [SECURITY.md](SECURITY.md), not a public issue.
