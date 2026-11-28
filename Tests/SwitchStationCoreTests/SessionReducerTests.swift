import Foundation
import Testing
@testable import SwitchStationCore

/// SES-03 - state reducer rules (dev plan §6: clean lifecycle, repeat prompts, duplicate events,
/// stop without previous prompt, session restart/resume) + spike findings F1/F4.
@Suite("SessionReducer")
struct SessionReducerTests {
    let reducer = SessionReducer(labelDeriver: Fixture.noGit)

    @Test func cleanLifecycle() {
        var s: [String: AgentSession] = [:]
        #expect(reducer.apply(Fixture.event(.sessionStart), binding: nil, to: &s, now: Fixture.t0) == .created)
        #expect(s[Fixture.id()]?.state == .idle)
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .working)
        reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsFeedback)
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .working)
        #expect(reducer.apply(Fixture.event(.sessionEnd), binding: nil, to: &s, now: Fixture.t0) == .removed)
        #expect(s.isEmpty)
    }

    @Test func newSessionGetsNextManualRank() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.sessionStart, "a"), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.sessionStart, "b"), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id("a")]?.manualRank == 0)
        #expect(s[Fixture.id("b")]?.manualRank == 1)
    }

    @Test func repeatPromptsStayWorking() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        let second = reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        #expect(second == .unchanged)
        #expect(s[Fixture.id()]?.state == .working)
        #expect(s.count == 1)
    }

    @Test func duplicateEventsDoNotCorruptState() {
        var s: [String: AgentSession] = [:]
        for _ in 0..<3 { reducer.apply(Fixture.event(.sessionStart), binding: nil, to: &s, now: Fixture.t0) }
        for _ in 0..<3 { reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: Fixture.t0) }
        #expect(s.count == 1)
        #expect(s[Fixture.id()]?.state == .needsFeedback)
        #expect(reducer.apply(Fixture.event(.sessionEnd), binding: nil, to: &s, now: Fixture.t0) == .removed)
        #expect(reducer.apply(Fixture.event(.sessionEnd), binding: nil, to: &s, now: Fixture.t0) == .ignoredUnknownSession)
    }

    @Test func stopWithoutPreviousPromptCreatesNeedsFeedback() {
        var s: [String: AgentSession] = [:]
        #expect(reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: Fixture.t0) == .created)
        #expect(s[Fixture.id()]?.state == .needsFeedback)
    }

    @Test func sessionEndForUnknownSessionIsNoOp() {
        // Spike F4: Codex sent SessionEnd for a session that never started.
        var s: [String: AgentSession] = [:]
        #expect(reducer.apply(Fixture.event(.sessionEnd), binding: nil, to: &s, now: Fixture.t0) == .ignoredUnknownSession)
        #expect(s.isEmpty)
    }

    @Test func resumeAfterFeedbackReturnsToIdle() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.sessionStart), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .idle)
    }

    @Test func sessionStartMidTurnKeepsWorkingAndBinding() {
        // Claude fires SessionStart(source=compact) during a turn.
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: Fixture.binding("A"), to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.sessionStart), binding: Fixture.binding("Other"), to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .working)
        #expect(s[Fixture.id()]?.binding?.capturedTitle == "A")
    }

    @Test func codexStartAndPromptBackToBack() {
        // Spike F1: Codex emits SessionStart and UserPromptSubmit ~9 ms apart on the first prompt.
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.sessionStart, provider: .codex, ms: 1000), binding: Fixture.binding("B"), to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.promptSubmitted, provider: .codex, ms: 1009), binding: Fixture.binding("B"), to: &s, now: Fixture.t0)
        #expect(s[Fixture.id("s1", .codex)]?.state == .working)
    }

    @Test func outOfOrderPacketIsDropped() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted, ms: 2000), binding: nil, to: &s, now: Fixture.t0)
        let late = reducer.apply(Fixture.event(.sessionStart, ms: 1990), binding: nil, to: &s, now: Fixture.t0)
        #expect(late == .ignoredOutOfOrder)
        #expect(s[Fixture.id()]?.state == .working)
        let lateEnd = reducer.apply(Fixture.event(.sessionEnd, ms: 1500), binding: nil, to: &s, now: Fixture.t0)
        #expect(lateEnd == .ignoredOutOfOrder)
        #expect(s.count == 1)
    }

    @Test func providersWithSameSessionIdAreDistinct() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted, "x", provider: .claude), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.stop, "x", provider: .codex), binding: nil, to: &s, now: Fixture.t0)
        #expect(s.count == 2)
        #expect(s[Fixture.id("x", .claude)]?.state == .working)
        #expect(s[Fixture.id("x", .codex)]?.state == .needsFeedback)
    }

    @Test func promptAlwaysRefreshesBinding() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.sessionStart), binding: Fixture.binding("A"), to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.promptSubmitted), binding: Fixture.binding("B", app: "Code"), to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.binding?.capturedTitle == "B")
        #expect(s[Fixture.id()]?.hostAppName == "Code")
    }

    @Test func failedCaptureKeepsPreviousBinding() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: Fixture.binding("A"), to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.binding?.capturedTitle == "A")
    }

    @Test func stopDoesNotRebind() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: Fixture.binding("A"), to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.stop), binding: Fixture.binding("Elsewhere"), to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.binding?.capturedTitle == "A")
    }

    /// A session first seen via Stop (already running when the app started) still gets a window.
    @Test func stopBindsSessionThatHasNoBinding() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.stop), binding: Fixture.binding("Host"), to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.binding?.capturedTitle == "Host")
        var t: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.stop, "x"), binding: nil, to: &t, now: Fixture.t0)
        reducer.apply(Fixture.event(.stop, "x"), binding: Fixture.binding("Later"), to: &t, now: Fixture.t0)
        #expect(t[Fixture.id("x")]?.binding?.capturedTitle == "Later")
    }

    @Test func updatedAtChangesOnlyOnStateChange() {
        var s: [String: AgentSession] = [:]
        let t1 = Fixture.t0.addingTimeInterval(10), t2 = Fixture.t0.addingTimeInterval(20)
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: t1)
        #expect(s[Fixture.id()]?.updatedAt == Fixture.t0)
        reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: t2)
        #expect(s[Fixture.id()]?.updatedAt == t2)
    }

    @Test func markDoneOnlyFromNeedsFeedback() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        #expect(reducer.markDone(Fixture.id(), in: &s, now: Fixture.t0) == false)
        #expect(s[Fixture.id()]?.state == .working)
        reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: Fixture.t0)
        #expect(reducer.markDone(Fixture.id(), in: &s, now: Fixture.t0))
        #expect(s[Fixture.id()]?.state == .idle)
    }

    // MARK: ADR-009 Am. 1 - background tasks → DONE + flag (SPIKE-08)

    @Test func stopWithBackgroundTaskIsDoneWithFlagUntilAgentReports() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.stop, bg: 1), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsFeedback)
        #expect(s[Fixture.id()]?.waitingOnBackground == true)
        #expect(RailPresentation.stateText(s[Fixture.id()]!) == "Done · Background running")
        #expect(RailPresentation.dotPulses(s[Fixture.id()]!))
        // Task done → Claude starts a turn by itself (F11) → Stop without tasks → DONE.
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.waitingOnBackground == false)
        reducer.apply(Fixture.event(.stop, bg: 0), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsFeedback)
        #expect(RailPresentation.stateText(s[Fixture.id()]!) == "Done")
        #expect(!RailPresentation.dotPulses(s[Fixture.id()]!))
    }

    @Test func markReviewedAndStillWorkingOnBackgroundDone() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted, "plain"), binding: nil, to: &s, now: Fixture.t0)
        #expect(!reducer.markDone(Fixture.id("plain"), in: &s, now: Fixture.t0))  // ordinary WORKING
        reducer.apply(Fixture.event(.stop, bg: 3), binding: nil, to: &s, now: Fixture.t0)  // first seen via Stop
        #expect(s[Fixture.id()]?.state == .needsFeedback)
        #expect(s[Fixture.id()]?.waitingOnBackground == true)
        #expect(reducer.markStillWorking(Fixture.id(), in: &s, now: Fixture.t0))
        #expect(s[Fixture.id()]?.state == .working)
        #expect(s[Fixture.id()]?.waitingOnBackground == false)
        #expect(RailPresentation.stateText(s[Fixture.id()]!) == "Working")
        reducer.apply(Fixture.event(.stop, bg: 1), binding: nil, to: &s, now: Fixture.t0)
        #expect(reducer.markDone(Fixture.id(), in: &s, now: Fixture.t0))
        #expect(s[Fixture.id()]?.state == .idle)
        #expect(s[Fixture.id()]?.waitingOnBackground == false)
    }

    @Test func stillWorkingNotWhileWaitingForInput() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.inputRequested), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsInput)
        #expect(!reducer.markStillWorking(Fixture.id(), in: &s, now: Fixture.t0))
        #expect(s[Fixture.id()]?.state == .needsInput)
    }

    @Test func backgroundCountChangeWhileDoneUpdatesFlag() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.stop, bg: 0), binding: nil, to: &s, now: Fixture.t0)
        #expect(reducer.apply(Fixture.event(.stop, bg: 2), binding: nil, to: &s, now: Fixture.t0) == .updated)
        #expect(s[Fixture.id()]?.waitingOnBackground == true)
    }

    // MARK: ADR-007 - project scope anchor (SPIKE-07)

    /// `/ws` is a plain folder holding two repos, like a multi-repo editor workspace.
    static let scoped: SessionReducer = {
        let repos: Set<String> = ["/ws/repo1", "/ws/repo2"]
        let exists: LabelDeriver.Exists = { repos.contains(($0 as NSString).deletingLastPathComponent) && $0.hasSuffix("/.git") }
        return SessionReducer(labelDeriver: LabelDeriver(exists: exists),
                              projectIdentity: ProjectIdentity(exists: exists, realpath: { $0 }))
    }()

    @Test func cdIntoSubRepoKeepsProjectAndLabel() {
        var s: [String: AgentSession] = [:]
        let r = Self.scoped
        r.apply(Fixture.event(.sessionStart, cwd: "/ws"), binding: nil, to: &s, now: Fixture.t0)
        r.apply(Fixture.event(.toolCompleted, cwd: "/ws/repo1"), binding: nil, to: &s, now: Fixture.t0)
        r.apply(Fixture.event(.stop, cwd: "/ws/repo2"), binding: nil, to: &s, now: Fixture.t0)
        let session = s[Fixture.id()]
        #expect(session?.projectKey == "/ws")
        #expect(session?.label == "ws")
        #expect(session?.scopeRoot == "/ws")
        #expect(session?.cwd == "/ws/repo2")
        #expect(session?.state == .needsFeedback)
    }

    @Test func projectDirWinsOverFirstCwd() {
        // App started while the agent was already inside a sub-repo: the launch directory still wins.
        var s: [String: AgentSession] = [:]
        Self.scoped.apply(Fixture.event(.stop, cwd: "/ws/repo2/src", projectDir: "/ws"), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.projectKey == "/ws")
    }

    @Test func withoutProjectDirFirstCwdAnchorsAtItsRepo() {
        var s: [String: AgentSession] = [:]
        let r = Self.scoped
        r.apply(Fixture.event(.promptSubmitted, provider: .codex, cwd: "/ws/repo1/src"), binding: nil, to: &s, now: Fixture.t0)
        r.apply(Fixture.event(.stop, provider: .codex, cwd: "/ws/repo2"), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id("s1", .codex)]?.projectKey == "/ws/repo1")
        #expect(s[Fixture.id("s1", .codex)]?.label == "repo1")
    }

    @Test func sessionFirstSeenWithoutCwdAnchorsOnFirstKnownDirectory() {
        var s: [String: AgentSession] = [:]
        let r = Self.scoped
        r.apply(Fixture.event(.sessionStart, cwd: nil), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.projectKey == nil)
        r.apply(Fixture.event(.promptSubmitted, cwd: "/ws/repo1", projectDir: "/ws"), binding: nil, to: &s, now: Fixture.t0)
        r.apply(Fixture.event(.stop, cwd: "/ws/repo2", projectDir: "/ws"), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.projectKey == "/ws")
    }

    // MARK: ADR-006 - NEEDS_INPUT (SPIKE-06)

    @Test func permissionRequestThenToolCompletedResumesWorking() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.inputRequested), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsInput)
        reducer.apply(Fixture.event(.toolCompleted), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .working)
        reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsFeedback)
    }

    // ADR-006 Am. 3 - a subagent / parallel tool finishing must not end a pending question.
    @Test func otherToolCompletionKeepsNeedsInput() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.inputRequested, key: "aaaaaaaaaaaaaaaa"), binding: nil, to: &s, now: Fixture.t0)
        #expect(reducer.apply(Fixture.event(.toolCompleted, key: "bbbbbbbbbbbbbbbb"), binding: nil, to: &s, now: Fixture.t0) == .unchanged)
        #expect(s[Fixture.id()]?.state == .needsInput)
        reducer.apply(Fixture.event(.toolCompleted, key: "aaaaaaaaaaaaaaaa"), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .working)
        #expect(s[Fixture.id()]?.pendingInputKey == nil)
    }

    @Test func missingKeyFallsBackToAnyToolCompletion() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.inputRequested), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.toolCompleted, key: "bbbbbbbbbbbbbbbb"), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .working)
        reducer.apply(Fixture.event(.inputRequested, key: "aaaaaaaaaaaaaaaa"), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.toolCompleted), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .working)
    }

    @Test func newerQuestionReplacesPendingKeyAndStopClearsIt() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.inputRequested, key: "aaaaaaaaaaaaaaaa"), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.inputRequested, key: "cccccccccccccccc"), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.toolCompleted, key: "aaaaaaaaaaaaaaaa"), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsInput)
        reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsFeedback)
        #expect(s[Fixture.id()]?.pendingInputKey == nil)
    }

    @Test func toolCompletedOutsideNeedsInputChangesNothing() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        #expect(reducer.apply(Fixture.event(.toolCompleted), binding: nil, to: &s, now: Fixture.t0) == .unchanged)
        #expect(s[Fixture.id()]?.state == .working)
        reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.toolCompleted), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsFeedback)
        reducer.apply(Fixture.event(.sessionStart), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.toolCompleted), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .idle)
    }

    @Test func rejectedPlanStaysNeedsInputUntilStop() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.promptSubmitted), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.inputRequested), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.stop), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsFeedback)
        #expect(reducer.markDone(Fixture.id(), in: &s, now: Fixture.t0))
    }

    @Test func needsInputCannotBeMarkedDone() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.inputRequested), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsInput)
        #expect(!reducer.markDone(Fixture.id(), in: &s, now: Fixture.t0))
    }

    @Test func sessionFirstSeenThroughToolIsWorking() {
        var s: [String: AgentSession] = [:]
        #expect(reducer.apply(Fixture.event(.toolCompleted), binding: nil, to: &s, now: Fixture.t0) == .created)
        #expect(s[Fixture.id()]?.state == .working)
    }

    @Test func sessionStartMidApprovalKeepsNeedsInput() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.inputRequested), binding: nil, to: &s, now: Fixture.t0)
        reducer.apply(Fixture.event(.sessionStart), binding: nil, to: &s, now: Fixture.t0)
        #expect(s[Fixture.id()]?.state == .needsInput)
    }

    @Test func lateToolCompletedIsDropped() {
        var s: [String: AgentSession] = [:]
        reducer.apply(Fixture.event(.inputRequested, ms: 200), binding: nil, to: &s, now: Fixture.t0)
        #expect(reducer.apply(Fixture.event(.toolCompleted, ms: 100), binding: nil, to: &s, now: Fixture.t0)
            == .ignoredOutOfOrder)
        #expect(s[Fixture.id()]?.state == .needsInput)
    }
}
