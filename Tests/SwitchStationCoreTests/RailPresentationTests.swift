import Foundation
import Testing
@testable import SwitchStationCore

/// U01–U03 view-model rules (HUD-02, HUD-04, HUD-05).
@Suite("RailPresentation")
struct RailPresentationTests {
    private func session(_ state: SessionState = .working, host: String? = nil, binding: WindowBinding? = nil,
                         issue: BindingIssue? = nil, provider: AgentProvider = .claude) -> AgentSession {
        var s = AgentSession(provider: provider, sourceSessionId: "s1", cwd: "/Users/me/code/proj",
                             label: "proj", state: state, now: Fixture.t0)
        s.hostAppName = host
        s.binding = binding
        s.bindingIssue = issue
        return s
    }

    // MARK: HUD-02 collapsed content (U01 AC-3/4/5)

    @Test func needsFeedbackBeforeWorking() {
        #expect(CollapsedRailContent(needsFeedback: 2, working: 5) == .indicators([
            .init(state: .needsFeedback, count: 2), .init(state: .working, count: 5),
        ]))
    }

    @Test func zeroCountIndicatorIsHidden() {
        #expect(CollapsedRailContent(needsFeedback: 0, working: 3) == .indicators([.init(state: .working, count: 3)]))
        #expect(CollapsedRailContent(needsFeedback: 1, working: 0) == .indicators([.init(state: .needsFeedback, count: 1)]))
    }

    @Test func needsInputComesFirst() {
        #expect(CollapsedRailContent(needsInput: 1, needsFeedback: 2, working: 5)
            == .indicators([.init(state: .needsInput, count: 1), .init(state: .needsFeedback, count: 2),
                            .init(state: .working, count: 5)]))
        #expect(CollapsedRailContent(needsInput: 2, needsFeedback: 0, working: 0)
            == .indicators([.init(state: .needsInput, count: 2)]))
    }

    @Test func neutralHandleWhenEmpty() {
        #expect(CollapsedRailContent(needsFeedback: 0, working: 0) == .neutralHandle)
    }

    @Test func fixedSlotsAlwaysHaveThreeInOrder() {
        // ADR-013: zeros stay as dimmed slots, so the collapsed Rail keeps its height.
        #expect(CollapsedRailContent.fixedSlots(needsInput: 0, needsFeedback: 0, working: 0) == .indicators([
            .init(state: .needsInput, count: 0), .init(state: .needsFeedback, count: 0), .init(state: .working, count: 0),
        ]))
        guard case .indicators(let items) = CollapsedRailContent.fixedSlots(needsInput: 2, needsFeedback: 0, working: 5) else {
            Issue.record("expected indicators"); return
        }
        #expect(items.map(\.state) == [.needsInput, .needsFeedback, .working])
        #expect(items.map(\.isEmpty) == [false, true, false])
        #expect(items.map(\.text) == ["2", "0", "5"])
    }

    @Test func countAbove99IsCapped() {
        #expect(RailPresentation.countText(99) == "99")
        #expect(RailPresentation.countText(100) == "99+")
    }

    // MARK: HUD-04 sections (U02 AC-3)

    @Test func emptySectionsHiddenOrderKept() {
        let make = { (sid: String, state: SessionState) in
            AgentSession(provider: .codex, sourceSessionId: sid, cwd: nil, label: sid, state: state, now: Fixture.t0)
        }
        let visible = RailPresentation.visibleSections(
            SessionOrdering.sections([make("w2", .working), make("n1", .needsFeedback), make("w1", .working)]))
        #expect(visible.map(\.state) == [.needsFeedback, .working])
        #expect(visible.map(\.count) == [1, 2])
    }

    // MARK: HUD-05 row text (U03 R1/R2)

    @Test func metaLineHostAndAgent() {
        #expect(RailPresentation.metaLine(session(host: "Cursor")) == "Cursor · Claude")
        #expect(RailPresentation.metaLine(session(binding: Fixture.binding("w", app: "Code"), provider: .codex)) == "Code · Codex")
    }

    @Test func metaLineAgentOnlyWithoutBinding() {
        #expect(RailPresentation.metaLine(session()) == "Claude")
    }

    @Test func rowIssuePrefersBindingIssue() {
        let s = session(issue: .windowNotFound)
        #expect(RailPresentation.rowIssue(s, accessibilityTrusted: true) == .windowNotFound)
        #expect(RailPresentation.rowIssue(s, accessibilityTrusted: false) == .windowNotFound)
    }

    @Test func everyRowWarnsWhileAccessibilityOff() {
        #expect(RailPresentation.rowIssue(session(), accessibilityTrusted: false) == .accessibilityUnavailable)
        #expect(RailPresentation.rowIssue(session(), accessibilityTrusted: true) == nil)
    }

    @Test func staticStringsMatchPen() {
        #expect(SessionState.allCases.map(RailPresentation.stateText).sorted() == ["Done", "Idle", "Waiting for you", "Working"])
        #expect(RailPresentation.sectionTitle(.needsInput) == "WAITING FOR YOU")
        #expect(RailPresentation.markReviewedTitle == "Mark Reviewed")
        #expect(RailPresentation.legendStates.map(RailPresentation.stateText) == ["Waiting for you", "Done", "Working"])
        #expect(RailPresentation.issueText(.windowNotFound) == "Window not found - opened app only")
        #expect(RailPresentation.issueText(.accessibilityUnavailable) == "Window access unavailable - opens app only")
        #expect(RailPresentation.issueText(.appNotRunning) == "App not running")
        #expect(RailPresentation.sectionTitle(.needsFeedback) == "DONE")
    }

    // MARK: project mode rows (U07 R2, U08 R3)

    @Test func projectRowTextIsAgentThenHostOverWindowTitle() {
        let bound = session(host: "Cursor", binding: Fixture.binding("main.swift — sde-studio"))
        #expect(RailPresentation.projectRowTitle(bound) == "Claude · Cursor")
        #expect(RailPresentation.projectRowSubtitle(bound) == "main.swift — sde-studio")
        let unbound = session()
        #expect(RailPresentation.projectRowTitle(unbound) == "Claude")
        #expect(RailPresentation.projectRowSubtitle(unbound) == "proj")
    }
}
