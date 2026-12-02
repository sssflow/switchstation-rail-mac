import Foundation

/// What the collapsed Rail shows (U01, HUD-02). Pure value so it can be unit-tested without AppKit.
public enum CollapsedRailContent: Equatable, Sendable {
    /// Needs Input, then Needs Feedback, then Working; zero counts are omitted (U01 R8-1).
    case indicators([Indicator])
    /// All counts are zero.
    case neutralHandle

    public struct Indicator: Equatable, Sendable {
        public let state: SessionState
        public let count: Int
        public var text: String { RailPresentation.countText(count) }
        /// Dimmed slot in the fixed-slot Rail (ADR-013, U01 R-STABLE-2).
        public var isEmpty: Bool { count == 0 }
    }

    public init(needsInput: Int = 0, needsFeedback: Int, working: Int) {
        let items = [Indicator(state: .needsInput, count: needsInput),
                     Indicator(state: .needsFeedback, count: needsFeedback),
                     Indicator(state: .working, count: working)].filter { $0.count > 0 }
        self = items.isEmpty ? .neutralHandle : .indicators(items)
    }

    /// Collapsed Rail and project dock counts (ADR-013 + Am. 1, RAIL-01/02): always the three slots in
    /// fixed order, zeros included, so the Rail never changes height because of a count.
    public static func fixedSlots(needsInput: Int, needsFeedback: Int, working: Int) -> CollapsedRailContent {
        .indicators([Indicator(state: .needsInput, count: needsInput),
                     Indicator(state: .needsFeedback, count: needsFeedback),
                     Indicator(state: .working, count: working)])
    }
}

/// Text rules for the Rail (U01–U03). Never includes prompt, response or full cwd (PRD §14, U03 R4).
public enum RailPresentation {
    /// `99+` above 99 (U01 §5).
    public static func countText(_ count: Int) -> String {
        count > 99 ? "99+" : String(count)
    }

    public static func sectionTitle(_ state: SessionState) -> String {
        switch state {
        case .needsInput: "WAITING FOR YOU"
        case .needsFeedback: "DONE"
        case .working: "WORKING"
        case .idle: "IDLE"
        }
    }

    public static func stateText(_ state: SessionState) -> String {
        switch state {
        case .needsInput: "Waiting for you"
        case .needsFeedback: "Done"
        case .working: "Working"
        case .idle: "Idle"
        }
    }

    /// Legend at the bottom of the expanded Rail (U02 R10, ADR-008): the three attention states.
    public static let legendStates: [SessionState] = [.needsInput, .needsFeedback, .working]

    /// Context-menu action that turns DONE into IDLE (U03 R10).
    public static let markReviewedTitle = "Mark Reviewed"

    /// Mark Reviewed applies to DONE, background tasks or not (U03 R16, ADR-009 Am. 1).
    public static func canMarkReviewed(_ session: AgentSession) -> Bool {
        session.state == .needsFeedback
    }

    /// Still Working applies to DONE and IDLE: going to a DONE turn's window turns it IDLE (ADR-070 R-LIFE-2),
    /// usually just before the user notices the agent is not finished (U03 R12, owner 2026-11-27).
    public static func canMarkStillWorking(_ session: AgentSession) -> Bool {
        session.state == .needsFeedback || session.state == .idle
    }

    /// DONE with background tasks still running (U03 R14, ADR-009 Am. 1).
    public static func isDoneWithBackground(_ session: AgentSession) -> Bool {
        session.state == .needsFeedback && session.waitingOnBackground
    }

    /// The row dot pulses for WORKING and for DONE with background tasks (U03 R14, MOT-01).
    public static func dotPulses(_ session: AgentSession) -> Bool {
        session.state == .working || isDoneWithBackground(session)
    }

    /// Line 3 of a row: the state text, or "Done · Background running" (U03 R14, ADR-009 Am. 1).
    public static func stateText(_ session: AgentSession) -> String {
        isDoneWithBackground(session) ? "Done · Background running" : stateText(session.state)
    }

    /// Context-menu action that turns DONE back into WORKING until the next Stop (U03 R12, POL-04).
    public static let stillWorkingTitle = "Mark Still Working"   // owner 2026-12-01 (R-APP-035): the phone says the same
    /// Undo for a session marked Still Working (`.pen` S2, R-APP-035b).
    public static let notWorkingTitle = "Mark Not Working"

    public static func canMarkNotWorking(_ session: AgentSession) -> Bool {
        session.state == .working && session.markedStillWorking
    }

    public static func issueText(_ issue: BindingIssue) -> String {
        switch issue {
        case .accessibilityUnavailable: "Window access unavailable - opens app only"
        case .windowNotFound: "Window not found - opened app only"
        case .appNotRunning: "App not running"
        }
    }

    /// Line 2 of a session row: "Host App · Agent", or just "Agent" before a window is bound (U03 R1).
    public static func metaLine(_ session: AgentSession) -> String {
        let host = session.hostAppName ?? session.binding?.applicationName
        guard let host, !host.isEmpty else { return session.provider.displayName }
        return "\(host) · \(session.provider.displayName)"
    }

    /// Project mode row (U07 R2, U08 R3): "Agent · Host App" / captured window title.
    public static func projectRowTitle(_ session: AgentSession) -> String {
        let host = session.hostAppName ?? session.binding?.applicationName
        guard let host, !host.isEmpty else { return session.provider.displayName }
        return "\(session.provider.displayName) · \(host)"
    }

    public static func projectRowSubtitle(_ session: AgentSession) -> String {
        let title = session.binding?.capturedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.flatMap { $0.isEmpty ? nil : $0 } ?? session.label
    }

    /// Warning shown on line 3 instead of the state (U03 R2). While Accessibility is off every row
    /// warns, matching `.pen` frame `e4qze`.
    public static func rowIssue(_ session: AgentSession, accessibilityTrusted: Bool) -> BindingIssue? {
        session.bindingIssue ?? (accessibilityTrusted ? nil : .accessibilityUnavailable)
    }

    /// Sections shown in the expanded Rail: fixed order, empty ones hidden (HUD-04, U02 R3).
    public static func visibleSections(_ sections: [SessionSection]) -> [SessionSection] {
        sections.filter { $0.count > 0 }
    }
}
