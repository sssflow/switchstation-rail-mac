import Testing
@testable import SwitchStationCore

@Suite("Workspace liveness (R-APP-006)")
struct WorkspaceLivenessTests {
    @Test func oneMissedConnectKeepsWorkspaces() {
        var l = WorkspaceLiveness()
        #expect(l.tick(listening: false, processRunning: { false }, tracking: true) == .none)
        #expect(l.tick(listening: true, processRunning: { false }, tracking: true) == .none)
        #expect(l.misses == 0)
    }

    @Test func clearsAfterThreeMissesWithNoProcess() {
        var l = WorkspaceLiveness()
        for _ in 1..<WorkspaceLiveness.missesToClear {
            #expect(l.tick(listening: false, processRunning: { false }, tracking: true) == .none)
        }
        #expect(l.tick(listening: false, processRunning: { false }, tracking: true) == .clear)
    }

    @Test func runningProcessNeverClearsAndResyncsWhenTheSocketAnswers() {
        var l = WorkspaceLiveness()
        for _ in 0..<6 {
            #expect(l.tick(listening: false, processRunning: { true }, tracking: true) == .none)
        }
        #expect(l.tick(listening: true, processRunning: { true }, tracking: true) == .resync)
        #expect(l.tick(listening: true, processRunning: { true }, tracking: true) == .none)
    }

    @Test func resyncsAfterAClearWhenWorkspaceListensAgain() {
        var l = WorkspaceLiveness()
        for _ in 0..<WorkspaceLiveness.missesToClear { _ = l.tick(listening: false, processRunning: { false }, tracking: true) }
        // Cleared: nothing tracked any more, the socket stays quiet for a while.
        #expect(l.tick(listening: false, processRunning: { false }, tracking: false) == .none)
        #expect(l.tick(listening: true, processRunning: { true }, tracking: false) == .resync)
    }

    @Test func processIsAskedOnlyAfterEnoughMisses() {
        var l = WorkspaceLiveness()
        var asked = 0
        _ = l.tick(listening: false, processRunning: { asked += 1; return true }, tracking: true)
        _ = l.tick(listening: false, processRunning: { asked += 1; return true }, tracking: true)
        #expect(asked == 0)
    }

    @Test func nothingTrackedNothingToDo() {
        var l = WorkspaceLiveness()
        for _ in 0..<5 { #expect(l.tick(listening: false, processRunning: { false }, tracking: false) == .none) }
        #expect(l.tick(listening: true, processRunning: { false }, tracking: false) == .none)
    }

    @Test func helloOrGoodbyeResets() {
        var l = WorkspaceLiveness()
        for _ in 0..<4 { _ = l.tick(listening: false, processRunning: { true }, tracking: true) }
        l.reset()
        #expect(l.tick(listening: true, processRunning: { true }, tracking: true) == .none)
    }

    // Batch 122: a goodbye counts only from the Workspace that said hello (2026-11-27 incident).
    @Test func goodbyeFromTheHelloPIDClears() {
        var l = WorkspaceLiveness()
        l.hello(pid: 4242)
        #expect(l.goodbye(pid: 4242) == .clear)
        #expect(l.helloPID == nil)
    }

    @Test func goodbyeFromAnotherProcessIsIgnored() {
        var l = WorkspaceLiveness()
        l.hello(pid: 4242)
        #expect(l.goodbye(pid: 999) == .ignore)
        #expect(l.helloPID == 4242)
        #expect(l.tick(listening: true, processRunning: { true }, tracking: true) == .none)
    }

    @Test func goodbyeWithoutHelloIsVerifiedBySocket() {
        var l = WorkspaceLiveness()
        #expect(l.goodbye(pid: 999) == .verify)
        // The real Workspace still listens: catch up instead of dropping.
        #expect(l.tick(listening: true, processRunning: { true }, tracking: true) == .resync)
    }
}
