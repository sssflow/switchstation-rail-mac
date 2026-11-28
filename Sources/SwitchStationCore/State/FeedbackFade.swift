import Foundation

/// ADR-070 R-LIFE-2: a turn left unanswered in the background stops asking for attention. Needs feedback becomes Done
/// (idle, as Mark Reviewed does) once the session runs only in the background and has been quiet for `quiet`.
/// Needs input never fades: the agent is really waiting on the user.
public enum FeedbackFade {
    public static let quiet: TimeInterval = 2 * 60 * 60

    public static func shouldFade(_ session: AgentSession, background: Bool, now: Date = Date()) -> Bool {
        guard background, session.state == .needsFeedback, !session.waitingOnBackground else { return false }
        let last = session.lastEventMs.map { Date(timeIntervalSince1970: Double($0) / 1000) } ?? session.updatedAt
        return now.timeIntervalSince(max(last, session.updatedAt)) >= quiet
    }
}
