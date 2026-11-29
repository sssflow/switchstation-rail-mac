import Foundation

/// Antigravity (provider #3, ADR-077, Batch 133; owner 2026-11-28 after Gemini CLI ended personal sign-in).
/// `~/.gemini/config/hooks.json`, a named-entry config (antigravity.google/docs/hooks). Spike on Antigravity IDE
/// 2026-11-28: every hook carries `hookEventName`, `conversationId` and `cwd`; `PreInvocation` fires on each model
/// call, `Stop` after each turn (`fullyIdle`); hooks run under the shared `agy` language server (child of the
/// Antigravity app), so the app window is found from the process chain but the pid is not the conversation's.
/// Every hook must answer JSON: the bridge answers `{}` - no decision. `PreToolUse` is never installed (its reply
/// can allow a tool). No approval hook exists, so Waiting for you is not available: Partial support.
public struct AntigravityAdapter: ProviderAdapter {
    public let id = ProviderID(known: "antigravity")
    public let displayName = "Antigravity"
    public let integrationName = "Antigravity"
    public let capabilities = ProviderCapabilities(hooksShareDaemon: true, agentProcessNames: ["agy"])
    public let profile = CapabilityProfile.reliable(except: [
        .waitingForYou: (.unavailable, "Antigravity has no hook for approval requests, so its sessions don't show Waiting for you."),
        .backgroundTasks: (.unavailable, "Antigravity doesn't report background tasks, so its sessions show Done when the turn ends."),
        .workspaceColumn: (.unavailable, "Antigravity runs its agent in its own app, not in a Workspace column."),
    ])
    public let hookConfig = HookConfigSpec(relativePath: ".gemini/config/hooks.json",
                                           events: ["SessionStart", "PreInvocation", "Stop"],
                                           format: .named(toolEvents: []))
    public let hookEvents: [String: AgentEventType] = [
        "SessionStart": .sessionStart,
        "PreInvocation": .promptSubmitted,
        "Stop": .stop,
    ]
    public let sessionIDKey = "conversationId"
    public let eventNameKey = "hookEventName"
    public let hookStdout: String? = "{}"

    public init() {}
}
