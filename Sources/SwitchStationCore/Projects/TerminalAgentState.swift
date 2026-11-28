import Foundation

extension SessionState {
    /// What Workspace is told about the agent in a column (ADR-020). Needs input stays apart from Needs feedback:
    /// Workspace never types a prompt into an agent that is waiting on a permission prompt (T-PRM-10, ADR-025).
    public var terminalAgentState: TerminalAgent.State? {
        switch self {
        case .working: .working
        case .needsFeedback: .needsYou
        case .needsInput: .needsInput
        case .idle: nil
        }
    }
}

extension TerminalAgent {
    /// Two sessions bound to one column (an old one never ended): the more urgent one is shown.
    public static func urgency(_ state: State?) -> Int {
        switch state {
        case .needsInput: 3
        case .needsYou: 2
        case .working: 1
        case nil: 0
        }
    }
}
