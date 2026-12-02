import Foundation

/// Pure lifecycle → state rules (Tech Spec §14, dev plan SES-03). No UI, no AppKit.
///
/// | Event            | Action                                              |
/// |------------------|-----------------------------------------------------|
/// | SessionStart     | create/update → IDLE, refresh binding               |
/// | UserPromptSubmit | → WORKING, always refresh binding                   |
/// | Stop             | → NEEDS_FEEDBACK (+ `waitingOnBackground` if bg > 0) |
/// | SessionEnd       | remove                                              |
/// | PermissionRequest| → NEEDS_INPUT (ADR-006)                             |
/// | PostToolUse      | NEEDS_INPUT → WORKING when it is the awaited tool    |
///
/// ADR-006 Am. 3: a pending input remembers the `inputKey` of its PermissionRequest; only a
/// PostToolUse with the same key (same tool, same main agent / subagent) ends it. A subagent or a
/// parallel tool finishing meanwhile leaves the session NEEDS_INPUT. No key on either side → legacy
/// behaviour (any PostToolUse ends it).
///
/// Hardening (spike findings, Batch 2 report):
/// - SessionStart on a session that is mid-turn (WORKING) only updates cwd. Claude fires
///   SessionStart(source=compact) during a turn; resetting to IDLE or rebinding to whatever
///   window is focused at that moment would both be wrong.
/// - Events older (by bridge millisecond timestamp) than the last applied event are dropped,
///   so two hook processes racing on the socket cannot leave a stale state behind.
/// - SessionEnd for an unknown session is a no-op (Codex can end a session that never started).
/// - Any other event for an unknown session creates it (e.g. app launched mid-turn).
public struct SessionReducer: Sendable {
    public enum Outcome: Equatable, Sendable {
        case created
        case updated
        case unchanged
        case removed
        case ignoredOutOfOrder
        case ignoredUnknownSession
    }

    public let labelDeriver: LabelDeriver
    public let projectIdentity: ProjectIdentity

    public init(labelDeriver: LabelDeriver = LabelDeriver(), projectIdentity: ProjectIdentity = ProjectIdentity()) {
        self.labelDeriver = labelDeriver
        self.projectIdentity = projectIdentity
    }

    @discardableResult
    public func apply(_ event: AgentEvent, binding: WindowBinding?,
                      to sessions: inout [String: AgentSession], now: Date) -> Outcome {
        let id = AgentSession.makeID(provider: event.provider, sourceSessionId: event.sessionId)

        if let existing = sessions[id], let last = existing.lastEventMs, let ts = event.timestampMs, ts < last {
            return .ignoredOutOfOrder
        }

        if event.eventType == .sessionEnd {
            return sessions.removeValue(forKey: id) == nil ? .ignoredUnknownSession : .removed
        }

        let target: SessionState = switch event.eventType {
        case .sessionStart: .idle
        case .promptSubmitted: .working
        // ADR-009 Am. 1: background work still running does not hold the turn open; the row
        // flags it instead (`waitingOnBackground`), so an emulator or dev server never keeps it green.
        case .stop: .needsFeedback
        case .inputRequested: .needsInput
        // Only ends a pending approval; a session first seen through a tool is mid-turn.
        case .toolCompleted: sessions[id].map {
            $0.state == .needsInput && !Self.endsPendingInput($0.pendingInputKey, event.inputKey) ? .needsInput
                : $0.state == .needsInput ? .working : $0.state
        } ?? .working
        case .sessionEnd: .idle  // handled above
        }
        let onBackground = event.eventType == .stop && (event.backgroundTasks ?? 0) > 0

        guard var session = sessions[id] else {
            var created = AgentSession(provider: event.provider, sourceSessionId: event.sessionId,
                                       cwd: event.cwd, label: "", state: target, now: now)
            created.scopeRoot = event.projectDir ?? event.cwd
            created.manualRank = (sessions.values.map(\.manualRank).max() ?? -1) + 1
            created.waitingOnBackground = onBackground
            if target == .needsInput { created.pendingInputKey = event.inputKey }
            // Normally only SessionStart / prompt bind; any event may bind a session that has none
            // (first seen via Stop, e.g. it was already running when the app started).
            if let binding {
                created.binding = binding
                created.hostAppName = binding.applicationName
            }
            created.label = labelDeriver.label(provider: event.provider, cwd: created.scopeRoot,
                                               windowTitle: created.binding?.capturedTitle)
            created.projectKey = projectIdentity.key(forCwd: created.scopeRoot)
            created.lastEventMs = event.timestampMs
            sessions[id] = created
            return .created
        }

        let before = session
        let midTurnRestart = event.eventType == .sessionStart && (session.state == .working || session.state == .needsInput)

        if !midTurnRestart, session.state != target {
            session.state = target
            session.updatedAt = now
        }
        if !midTurnRestart { session.waitingOnBackground = onBackground }
        // A real turn or its end replaces a Still Working mark (R-APP-035b).
        if !midTurnRestart, event.eventType == .promptSubmitted || session.state != .working { session.markedStillWorking = false }
        if !midTurnRestart {
            if event.eventType == .inputRequested { session.pendingInputKey = event.inputKey }
            else if session.state != .needsInput { session.pendingInputKey = nil }
        }
        if !midTurnRestart, let binding, event.eventType.capturesWindow || session.binding == nil {
            session.binding = binding
            session.hostAppName = binding.applicationName
            session.bindingIssue = nil
        }
        if let cwd = event.cwd, cwd != session.cwd { session.cwd = cwd }
        // The scope is fixed once known (ADR-007): an agent `cd`-ing into a sub-repo stays in its project.
        if session.scopeRoot == nil, let root = event.projectDir ?? event.cwd {
            session.scopeRoot = root
            session.projectKey = projectIdentity.key(forCwd: root)
        }
        let label = labelDeriver.label(provider: session.provider, cwd: session.scopeRoot,
                                       windowTitle: session.binding?.capturedTitle)
        if label != session.label { session.label = label }
        if let ts = event.timestampMs { session.lastEventMs = max(ts, session.lastEventMs ?? ts) }

        sessions[id] = session
        let changed = before.state != session.state || before.cwd != session.cwd || before.projectKey != session.projectKey
            || before.waitingOnBackground != session.waitingOnBackground || before.markedStillWorking != session.markedStillWorking
            || before.label != session.label || before.binding?.capturedAt != session.binding?.capturedAt
        return changed ? .updated : .unchanged
    }

    /// Whether a PostToolUse with `completed` key ends an input awaited with `pending` key.
    static func endsPendingInput(_ pending: String?, _ completed: String?) -> Bool {
        guard let pending, let completed else { return true }
        return pending == completed
    }

    /// Mark Done / Mark Reviewed: NEEDS_FEEDBACK → IDLE (FR-009), with or without background tasks
    /// (ADR-009 Am. 1). No effect otherwise.
    @discardableResult
    public func markDone(_ id: String, in sessions: inout [String: AgentSession], now: Date) -> Bool {
        guard var s = sessions[id], RailPresentation.canMarkReviewed(s) else { return false }
        s.state = .idle
        s.waitingOnBackground = false
        s.updatedAt = now
        sessions[id] = s
        return true
    }

    /// Still Working (POL-04, ADR-008 Am. 1): the agent ended its turn but is still waiting on
    /// background work. NEEDS_FEEDBACK / IDLE → WORKING; its next `Stop` makes it DONE again.
    @discardableResult
    public func markStillWorking(_ id: String, in sessions: inout [String: AgentSession], now: Date) -> Bool {
        guard var s = sessions[id], RailPresentation.canMarkStillWorking(s) else { return false }
        s.state = .working
        s.markedStillWorking = true
        s.waitingOnBackground = false
        s.updatedAt = now
        sessions[id] = s
        return true
    }

    /// Mark Not Working (R-APP-035b): undo a Still Working mark - WORKING (marked) → NEEDS_FEEDBACK. A session working
    /// for real is never touched.
    @discardableResult
    public func markNotWorking(_ id: String, in sessions: inout [String: AgentSession], now: Date) -> Bool {
        guard var s = sessions[id], RailPresentation.canMarkNotWorking(s) else { return false }
        s.state = .needsFeedback
        s.markedStillWorking = false
        s.updatedAt = now
        sessions[id] = s
        return true
    }

}
