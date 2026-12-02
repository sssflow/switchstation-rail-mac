import Combine
import Foundation

/// Single source of truth for runtime session state (Tech Spec §12, SES-02).
/// In-memory only; nothing is persisted. No UI dependency.
@MainActor
public final class SessionStore: ObservableObject {
    @Published public private(set) var sessions: [String: AgentSession] = [:]

    private let reducer: SessionReducer
    private let clock: @Sendable () -> Date

    public init(reducer: SessionReducer = SessionReducer(), clock: @escaping @Sendable () -> Date = { Date() }) {
        self.reducer = reducer
        self.clock = clock
    }

    // MARK: lifecycle events

    @discardableResult
    public func apply(_ event: AgentEvent, binding: WindowBinding? = nil) -> SessionReducer.Outcome {
        var copy = sessions
        let outcome = reducer.apply(event, binding: binding, to: &copy, now: clock())
        // `.unchanged` still advances lastEventMs, so keep the copy for anything that was applied.
        if outcome != .ignoredOutOfOrder, outcome != .ignoredUnknownSession {
            sessions = copy
        }
        return outcome
    }

    /// `apply` plus the session's state before and after it - input for `NotificationPolicy` (P1-NOT-03).
    public func applyTransition(_ event: AgentEvent, binding: WindowBinding? = nil) -> SessionTransition {
        let id = AgentSession.makeID(provider: event.provider, sourceSessionId: event.sessionId)
        let before = sessions[id]
        let outcome = apply(event, binding: binding)
        return SessionTransition(before: before, after: sessions[id], outcome: outcome)
    }

    // MARK: manual actions

    @discardableResult
    public func markDone(_ id: String) -> Bool {
        var copy = sessions
        guard reducer.markDone(id, in: &copy, now: clock()) else { return false }
        sessions = copy
        return true
    }

    @discardableResult
    public func markStillWorking(_ id: String) -> Bool {
        var copy = sessions
        guard reducer.markStillWorking(id, in: &copy, now: clock()) else { return false }
        sessions = copy
        return true
    }

    @discardableResult
    public func markNotWorking(_ id: String) -> Bool {
        var copy = sessions
        guard reducer.markNotWorking(id, in: &copy, now: clock()) else { return false }
        sessions = copy
        return true
    }

    /// The Rail menu item: Mark Not Working on a marked session, else Mark Still Working (`.pen` S2).
    @discardableResult
    public func toggleStillWorking(_ id: String) -> Bool {
        guard let s = sessions[id] else { return false }
        return RailPresentation.canMarkNotWorking(s) ? markNotWorking(id) : markStillWorking(id)
    }

    /// Drag-to-reorder (POL-03). `group` = ids of one visible group (a state section or a project's
    /// sessions) in display order. The group's existing ranks are reused in the new order, so other
    /// groups keep their relative positions. Unknown id or id outside the group → no change.
    public func move(_ id: String, to index: Int, in group: [String]) {
        guard let order = SessionOrdering.reordered(group, moving: id, to: index), order != group else { return }
        let ranks = group.compactMap { sessions[$0]?.manualRank }.sorted()
        guard ranks.count == group.count else { return }
        var copy = sessions
        for (rank, sid) in zip(ranks, order) { copy[sid]?.manualRank = rank }
        sessions = copy
    }

    /// Records (or clears) why the last switch could not reach the exact window (WIN-06).
    public func setBindingIssue(_ issue: BindingIssue?, for id: String) {
        guard var s = sessions[id], s.bindingIssue != issue else { return }
        s.bindingIssue = issue
        sessions[id] = s
    }

    /// Accessibility was granted again: every "Window access unavailable" warning goes away at once
    /// (U02 R4). If a session still cannot reach its window, the next click says so.
    public func clearAccessibilityIssues() {
        guard sessions.values.contains(where: { $0.bindingIssue == .accessibilityUnavailable }) else { return }
        var copy = sessions
        for (id, s) in copy where s.bindingIssue == .accessibilityUnavailable {
            copy[id]?.bindingIssue = nil
        }
        sessions = copy
    }

    /// Remove Session: drops the row; a later lifecycle event may bring it back (PRD §15).
    public func remove(_ id: String) {
        sessions.removeValue(forKey: id)
    }

    /// Reset Sessions: clears runtime state only (FR-013).
    public func reset() {
        sessions.removeAll()
    }

    // MARK: derived views

    /// Every session (ADR-071: Rail is free, no monitored-session cap since Batch 121b).
    public var visibleSessions: [String: AgentSession] { sessions }

    public func isVisible(_ id: String) -> Bool { visibleSessions[id] != nil }

    public var ordered: [AgentSession] { SessionOrdering.sorted(visibleSessions.values) }
    public var sections: [SessionSection] { SessionOrdering.sections(visibleSessions.values) }
    public var needsInputCount: Int { visibleSessions.values.lazy.filter { $0.state == .needsInput }.count }
    public var needsFeedbackCount: Int { visibleSessions.values.lazy.filter { $0.state == .needsFeedback }.count }
    public var workingCount: Int { visibleSessions.values.lazy.filter { $0.state == .working }.count }
}
