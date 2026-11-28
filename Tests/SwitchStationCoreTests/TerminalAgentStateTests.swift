import Testing
@testable import SwitchStationCore

@Suite("Terminal agent state (ADR-020, T-PRM-10)")
struct TerminalAgentStateTests {
    @Test func needsInputStaysApartFromNeedsFeedback() {
        #expect(SessionState.needsInput.terminalAgentState == .needsInput)
        #expect(SessionState.needsFeedback.terminalAgentState == .needsYou)
        #expect(SessionState.working.terminalAgentState == .working)
        #expect(SessionState.idle.terminalAgentState == nil)
    }

    @Test func mostUrgentStateWinsAColumn() {
        let ranked = SessionState.allCases.map(\.terminalAgentState).sorted { TerminalAgent.urgency($0) > TerminalAgent.urgency($1) }
        #expect(ranked == [.needsInput, .needsYou, .working, nil])
    }
}
