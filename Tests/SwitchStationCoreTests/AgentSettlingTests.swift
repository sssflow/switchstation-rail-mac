import Foundation
import SwitchStationKit
import Testing
@testable import SwitchStationCore

/// Owner 2026-11-17: Restart When Agents Are Idle restarted while subagents still ran after the main turn stopped.
@Suite struct AgentSettlingTests {
    func session(_ state: SessionState, background: Bool = false) -> AgentSession {
        var s = AgentSession(provider: .claude, sourceSessionId: "s", cwd: nil, label: "x", state: state, now: Date())
        s.waitingOnBackground = background
        return s
    }

    @Test func eventsJustAfterStopMeanStillBusy() {
        let now = Date()
        #expect(session(.needsFeedback).settling(lastActivity: now.addingTimeInterval(-5), now: now))
        #expect(!session(.needsFeedback).settling(lastActivity: now.addingTimeInterval(-TerminalAgent.settleWindow - 1), now: now))
    }

    @Test func backgroundTasksAtStopMeanStillBusy() {
        #expect(session(.needsFeedback, background: true).settling(lastActivity: nil))
    }

    @Test func workingAndQuestionsAreNotSettling() {
        let now = Date()
        #expect(!session(.working).settling(lastActivity: now, now: now))      // already counted as working
        #expect(!session(.needsInput).settling(lastActivity: now, now: now))   // waiting for the user = idle
    }
}
