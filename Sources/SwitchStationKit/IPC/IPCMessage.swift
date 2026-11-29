import CoreGraphics
import Foundation

/// Core ⇄ Terminal protocol (T-SPK-02 → T-IPC-01). Messages carry IDs, states and project roots only - 
/// never terminal output, file contents or prompts (ADR-019 §5).
public enum IPCProtocol {
    public static let version = 1
    /// One message per connection; anything larger is rejected.
    public static let maxMessageBytes = 64 * 1024
}

/// State of one terminal column as the Terminal app sees it.
public enum TerminalRunState: String, Codable, Sendable {
    /// Shell waiting at a prompt (OSC 133 when available).
    case idle
    /// A command is running.
    case running
    /// An agent session in this terminal is working.
    case agentWorking
    /// An agent session in this terminal needs the user.
    case agentNeedsAttention
    case exited

    public var projectState: ProjectRuntimeState {
        switch self {
        case .agentNeedsAttention: .needsAttention
        case .agentWorking, .running: .working
        case .idle, .exited: .idle
        }
    }
}

public struct TerminalSnapshot: Codable, Hashable, Sendable {
    public let id: UUID
    /// Role name chosen by the user ("Claude", "Dev Server"…). User-typed label, not terminal output.
    public var name: String
    public var state: TerminalRunState
    /// Agent session bound to this terminal, if any (Project → Workspace → Terminal → Agent Session).
    public var agentSessionID: String?
    /// The column's shell process. Core binds an agent session whose hook ancestry contains it (ADR-020).
    public var shellPID: Int32?
    /// The Mission this column's agent coordinates, if any (T-MIS-23). Absent from an older Workspace.
    public var mission: MissionBadge?

    public init(id: UUID, name: String, state: TerminalRunState, agentSessionID: String? = nil, shellPID: Int32? = nil,
                mission: MissionBadge? = nil) {
        self.id = id
        self.name = name
        self.state = state
        self.agentSessionID = agentSessionID
        self.shellPID = shellPID
        self.mission = mission
    }
}

/// A Mission on its agent's Rail row (T-MIS-23, U02 R-MSN-14): the id and what it needs, never the title or a path.
public struct MissionBadge: Codable, Hashable, Sendable {
    public enum Need: String, Codable, Sendable {
        case decision, acceptance, paused, stopped, accepted, running

        /// A need this build does not know reads as `decision`: it still asks for the owner.
        public init(from decoder: Decoder) throws {
            self = Need(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .decision
        }
    }

    public let mission: String
    public let need: Need
    public let verified: Int
    public let total: Int

    public init(mission: String, need: Need, verified: Int = 0, total: Int = 0) {
        self.mission = mission
        self.need = need
        self.verified = verified
        self.total = total
    }

    /// The owner has to act: the row reads as "Waiting for you".
    public var needsOwner: Bool { need == .decision || need == .acceptance }

    /// "Mission M-003 · needs your decision".
    public var text: String {
        let what: String = switch need {
        case .decision: "needs your decision"
        case .acceptance: "ready for your acceptance"
        case .paused: "paused"
        case .stopped: "stopped"
        case .accepted: "accepted"
        case .running: total > 0 ? "running · \(verified) / \(total)" : "running"
        }
        return "Mission \(mission) · \(what)"
    }
}

/// Where an agent session runs: one column of one project window (ADR-020).
public struct TerminalRef: Codable, Hashable, Sendable {
    public let projectID: UUID
    public let terminalID: UUID

    public init(projectID: UUID, terminalID: UUID) {
        self.projectID = projectID
        self.terminalID = terminalID
    }

    /// The column whose shell is the nearest ancestor of the hook (`ancestry` nearest first). Nested shells
    /// inside a column still resolve to that column; tmux / ssh break the chain and resolve to nil.
    public static func resolve(ancestry: [Int32], in workspaces: [WorkspaceSnapshot]) -> TerminalRef? {
        var byPID: [Int32: TerminalRef] = [:]
        for workspace in workspaces {
            for terminal in workspace.terminals where terminal.state != .exited {
                if let pid = terminal.shellPID, pid > 1 {
                    byPID[pid] = TerminalRef(projectID: workspace.projectID, terminalID: terminal.id)
                }
            }
        }
        return ancestry.lazy.compactMap { byPID[$0] }.first
    }

    /// Sessions that ran in a column and no longer do: the window closed, the column was closed, its shell
    /// exited or Workspace quit. Workspace ends a column's shell with it, so the agent inside is gone too - 
    /// and an agent killed that way sends no SessionEnd (owner, 2026-10-26).
    public static func lost(before: [String: TerminalRef], after: [String: TerminalRef]) -> [String] {
        before.keys.filter { after[$0] == nil }.sorted()
    }
}

/// An agent in a terminal column, as Core sees it from the hooks (ADR-020). IDs and state only.
public struct TerminalAgent: Codable, Hashable, Sendable {
    /// `needsYou` = finished its turn (Needs feedback); `needsInput` = waiting on a permission prompt or a question
    /// in its terminal - never type into it (T-PRM-10, ADR-025).
    public enum State: String, Codable, Sendable {
        case working, needsYou, needsInput

        /// A state this build does not know (a newer Core) reads as `needsYou`: still "needs you", never typed into
        /// by mistake as if idle.
        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = State(rawValue: raw) ?? .needsYou
        }
    }

    public let terminalID: UUID
    /// "claude" | "codex".
    public let provider: String
    public let state: State?
    /// The agent's own session id (the hook's `session_id`), so Workspace can resume the conversation after a
    /// restart (ADR-043 §2). Absent from an older Core.
    public let sessionID: String?
    /// The SwitchStation Session ID (ADR-054), stable across /clear, compact, restart and resume. Absent from an
    /// older Core.
    public let agentSessionID: SwitchStationSessionID?
    /// Turn finished but work still goes on: background tasks reported at Stop, or a subagent / tool event within
    /// the last `TerminalAgent.settleWindow`. Restart When Agents Are Idle waits for it. Absent from an older Core.
    public let settling: Bool?

    /// Quiet time after the last hook event before an agent that finished its turn counts as idle.
    public static let settleWindow: TimeInterval = 45

    public init(terminalID: UUID, provider: String, state: State?, sessionID: String? = nil,
                agentSessionID: SwitchStationSessionID? = nil, settling: Bool? = nil) {
        self.terminalID = terminalID
        self.provider = provider
        self.state = state
        self.sessionID = sessionID
        self.settling = settling
        self.agentSessionID = agentSessionID
    }
}

/// Everything Core needs about one open project workspace (T-IPC-05).
public struct WorkspaceSnapshot: Codable, Hashable, Sendable {
    public let projectID: UUID
    public let workspaceID: UUID
    public var rootPath: String
    public var terminals: [TerminalSnapshot]
    public var focusedTerminalID: UUID?
    /// No window: only the Session Host holds these terminals (ADR-070, Rail "running in background"). Absent from
    /// an older Workspace: false.
    public var detached: Bool

    public init(projectID: UUID, workspaceID: UUID, rootPath: String, terminals: [TerminalSnapshot],
                focusedTerminalID: UUID? = nil, detached: Bool = false) {
        self.projectID = projectID
        self.workspaceID = workspaceID
        self.rootPath = rootPath
        self.terminals = terminals
        self.focusedTerminalID = focusedTerminalID
        self.detached = detached
    }

    enum CodingKeys: String, CodingKey { case projectID, workspaceID, rootPath, terminals, focusedTerminalID, detached }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectID = try c.decode(UUID.self, forKey: .projectID)
        workspaceID = try c.decode(UUID.self, forKey: .workspaceID)
        rootPath = try c.decode(String.self, forKey: .rootPath)
        terminals = try c.decode([TerminalSnapshot].self, forKey: .terminals)
        focusedTerminalID = try c.decodeIfPresent(UUID.self, forKey: .focusedTerminalID)
        detached = try c.decodeIfPresent(Bool.self, forKey: .detached) ?? false
    }

    public var attention: ProjectRuntimeState {
        ProjectRuntimeState.aggregate(terminals.map(\.state.projectState))
    }
}

/// Terminal → Core.
public enum TerminalToCore: Codable, Hashable, Sendable {
    case hello(pid: Int32, appVersion: String)
    case workspace(WorkspaceSnapshot)
    case workspaceClosed(projectID: UUID, workspaceID: UUID)
    case goodbye(pid: Int32)
    /// Project Settings (U16) changed a registered project, or registers it (ADR-021 §1–2). Core writes the
    /// registry and answers `projectUpdated`.
    case updateProject(SwitchStationProject)
    /// "Show in Project Rail" off (U16 R-SET-6): unpin. Folder and workspace stay.
    case removeProject(id: UUID)
    /// The Hub window became key or stopped being key (ADR-024, T-HUB-08): the Rail marks its Hub entry active.
    case hub(isKey: Bool)
    /// Workspace typed `claude --resume <id>` / `codex resume <id>` into a restored column (ADR-043): Core links
    /// the agent that answers there to the same AgentSession, even with a new provider id (ADR-054 rule 3).
    case resumeIntent(projectID: UUID, terminalID: UUID, provider: String, sessionID: String)
    /// U24 Control Center asks the Core to act on a session (ADR-055); the answer is `controlResult`.
    case control(ControlRequest)
    /// Sent before `goodbye` on Restart to Update: these columns keep running in the Session Host (ADR-056 §6), so
    /// their AgentSessions do not end; the new Workspace reports them again.
    case terminalsKept(terminalIDs: [UUID])
    /// Local Protocol v2 (ADR-073, Batch 122): sent after `hello` and when the Rail's handshake arrives. A Rail before
    /// v2 rejects it as malformed and stays on protocol 1.
    case handshake(LocalProtocol.Handshake)
    /// ADR-085 (`app.update.v1` only): what Workspace knows about a newer Rail - nil when the installed Rail is current.
    /// The Rail never goes online; this is how it learns about updates (U05 §4upd).
    case railUpdate(RailUpdateStatus?)
    // ADR-071 / ADR-074: no commerce over IPC (`activity`, `upgrade`, `commerceChanged` removed in Batch 121b).
    // Workspace owns license, trial, offers and checkout; the Rail is never told what the user bought.
}

/// Core → Terminal.
public enum CoreToTerminal: Codable, Hashable, Sendable {
    /// Bring the project's window forward; `terminalID` focuses that column (first-party exact jump).
    case focusProject(projectID: UUID, terminalID: UUID?)
    /// Open or restore the project's workspace (T-IPC-03).
    case openProject(projectID: UUID, rootPath: String, name: String)
    /// Rail "Stop Project…" (ADR-070): end every terminal of the project, in its window or held in the background.
    case stopProject(projectID: UUID)
    /// Core (re)started: send every open workspace again (T-IPC-05).
    case resync
    /// Agents bound to the project's columns, the whole list each time it changes (T-AGT-03, ADR-020).
    case agents(projectID: UUID, agents: [TerminalAgent])
    /// A registered project changed (Settings, the Rail's icon picker, a pin…) - ADR-021.
    case projectUpdated(SwitchStationProject)
    /// It left the registry (unpinned): the window treats it as an unregistered folder.
    case projectRemoved(id: UUID)
    /// The Rail turned on / off or changed display mode; also sent after `hello` (T-UX-04).
    case rail(RailBand)
    /// Show the Hub - open it or bring it forward (ADR-024, T-HUB-08).
    case openHub
    /// Every session a Control Core client may show (U24, ADR-055): whole list each time it changes.
    case controlSessions([ControlSession])
    case controlResult(requestID: UUID, ControlOutcome)
    /// Show the Hub on a Control Center section (`attention`, `sessions`, `missions`) - the Rail's Hub tile count.
    case openHubSection(String)
    /// Local Protocol v2 (ADR-073, Batch 122): the Rail's handshake, sent when it sees Workspace (start, `hello`,
    /// Workspace's handshake). A Workspace before v2 rejects it and stays on protocol 1.
    case handshake(LocalProtocol.Handshake)
    /// ADR-085 (`app.update.v1` only): the user chose Update Rail; Workspace downloads, verifies and installs the offer
    /// it last sent, then the Rail is quit and reopened.
    case installRailUpdate(version: String)
}

/// A newer Rail found by Workspace (ADR-085, Batch 136). Version strings only - no URLs reach the Rail.
public struct RailUpdateStatus: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable {
        /// Newer version found; the Rail shows the dot, the menu item and the ABOUT row (`NL1ta`, `Ig3yz`).
        case available
        /// Workspace is downloading / verifying / installing (`P486ld` "Updating Rail…").
        case installing
        /// The last install failed; `message` says why in one short sentence.
        case failed
    }

    public var version: String
    public var phase: Phase
    /// The running Rail is below `releases.minimum_version` (rail-stable): the banner on the expanded rail.
    public var required: Bool
    public var message: String?

    public init(version: String, phase: Phase = .available, required: Bool = false, message: String? = nil) {
        self.version = String(version.prefix(32))
        self.phase = phase
        self.required = required
        self.message = message.map { String($0.prefix(200)) }
    }
}

/// The Rail as seen by SwitchStation Workspace (T-UX-04): whether it is on and how wide it is collapsed.
/// Core sends it (`CoreToTerminal.rail`); Workspace keeps its zoomed windows clear of it (U14 R-UX-4), with the
/// same 4 pt gap as Fit Windows Beside Rail (ADR-023 Am. 2).
public struct RailBand: Codable, Hashable, Sendable {
    /// Gap between a window and the collapsed Rail.
    public static let gap: CGFloat = 4

    public var visible: Bool
    /// Collapsed width in the current display mode (Rail 34 pt, project dock 44 pt).
    public var collapsedWidth: Double

    public init(visible: Bool, collapsedWidth: Double) {
        self.visible = visible
        self.collapsedWidth = collapsedWidth
    }

    /// Zoom frame (Cocoa coordinates): the screen's visible frame, minus the Rail band when the Rail is on
    /// and this is the main screen (the only screen with a Rail).
    public static func zoomFrame(visibleFrame: CGRect, isMainScreen: Bool, rail: RailBand?) -> CGRect {
        guard isMainScreen, let rail, rail.visible else { return visibleFrame }
        var frame = visibleFrame
        frame.size.width = max(0, frame.width - CGFloat(rail.collapsedWidth) - gap)
        return frame
    }
}

/// Versioned wrapper so either side can refuse a peer it does not understand.
public struct IPCEnvelope<Message: Codable & Sendable>: Codable, Sendable {
    public let v: Int
    public let message: Message

    public init(_ message: Message) {
        v = IPCProtocol.version
        self.message = message
    }
}

public enum IPCCodecError: Error, Equatable, Sendable {
    case oversized
    case unsupportedVersion(Int)
    case malformed
}

private struct EnvelopeVersion: Decodable { let v: Int }

public enum IPCCodec {
    /// JSON + trailing newline (one message per connection).
    public static func encode<M: Codable & Sendable>(_ message: M) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(IPCEnvelope(message))
        data.append(0x0A)
        guard data.count <= IPCProtocol.maxMessageBytes else { throw IPCCodecError.oversized }
        return data
    }

    public static func decode<M: Codable & Sendable>(_ type: M.Type, from data: Data) throws -> M {
        guard data.count <= IPCProtocol.maxMessageBytes else { throw IPCCodecError.oversized }
        guard let version = try? JSONDecoder().decode(EnvelopeVersion.self, from: data) else { throw IPCCodecError.malformed }
        guard version.v == IPCProtocol.version else { throw IPCCodecError.unsupportedVersion(version.v) }
        guard let envelope = try? JSONDecoder().decode(IPCEnvelope<M>.self, from: data) else {
            throw IPCCodecError.malformed
        }
        return envelope.message
    }
}
