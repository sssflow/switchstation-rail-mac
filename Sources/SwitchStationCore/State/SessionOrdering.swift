import Foundation

/// One state group for the expanded Rail (HUD-04).
public struct SessionSection: Identifiable, Sendable {
    public var id: SessionState { state }
    public let state: SessionState
    public let sessions: [AgentSession]
    public var count: Int { sessions.count }
}

/// Sorting rules (Tech Spec §23, ADR-008): state rank, then the user's drag order (`manualRank`).
public enum SessionOrdering {
    public static func areInIncreasingOrder(_ a: AgentSession, _ b: AgentSession) -> Bool {
        if a.state.rank != b.state.rank { return a.state.rank < b.state.rank }
        if a.manualRank != b.manualRank { return a.manualRank < b.manualRank }
        return a.id < b.id  // deterministic tie-break
    }

    public static func sorted(_ sessions: some Sequence<AgentSession>) -> [AgentSession] {
        sessions.sorted(by: areInIncreasingOrder)
    }

    /// Drag-to-reorder inside one visible group (POL-03): `ids` is the group in display order. Returns
    /// `nil` when `id` is not in the group. `index` is the insertion slot in the group *before* the
    /// move (0…count), like a drop indicator between rows.
    public static func reordered(_ ids: [String], moving id: String, to index: Int) -> [String]? {
        guard let from = ids.firstIndex(of: id) else { return nil }
        var result = ids
        result.remove(at: from)
        let target = min(max(index > from ? index - 1 : index, 0), result.count)
        result.insert(id, at: target)
        return result
    }

    /// Always returns every section in display order (needs input → needs feedback → working → idle);
    /// the UI decides whether to hide empty ones.
    public static func sections(_ sessions: some Sequence<AgentSession>) -> [SessionSection] {
        let ordered = sorted(sessions)
        return SessionState.displayOrder.map { state in
            SessionSection(state: state, sessions: ordered.filter { $0.state == state })
        }
    }
}
