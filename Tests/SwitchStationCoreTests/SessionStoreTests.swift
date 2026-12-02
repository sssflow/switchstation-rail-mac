import Foundation
import Testing
@testable import SwitchStationCore

/// SES-02 store operations + PRI-03 ordering (logic only; UI wiring is Batch 4b).
@Suite("SessionStore") @MainActor
struct SessionStoreTests {
    let clock = TestClock()
    let store: SessionStore

    init() {
        let clock = self.clock
        store = SessionStore(reducer: SessionReducer(labelDeriver: Fixture.noGit), clock: { clock.now })
    }

    @Test func aggregateCounts() {
        // PRD scenario A: 4 working, then 2 stop.
        for i in 1...4 { store.apply(Fixture.event(.promptSubmitted, "s\(i)")) }
        #expect(store.workingCount == 4)
        #expect(store.needsFeedbackCount == 0)
        store.apply(Fixture.event(.stop, "s1"))
        store.apply(Fixture.event(.stop, "s2"))
        #expect(store.workingCount == 2)
        #expect(store.needsFeedbackCount == 2)
    }

    @Test func sectionsInFixedOrderWithCounts() {
        store.apply(Fixture.event(.sessionStart, "idle"))
        store.apply(Fixture.event(.promptSubmitted, "work"))
        store.apply(Fixture.event(.stop, "need"))
        store.apply(Fixture.event(.inputRequested, "ask"))
        let sections = store.sections
        #expect(sections.map(\.state) == [.needsInput, .needsFeedback, .working, .idle])
        #expect(sections.map(\.count) == [1, 1, 1, 1])
        #expect(store.needsInputCount == 1)
    }

    // MARK: POL-03 drag order (ADR-008)

    private func ids(_ sids: String...) -> [String] { sids.map { Fixture.id($0) } }

    @Test func newSessionsGoLastInTheirSection() {
        for sid in ["a", "b", "c"] { store.apply(Fixture.event(.stop, sid)); clock.advance(1) }
        #expect(store.ordered.map(\.sourceSessionId) == ["a", "b", "c"])
        // An update does not reorder (no more "most recent first").
        store.apply(Fixture.event(.stop, "a"))
        #expect(store.ordered.map(\.sourceSessionId) == ["a", "b", "c"])
    }

    @Test func stateRankBeatsDragOrder() {
        store.apply(Fixture.event(.promptSubmitted, "work"))
        store.apply(Fixture.event(.stop, "need"))
        #expect(store.ordered.map(\.sourceSessionId) == ["need", "work"])
    }

    @Test func moveToTopMiddleAndEnd() {
        for sid in ["a", "b", "c"] { store.apply(Fixture.event(.stop, sid)) }
        store.move(Fixture.id("c"), to: 0, in: ids("a", "b", "c"))
        #expect(store.ordered.map(\.sourceSessionId) == ["c", "a", "b"])
        store.move(Fixture.id("c"), to: 2, in: ids("c", "a", "b"))
        #expect(store.ordered.map(\.sourceSessionId) == ["a", "c", "b"])
        store.move(Fixture.id("a"), to: 3, in: ids("a", "c", "b"))
        #expect(store.ordered.map(\.sourceSessionId) == ["c", "b", "a"])
    }

    @Test func moveKeepsOtherGroupsAndIgnoresUnknownIds() {
        for sid in ["a", "b"] { store.apply(Fixture.event(.stop, sid)) }
        store.apply(Fixture.event(.promptSubmitted, "w"))
        let before = store.sessions
        store.move("nope", to: 0, in: ids("a", "b"))
        store.move(Fixture.id("w"), to: 0, in: ids("a", "b"))  // not in the group
        store.move(Fixture.id("a"), to: 1, in: ids("a", "b"))  // same slot
        #expect(store.sessions.mapValues(\.manualRank) == before.mapValues(\.manualRank))
        store.move(Fixture.id("b"), to: 0, in: ids("a", "b"))
        #expect(store.ordered.map(\.sourceSessionId) == ["b", "a", "w"])
        #expect(store.sessions[Fixture.id("w")]?.manualRank == before[Fixture.id("w")]?.manualRank)
    }

    @Test func stillWorkingUntilNextStop() {
        store.apply(Fixture.event(.stop))
        let id = Fixture.id()
        #expect(store.markStillWorking(id))
        #expect(store.sessions[id]?.state == .working)
        #expect(!store.markStillWorking(id))  // already WORKING
        store.apply(Fixture.event(.stop))
        #expect(store.sessions[id]?.state == .needsFeedback)
        // Seen DONE turns IDLE (ADR-070 R-LIFE-2); Still Working still applies there.
        #expect(store.markDone(id))
        #expect(RailPresentation.canMarkStillWorking(store.sessions[id]!))
        #expect(store.markStillWorking(id))
        #expect(store.sessions[id]?.state == .working)
        store.apply(Fixture.event(.stop))
        #expect(store.sessions[id]?.state == .needsFeedback)
        #expect(RailPresentation.stillWorkingTitle == "Mark Still Working")
    }

    @Test func reorderedSlots() {
        #expect(SessionOrdering.reordered(["a", "b", "c"], moving: "a", to: 3) == ["b", "c", "a"])
        #expect(SessionOrdering.reordered(["a", "b", "c"], moving: "c", to: 1) == ["a", "c", "b"])
        #expect(SessionOrdering.reordered(["a", "b", "c"], moving: "b", to: 2) == ["a", "b", "c"])
        #expect(SessionOrdering.reordered(["a"], moving: "x", to: 0) == nil)
    }

    @Test func removeThenNewEventRecreates() {
        store.apply(Fixture.event(.stop))
        store.remove(Fixture.id())
        #expect(store.sessions.isEmpty)
        store.apply(Fixture.event(.promptSubmitted))
        #expect(store.sessions[Fixture.id()]?.state == .working)
    }

    @Test func markDoneAndReset() {
        store.apply(Fixture.event(.stop, "a"))
        store.apply(Fixture.event(.promptSubmitted, "b"))
        #expect(store.markDone(Fixture.id("a")))
        #expect(store.sessions[Fixture.id("a")]?.state == .idle)
        store.reset()
        #expect(store.sessions.isEmpty)
        #expect(store.workingCount == 0)
    }

    @Test func sixteenSessions() {
        for i in 0..<16 { store.apply(Fixture.event(i % 2 == 0 ? .promptSubmitted : .stop, "s\(i)")) }
        #expect(store.sessions.count == 16)
        #expect(store.workingCount == 8)
        #expect(store.needsFeedbackCount == 8)
    }

    /// QA-05 / U02 R4: granting Accessibility again clears every AX warning (other issues stay).
    @Test func regrantClearsAccessibilityIssues() {
        store.apply(Fixture.event(.promptSubmitted, "bound"), binding: Fixture.binding("repo — Code"))
        store.apply(Fixture.event(.promptSubmitted, "blind"),
                    binding: WindowBinding(bundleIdentifier: "x", applicationName: "Code", pid: 1, capturedTitle: nil,
                                           capturedFrame: nil, windowRef: nil, capturedAt: Fixture.t0))
        store.apply(Fixture.event(.promptSubmitted, "gone"), binding: Fixture.binding("old"))
        store.setBindingIssue(.accessibilityUnavailable, for: Fixture.id("bound"))
        store.setBindingIssue(.accessibilityUnavailable, for: Fixture.id("blind"))
        store.setBindingIssue(.windowNotFound, for: Fixture.id("gone"))
        store.clearAccessibilityIssues()
        #expect(store.sessions[Fixture.id("bound")]?.bindingIssue == nil)
        #expect(store.sessions[Fixture.id("blind")]?.bindingIssue == nil)
        #expect(store.sessions[Fixture.id("gone")]?.bindingIssue == .windowNotFound)
    }
}
