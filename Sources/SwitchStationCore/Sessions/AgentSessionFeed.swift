import Foundation
import SwitchStationKit

/// Maps what the Rail sees (hook events, its session state, liveness, Workspace columns) into AgentSession
/// registry events (ADR-054). Pure, so the mapping is unit-tested without the app.
public enum AgentSessionFeed {
    /// Providers the kit does not name travel as `other`, so an older Workspace still decodes them (ADR-077).
    public static func provider(_ p: ProviderID) -> AgentSessionProvider {
        AgentSessionProvider(rawValue: p.rawValue) ?? .other
    }

    public static func source(_ raw: String?) -> ProviderStartSource {
        raw.flatMap(ProviderStartSource.init(rawValue:)) ?? .unknown
    }

    /// A hook event. `sessionStart` starts (or re-finds) a session; everything else, SessionEnd included, is
    /// activity: in headless mode SessionEnd fires after every turn, so it never ends an AgentSession.
    public static func event(_ e: AgentEvent, projectID: UUID, terminalID: UUID?, agentPID: Int32?) -> AgentSessionEvent {
        let p = provider(e.provider)
        let at = e.timestampMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) } ?? e.timestamp
        let terminal = e.terminalID ?? terminalID
        if e.eventType == .sessionStart {
            return .providerStarted(provider: p, providerSessionID: e.sessionId, source: source(e.startSource),
                                    projectID: projectID, terminalID: terminal, agentPID: agentPID, at: at)
        }
        return .providerActivity(provider: p, providerSessionID: e.sessionId, projectID: projectID,
                                 terminalID: terminal, agentPID: agentPID, at: at)
    }

    /// The agent pid the registry may use for "same process" (rule 2) and liveness: only a process with its own
    /// controlling terminal. Codex 0.164+ runs hooks under one shared app-server daemon (no terminal), so its pid
    /// is the same for every Codex conversation and must never merge them.
    public static func trustedAgent(_ agent: AgentProcess.Info?) -> AgentProcess.Info? {
        guard let agent, agent.hasTerminal else { return nil }
        return agent
    }

    /// The packet's column hint, kept only when the provider runs hooks under the agent itself (not a shared daemon,
    /// ADR-079) and only when that column is open in Workspace. A process spawned from a column (the Codex daemon,
    /// tmux, an editor) inherits `SWITCHSTATION_TERMINAL_ID` and would otherwise pull every session it hosts into
    /// that column.
    public static func trustedTerminal(_ e: AgentEvent, openColumns: Set<UUID>) -> UUID? {
        guard !e.provider.capabilities.hooksShareDaemon, let tid = e.terminalID, openColumns.contains(tid) else { return nil }
        return tid
    }

    /// Provider session ids Workspace sends back for resume: the same alphabet `AgentResume` types.
    public static func isValidResumeID(_ s: String) -> Bool {
        s.range(of: "^[A-Za-z0-9._-]{8,128}$", options: .regularExpression) != nil
    }

    public static func attention(_ state: SessionState) -> AgentSessionRuntime.Attention {
        switch state {
        case .idle: .idle
        case .working: .working
        case .needsInput: .needsInput
        case .needsFeedback: .needsFeedback
        }
    }

    /// Project of a session: the Workspace project of its column, else the registered project holding its root,
    /// else the stable id of the root folder (as Workspace names it), else the "no project" id (all zeros).
    public static func projectID(workspaceProject: UUID?, registered: UUID?, root: String?) -> UUID {
        if let workspaceProject { return workspaceProject }
        if let registered { return registered }
        guard let root, !root.isEmpty else { return noProject }
        return SwitchStationProject.stableID(root: root)
    }

    public static let noProject = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// Mission ids are short owner-facing codes (`M-003`); anything else from IPC is refused.
    public static func isValidMissionBinding(_ b: MissionBinding) -> Bool {
        func ok(_ s: String) -> Bool { s.range(of: "^[A-Za-z0-9][A-Za-z0-9_-]{0,31}$", options: .regularExpression) != nil }
        return ok(b.missionID) && (b.taskID.map(ok) ?? true)
    }
}
