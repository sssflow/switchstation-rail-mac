import Foundation
import SwitchStationKit

extension AgentSession {
    /// Turn finished (Needs feedback / idle) but work still goes on: background tasks reported at Stop, or a hook
    /// event (a subagent's tools) within `TerminalAgent.settleWindow`. Restart When Agents Are Idle waits for it.
    /// A question waiting for the user (Needs input) is not settling: it counts as idle (ADR-043 §1).
    public func settling(lastActivity: Date?, now: Date = Date()) -> Bool {
        guard state == .needsFeedback || state == .idle else { return false }
        if waitingOnBackground { return true }
        return lastActivity.map { now.timeIntervalSince($0) < TerminalAgent.settleWindow } ?? false
    }
}
