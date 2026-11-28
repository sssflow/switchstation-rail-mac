import Foundation
import Testing
@testable import SwitchStationKit

/// Regressions from the independent adversarial review (2026-11-17), one per finding.
@Suite struct ReviewFindings {
    @Test func f1_resumeIntentConsumedByExactResume() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col, pid: 1)
        r.apply(.terminalRuntimeEnded(terminalID: col, at: asAt(10)))
        r.apply(.resumeIntent(terminalID: col, provider: .claude, providerSessionID: "c-1", at: asAt(100)))
        #expect(r.start("c-1", source: .resume, terminal: col, pid: 2, 101) == id)
        #expect(r.resumeIntents[col] == nil)
        r.apply(.agentExited(provider: .claude, providerSessionID: "c-1", at: asAt(150)))
        #expect(r.start("c-9", source: .startup, terminal: col, pid: 3, 200) != id)
    }

    @Test func f1_intentIgnoredWhenSessionOpenElsewhere() {
        var r = AgentSessionRegistry()
        let colA = UUID(), colB = UUID()
        let id = r.start("x-1", .codex, terminal: colA, pid: 1)
        r.apply(.resumeIntent(terminalID: colB, provider: .codex, providerSessionID: "x-1", at: asAt(5)))
        #expect(r.start("x-2", .codex, terminal: colB, pid: 2, 6) != id)
        #expect(r.session(id)?.terminalRuntimeID == colA)
        #expect(r.session(id)?.isOpen == true)
    }

    @Test func f2_inAppResumeOfUnseenConversationIsNotMerged() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col, pid: 100)
        let other = r.start("c-old", source: .resume, terminal: col, pid: 100, 5)
        #expect(other != id)
        #expect(r.session(id)?.isOpen == false)
    }

    @Test func f3_clearOutsideWorkspaceKeepsIDBySamePID() {
        var r = AgentSessionRegistry()
        let id = r.start("c-1", terminal: nil, pid: 100)
        #expect(r.start("c-2", source: .clear, terminal: nil, pid: 100, 5) == id)
        // Without a pid there is nothing to trust outside Workspace.
        #expect(r.start("c-3", source: .clear, terminal: nil, pid: nil, 6) != id)
    }

    @Test func f6_reopenInOwnColumnEndsOccupant() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let a = r.start("c-1", terminal: col, pid: 1)
        r.apply(.agentExited(provider: .claude, providerSessionID: "c-1", at: asAt(10)))
        let b = r.start("c-2", terminal: col, pid: 2, 20)
        #expect(r.start("c-1", source: .resume, terminal: col, pid: 3, 30) == a)
        #expect(r.session(b)?.isOpen == false)
        r.apply(.terminalRuntimeEnded(terminalID: col, at: asAt(40)))
        #expect(r.records.values.allSatisfy { !$0.isOpen })
    }

    @Test func f6_staleOpenSessionEndsAndIsPruned() {
        var r = AgentSessionRegistry()
        let id = r.start("c-1", terminal: nil, pid: 1)
        r.prune(now: asAt(AgentSessionRegistry.staleOpen + 1))
        #expect(r.session(id)?.endedAt == asAt(0))
        r.prune(now: asAt(AgentSessionRegistry.endedRetention + 1))
        #expect(r.session(id) == nil)
    }

    @Test func f7_trimmedLineageResolvesSameBeforeAndAfterRestart() throws {
        var r = AgentSessionRegistry()
        let col = UUID()
        r.start("c-0", terminal: col, pid: 1)
        for i in 1...20 { r.start("c-\(i)", source: .clear, terminal: col, pid: 1, Double(i)) }
        let url = asTempDir().appendingPathComponent("agent-sessions.json")
        try AgentSessionStore.Writer.acquire(url).save(r)
        let (back, _) = try AgentSessionStore.read(url)
        for i in 0...20 {
            #expect(r.session(provider: .claude, providerSessionID: "c-\(i)")?.id
                    == back.session(provider: .claude, providerSessionID: "c-\(i)")?.id, "c-\(i)")
        }
        #expect(r.session(provider: .claude, providerSessionID: "c-0") == nil)
    }

    @Test func harnessEndedFalseIsNotEnded() throws {
        let dir = asTempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"session_id":"c-1","ended":false}"#.write(to: dir.appendingPathComponent("c-1.json"), atomically: true, encoding: .utf8)
        #expect(HarnessProjectionReader.read(sessionsDir: dir, providerSessionID: "c-1")?.ended == false)
    }
}

/// Persist only durable changes: hook traffic must not touch the disk on every packet.
@Suite struct DurableRevision {
    @Test func attentionAndFrequentActivityDoNotBump() {
        var r = AgentSessionRegistry()
        let col = UUID()
        r.start("c-1", terminal: col, pid: 1)
        let rev = r.durableRevision
        for i in 0..<200 {
            r.apply(.attention(provider: .claude, providerSessionID: "c-1", i % 2 == 0 ? .working : .needsInput))
            r.apply(.providerActivity(provider: .claude, providerSessionID: "c-1", projectID: asProject,
                                      terminalID: col, agentPID: 1, at: asAt(Double(i))))
            r.apply(.viewDetached(terminalID: col)); r.apply(.viewAttached(terminalID: col))
        }
        #expect(r.durableRevision == rev)
        r.apply(.providerActivity(provider: .claude, providerSessionID: "c-1", projectID: asProject,
                                  terminalID: col, agentPID: 1, at: asAt(AgentSessionRegistry.lastSeenPersistInterval)))
        #expect(r.durableRevision == rev + 1)
    }

    @Test func identityChangesBump() {
        var r = AgentSessionRegistry()
        let col = UUID()
        var rev = r.durableRevision
        func bumped() -> Bool { defer { rev = r.durableRevision }; return r.durableRevision > rev }
        let id = r.start("c-1", terminal: col, pid: 1); #expect(bumped())
        r.start("c-2", source: .clear, terminal: col, pid: 1, 1); #expect(bumped())
        r.apply(.bindMission(id, MissionBinding(missionID: "M-1"))); #expect(bumped())
        r.apply(.bindMission(id, MissionBinding(missionID: "M-1"))); #expect(!bumped())
        r.apply(.terminalRuntimeEnded(terminalID: col, at: asAt(2))); #expect(bumped())
        r.apply(.resumeIntent(terminalID: col, provider: .claude, providerSessionID: "c-2", at: asAt(3))); #expect(bumped())
        r.start("c-2", source: .resume, terminal: col, pid: 2, 4); #expect(bumped())
    }
}
