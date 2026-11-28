import Foundation

/// Normalized lifecycle event (Tech Spec §13). Claude and Codex payloads both map into this.
public enum AgentEventType: String, Codable, Sendable, CaseIterable {
    case sessionStart
    case promptSubmitted
    case stop
    case sessionEnd
    /// Agent paused mid-turn waiting for the user: plan approval, tool permission, AskUserQuestion (ADR-006).
    case inputRequested
    /// A tool finished; ends a pending `inputRequested` (ADR-006, SPIKE-06).
    case toolCompleted

    /// Provider hook event name → normalized type. Same names for Claude Code and Codex.
    public init?(hookEventName: String) {
        switch hookEventName {
        case "SessionStart": self = .sessionStart
        case "UserPromptSubmit": self = .promptSubmitted
        case "Stop": self = .stop
        case "SessionEnd": self = .sessionEnd
        case "PermissionRequest": self = .inputRequested
        case "PostToolUse": self = .toolCompleted
        default: return nil
        }
    }

    /// Events at which the focused host window is captured (Tech Spec §9).
    public var capturesWindow: Bool {
        self == .sessionStart || self == .promptSubmitted
    }
}

public struct AgentEvent: Sendable, Equatable {
    public let provider: AgentProvider
    public let eventType: AgentEventType
    public let sessionId: String
    public let cwd: String?
    /// Directory the agent was launched in (`CLAUDE_PROJECT_DIR`, ADR-007); unlike `cwd` it does not
    /// follow `cd`. `nil` when the provider does not expose it.
    public let projectDir: String?
    /// `Stop` only: background tasks still running (ADR-009). `nil` when unknown (Codex, other events).
    public let backgroundTasks: Int?
    public let timestamp: Date
    /// Millisecond precision timestamp from the hook bridge, when available.
    public let timestampMs: Int64?
    /// The hook's parent-process chain, nearest first (see `ProcessAncestry`). Empty when unknown.
    public let processAncestry: [Int32]
    /// `inputRequested` / `toolCompleted` only: opaque hash of (subagent id, tool name), so a pending
    /// question is ended by *its* tool and not by a subagent's or a parallel tool's completion
    /// (ADR-006 Am. 3). `nil` when the provider does not send a tool name.
    public let inputKey: String?
    /// `sessionStart` only: the hook's `source` (`startup` / `resume` / `clear` / `compact`), so the AgentSession
    /// registry keeps one id across /clear and compact (ADR-054). `nil` when absent or unknown.
    public let startSource: String?
    /// The Workspace column the agent runs in (`SWITCHSTATION_TERMINAL_ID` in the column shell's environment,
    /// ADR-054 §4). `nil` outside Workspace.
    public let terminalID: UUID?

    public static let startSources: Set<String> = ["startup", "resume", "clear", "compact"]

    public init(provider: AgentProvider, eventType: AgentEventType, sessionId: String,
                cwd: String?, projectDir: String? = nil, backgroundTasks: Int? = nil, timestamp: Date,
                timestampMs: Int64? = nil, processAncestry: [Int32] = [], inputKey: String? = nil,
                startSource: String? = nil, terminalID: UUID? = nil) {
        self.provider = provider
        self.eventType = eventType
        self.sessionId = sessionId
        self.cwd = cwd
        self.projectDir = projectDir
        self.backgroundTasks = backgroundTasks
        self.timestamp = timestamp
        self.timestampMs = timestampMs
        self.processAncestry = processAncestry
        self.inputKey = inputKey
        self.startSource = startSource.flatMap { Self.startSources.contains($0) ? $0 : nil }
        self.terminalID = terminalID
    }

    public func with(processAncestry: [Int32]) -> AgentEvent {
        AgentEvent(provider: provider, eventType: eventType, sessionId: sessionId, cwd: cwd,
                   projectDir: projectDir, backgroundTasks: backgroundTasks, timestamp: timestamp, timestampMs: timestampMs, processAncestry: processAncestry,
                   inputKey: inputKey, startSource: startSource, terminalID: terminalID)
    }

    public func with(terminalID: UUID?) -> AgentEvent {
        AgentEvent(provider: provider, eventType: eventType, sessionId: sessionId, cwd: cwd,
                   projectDir: projectDir, backgroundTasks: backgroundTasks, timestamp: timestamp, timestampMs: timestampMs, processAncestry: processAncestry,
                   inputKey: inputKey, startSource: startSource, terminalID: terminalID)
    }
}
