import Foundation

/// Gemini CLI (provider #3, ADR-077, Batch 133): `~/.gemini/settings.json`, same grouped hook shape as Claude Code.
/// Hook names and payload from the Gemini CLI hooks reference (geminicli.com/docs/hooks/reference, 2026-11-28):
/// BeforeAgent / AfterAgent bracket a turn, Notification (`ToolPermission`) asks for the user, AfterTool ends it.
/// Hooks run under the agent's own process; `GEMINI_PROJECT_DIR` is the launch directory.
///
/// Not in `ProviderRegistry.all` yet: a provider is listed only once a real Gemini CLI run confirmed the events,
/// the silent hook output and the host binding (ADR-078 "nothing is shown as supported before it works").
public struct GeminiAdapter: ProviderAdapter {
    public let id = ProviderID(known: "gemini")
    public let displayName = "Gemini"
    public let integrationName = "Gemini CLI"
    public let capabilities = ProviderCapabilities(hooksShareDaemon: false, agentProcessNames: ["gemini", "node"])
    public let profile = CapabilityProfile.reliable(except: [
        .backgroundTasks: (.unavailable, "Gemini CLI doesn't report background tasks, so its sessions show Done when the turn ends."),
    ])
    public let hookConfig = HookConfigSpec(relativePath: ".gemini/settings.json",
                                           events: ["SessionStart", "BeforeAgent", "AfterAgent", "SessionEnd",
                                                    "Notification", "AfterTool"])
    public let hookEvents: [String: AgentEventType] = [
        "SessionStart": .sessionStart,
        "BeforeAgent": .promptSubmitted,
        "AfterAgent": .stop,
        "SessionEnd": .sessionEnd,
        "Notification": .inputRequested,
        "AfterTool": .toolCompleted,
    ]
    public let projectDirEnvironmentKey: String? = "GEMINI_PROJECT_DIR"

    public init() {}
}
