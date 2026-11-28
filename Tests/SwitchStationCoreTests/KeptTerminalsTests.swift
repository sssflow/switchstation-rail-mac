import Foundation
import Testing
@testable import SwitchStationCore

/// ADR-056 §6: columns held by the Session Host survive the old Workspace's goodbye.
@Suite struct KeptTerminalsTests {
    let a = UUID(), b = UUID()

    @Test func keptColumnsDoNotEndOnGoodbye() {
        var k = KeptTerminals()
        k.keep([a])
        #expect(k.ending([a, b]) == [b])
    }

    @Test func reportedAgainClearsTheHold() {
        var k = KeptTerminals()
        k.keep([a])
        k.seen([a])
        #expect(k.ending([a]) == [a])
        #expect(k.isEmpty)
    }

    @Test func neverBackEndsAfterTheHold() {
        var k = KeptTerminals()
        let t0 = Date()
        k.keep([a, b], now: t0)
        #expect(k.expired(now: t0.addingTimeInterval(30), live: []).isEmpty)
        let gone = k.expired(now: t0.addingTimeInterval(KeptTerminals.hold + 1), live: [b])
        #expect(gone == [a])     // b is live in a Workspace snapshot: never ended
        #expect(k.isEmpty)
    }

    /// Smoke 2026-11-18: `terminalsKept` read after `workspaceClosed` (separate connections) ended hosted agents.
    @Test func keptReadAfterTheCloseStillKeeps() {
        var k = KeptTerminals()
        let t0 = Date()
        k.closed([a, b], now: t0)
        k.keep([a], now: t0.addingTimeInterval(0.2))
        #expect(k.closedDue(now: t0.addingTimeInterval(1), live: []).isEmpty)       // still settling
        #expect(k.closedDue(now: t0.addingTimeInterval(KeptTerminals.settle), live: []) == [b])
        #expect(!k.isEmpty)      // a waits for the next Workspace
    }

    @Test func pendingWhileKeptOrSettling() {
        var k = KeptTerminals()
        let t0 = Date()
        k.closed([a], now: t0)
        k.keep([b], now: t0)
        #expect(k.pending(a) && k.pending(b))
        _ = k.closedDue(now: t0.addingTimeInterval(KeptTerminals.settle), live: [])
        #expect(!k.pending(a) && k.pending(b))
    }

    @Test func closedColumnReportedAgainDoesNotEnd() {
        var k = KeptTerminals()
        let t0 = Date()
        k.closed([a, b], now: t0)
        k.seen([a])
        #expect(k.closedDue(now: t0.addingTimeInterval(KeptTerminals.settle), live: [b]).isEmpty)
        #expect(k.isEmpty)
    }
}
