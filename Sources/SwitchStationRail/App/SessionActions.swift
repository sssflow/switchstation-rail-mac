import SwitchStationCore
import Foundation

/// User actions on a session row. Switching never changes the session's state (PRD §8, §15) - except that a turn the
/// user opened counts as seen: Needs feedback becomes Done (ADR-070 R-LIFE-2, amends PRD §8 / §15).
@MainActor
final class SessionActions {
    private let store: SessionStore
    private let switcher: WindowSwitcher
    /// ACT-01: told about every switch that reached the app or window.
    weak var focusTracker: FocusTracker?
    /// T-AGT-04: sessions in a Sidepulse Terminal column go straight to that column (ADR-020).
    weak var terminal: TerminalBridge?

    init(store: SessionStore, switcher: WindowSwitcher) {
        self.store = store
        self.switcher = switcher
    }

    /// The session as the store has it now (ADR-087: a pop up that waited for the keyboard re-reads it).
    func session(_ id: String) -> AgentSession? { store.sessions[id] }

    @discardableResult
    /// The session runs in a Workspace column the Rail knows (a window it can bring forward without AX).
    func hostsInWorkspace(_ id: String) -> Bool { terminal?.bindings[id] != nil }

    func switchTo(_ id: String) -> SwitchResult {
        guard let session = store.sessions[id] else { return .noBinding }
        if terminal?.focus(sessionID: id) == true {
            store.setBindingIssue(nil, for: id)
            focusTracker?.noteSwitched(to: id)
            markSeen(id)
            AppLog.write("switch s=\(SessionTag.short(id)) → terminal column")
            return .exactWindow
        }
        // A Workspace window is never guessed by title or frame: its column is gone, and the closest
        // Workspace window belongs to another project (owner, 2026-10-26).
        if session.binding?.bundleIdentifier == TerminalBridge.bundleIdentifier {
            store.setBindingIssue(.windowNotFound, for: id)
            AppLog.write("switch s=\(SessionTag.short(id)) → workspace column gone")
            // The Rail may have lost Workspace's snapshots while it kept running (R-APP-006).
            terminal?.retryFocusAfterResync(sessionID: id) { [weak self] found in
                guard found, let self else { return }
                self.store.setBindingIssue(nil, for: id)
                self.focusTracker?.noteSwitched(to: id)
                AppLog.write("switch s=\(SessionTag.short(id)) → terminal column after resync")
            }
            return .failed(.windowNotFound)
        }
        let result = switcher.activate(session)
        store.setBindingIssue(result.issue, for: id)
        if result != .noBinding, !result.isFailure {
            focusTracker?.noteSwitched(to: id)
            markSeen(id)
        }
        AppLog.write("switch s=\(SessionTag.short(id)) app=\(session.binding?.applicationName ?? "-") → \(result)")
        return result
    }

    /// ADR-070 R-LIFE-2: the user went to this turn's window - it has been seen.
    private func markSeen(_ id: String) {
        if store.sessions[id]?.state == .needsFeedback, store.markDone(id) {
            AppLog.write("needs feedback seen s=\(SessionTag.short(id)) → done")
        }
    }
}
