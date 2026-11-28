import Foundation

/// Which sessions sit in the window the user is looking at (ACT-01, ADR-006). Pure logic so the
/// rules are unit-tested; `FocusTracker` supplies the front app and the window comparison.
public enum ActiveSessionResolver {
    public struct Result: Equatable, Sendable {
        /// Every session bound to the focused window (several agents can share one editor window).
        public let sessionIDs: Set<String>
        /// The session that picks the single active project (U06 R8-2): the one last switched to from
        /// the Rail if it is in the focused window, otherwise the first in display order. One window
        /// can hold sessions of several projects; only this session's project gets the marker.
        public let primarySessionID: String?
        /// Raw project key of `primarySessionID` (before pin-as-scope). `nil` for sessions without one.
        public let projectKey: String?

        public init(sessionIDs: Set<String>, primarySessionID: String?, projectKey: String?) {
            self.sessionIDs = sessionIDs
            self.primarySessionID = primarySessionID
            self.projectKey = projectKey
        }

        public static let none = Result(sessionIDs: [], primarySessionID: nil, projectKey: nil)
    }

    /// - Parameters:
    ///   - frontPID: the frontmost app; `nil` → nothing is active.
    ///   - isFocusedWindow: whether a binding points at the front app's focused window; `nil` when
    ///     Accessibility is unavailable.
    ///   - lastSwitchedID: session most recently switched to from the Rail - the fallback without
    ///     Accessibility, valid only while its host app stays in front.
    public static func resolve(sessions: some Sequence<AgentSession>, frontPID: Int32?,
                               isFocusedWindow: ((WindowBinding) -> Bool)?,
                               lastSwitchedID: String?) -> Result {
        guard let frontPID else { return .none }
        let candidates = SessionOrdering.sorted(sessions).filter { $0.binding?.pid == frontPID }
        let active: [AgentSession]
        if let isFocusedWindow {
            active = candidates.filter { $0.binding.map(isFocusedWindow) ?? false }
        } else {
            active = candidates.filter { $0.id == lastSwitchedID }
        }
        guard let primary = active.first(where: { $0.id == lastSwitchedID }) ?? active.first else { return .none }
        return Result(sessionIDs: Set(active.map(\.id)), primarySessionID: primary.id, projectKey: primary.projectKey)
    }
}
