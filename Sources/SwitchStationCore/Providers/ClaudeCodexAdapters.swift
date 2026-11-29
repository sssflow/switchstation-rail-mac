import Foundation

/// Claude Code: `~/.claude/settings.json` (Tech Spec §15). Hooks run under the agent's own process, so the hook's
/// process chain finds the terminal and the Workspace column.
public struct ClaudeAdapter: ProviderAdapter {
    public let id = ProviderID.claude
    public let displayName = "Claude"
    public let integrationName = "Claude Code"
    public let capabilities = ProviderCapabilities(hooksShareDaemon: false, agentProcessNames: ["claude"])
    public let profile = CapabilityProfile.reliable()
    public let hookConfig = HookConfigSpec(relativePath: ".claude/settings.json", events: HookConfigEditor.events)
    public let hookEvents = AgentEventType.lifecycleHookEvents
    /// Launch directory, so a `cd` mid-session does not move the project scope (ADR-007).
    public let projectDirEnvironmentKey: String? = "CLAUDE_PROJECT_DIR"

    public init() {}
}

/// Codex: `~/.codex/hooks.json` (Tech Spec §16), same hook names and config shape as Claude Code. Codex 0.164+
/// runs hooks under a shared `codex app-server` daemon (ADR-020 Am. 1), and runs a hook only after the user
/// trusts it with `/hooks` (T-STB-06).
public struct CodexAdapter: ProviderAdapter {
    public let id = ProviderID.codex
    public let displayName = "Codex"
    public let integrationName = "Codex"
    public let capabilities = ProviderCapabilities(hooksShareDaemon: true, agentProcessNames: ["codex"])
    public let profile = CapabilityProfile.reliable(except: [
        .backgroundTasks: (.unavailable, "Codex doesn't report background tasks, so its sessions show Done when the turn ends."),
        .workspaceColumn: (.partial, "Codex runs its hooks in a shared background process. Rail finds its Workspace column by the codex process, and leaves the session unbound when two columns of one project run Codex."),
    ])
    public let hookConfig = HookConfigSpec(relativePath: ".codex/hooks.json", events: HookConfigEditor.events)
    public let hookEvents = AgentEventType.lifecycleHookEvents
    public let hookApprovalStep: String? = "Run codex, type /hooks and approve"

    public init() {}

    /// Trust entries live in `config.toml` beside `hooks.json`; neither file is written here.
    public func unapprovedHookCount(hooksURL: URL, hooksRoot: [String: Any], channel: SwitchStationChannel) -> Int {
        let config = (try? String(contentsOf: hooksURL.deletingLastPathComponent().appendingPathComponent("config.toml"),
                                  encoding: .utf8)) ?? ""
        return CodexHookTrust.untrustedCount(hooksPath: hooksURL.path, hooksRoot: hooksRoot, configToml: config,
                                             channel: channel)
    }
}
