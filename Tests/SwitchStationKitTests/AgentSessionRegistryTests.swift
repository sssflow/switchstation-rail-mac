import Foundation
import Testing
@testable import SwitchStationKit

let asT0 = Date(timeIntervalSince1970: 1_800_000_000)
func asAt(_ s: TimeInterval) -> Date { asT0.addingTimeInterval(s) }
let asProject = UUID()

extension AgentSessionRegistry {
    @discardableResult
    mutating func start(_ psid: String, _ p: AgentSessionProvider = .claude, source: ProviderStartSource = .startup,
                        terminal: UUID?, pid: Int32? = nil, _ s: TimeInterval = 0) -> SwitchStationSessionID {
        apply(.providerStarted(provider: p, providerSessionID: psid, source: source, projectID: asProject,
                               terminalID: terminal, agentPID: pid, at: asAt(s)))!
    }
}

@Suite struct IdentityStability {
    @Test func stateChangesKeepID() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col, pid: 100)
        let before = r.session(id)
        let states: [AgentSessionRuntime.Attention] = [.working, .needsInput, .working, .needsFeedback, .idle]
        for i in 0..<100 {
            #expect(r.apply(.attention(provider: .claude, providerSessionID: "c-1", states[i % states.count])) == id)
            #expect(r.apply(.providerActivity(provider: .claude, providerSessionID: "c-1", projectID: asProject,
                                              terminalID: col, agentPID: 100, at: asAt(Double(i)))) == id)
        }
        #expect(r.records.count == 1)
        #expect(r.session(id)?.id == before?.id)
        #expect(r.session(id)?.providerSessionID == "c-1")
    }

    @Test func viewDetachAttachKeepsID() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col)
        #expect(r.apply(.viewDetached(terminalID: col)) == id)
        #expect(r.runtime[id]?.terminalAttached == false)
        #expect(r.session(id)?.isOpen == true)
        #expect(r.apply(.viewAttached(terminalID: col)) == id)
        #expect(r.runtime[id]?.terminalAttached == true)
        #expect(r.openSession(inTerminal: col)?.id == id)
    }

    @Test func clearKeepsIDWithLineage() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col, pid: 100)
        #expect(r.start("c-2", source: .clear, terminal: col, pid: 100, 5) == id)
        #expect(r.session(id)?.providerSessionID == "c-2")
        #expect(r.session(id)?.previousProviderSessionIDs == ["c-1"])
        #expect(r.session(provider: .claude, providerSessionID: "c-1")?.id == id)
    }

    @Test func compactKeepsID() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col)
        #expect(r.start("c-1", source: .compact, terminal: col, 5) == id)
        #expect(r.session(id)?.previousProviderSessionIDs == [])
    }

    @Test func samePIDNewProviderIDKeepsID() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col, pid: 100)
        #expect(r.start("c-2", source: .unknown, terminal: col, pid: 100, 5) == id)
    }

    @Test func newAgentInSameColumnIsNewSession() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let a = r.start("c-1", terminal: col, pid: 100)
        r.apply(.agentExited(provider: .claude, providerSessionID: "c-1", at: asAt(10)))
        let b = r.start("c-2", terminal: col, pid: 200, 20)
        #expect(a != b)
        #expect(r.session(a)?.endedAt == asAt(10))
        #expect(r.openSession(inTerminal: col)?.id == b)
    }

    @Test func newAgentWithoutExitEndsPrevious() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let a = r.start("c-1", terminal: col, pid: 100)
        let b = r.start("x-1", .codex, terminal: col, pid: 300, 20)
        #expect(a != b)
        #expect(r.session(a)?.endedAt == asAt(20))
        #expect(r.session(b)?.provider == .codex)
    }

    @Test func sessionEndHookDoesNotEnd() {
        var r = AgentSessionRegistry()
        let id = r.start("c-1", terminal: UUID())
        r.apply(.providerActivity(provider: .claude, providerSessionID: "c-1", projectID: asProject,
                                  terminalID: nil, agentPID: nil, at: asAt(9)))
        #expect(r.session(id)?.isOpen == true)
    }

    @Test func providerResumeSameIDReturnsSameSession() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col)
        r.apply(.terminalRuntimeEnded(terminalID: col, at: asAt(10)))
        #expect(r.session(id)?.isOpen == false)
        r.apply(.resumeIntent(terminalID: col, provider: .claude, providerSessionID: "c-1", at: asAt(100)))
        #expect(r.start("c-1", source: .resume, terminal: col, 101) == id)
        #expect(r.session(id)?.isOpen == true)
    }

    @Test func codexResumeWithNewIDLinksThroughIntent() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("x-1", .codex, terminal: col)
        r.apply(.terminalRuntimeEnded(terminalID: col, at: asAt(10)))
        r.apply(.resumeIntent(terminalID: col, provider: .codex, providerSessionID: "x-1", at: asAt(100)))
        #expect(r.start("x-2", .codex, source: .startup, terminal: col, 110) == id)
        #expect(r.session(id)?.previousProviderSessionIDs == ["x-1"])
        #expect(r.resumeIntents[col] == nil)
    }

    @Test func expiredResumeIntentGivesNewSession() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("x-1", .codex, terminal: col)
        r.apply(.terminalRuntimeEnded(terminalID: col, at: asAt(10)))
        r.apply(.resumeIntent(terminalID: col, provider: .codex, providerSessionID: "x-1", at: asAt(100)))
        #expect(r.start("x-2", .codex, terminal: col, 100 + AgentSessionRegistry.resumeIntentWindow + 1) != id)
    }

    @Test func resumeIntentForOtherProviderIgnored() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("x-1", .codex, terminal: col)
        r.apply(.terminalRuntimeEnded(terminalID: col, at: asAt(10)))
        r.apply(.resumeIntent(terminalID: col, provider: .codex, providerSessionID: "x-1", at: asAt(100)))
        #expect(r.start("c-9", .claude, terminal: col, 101) != id)
    }

    @Test func resumeInAnotherColumnMovesSession() {
        var r = AgentSessionRegistry()
        let colA = UUID(), colB = UUID()
        let id = r.start("c-1", terminal: colA, pid: 1)
        let other = r.start("c-7", terminal: colB, pid: 2, 5)
        // Owner types `claude --resume c-1` in column B while c-7 was there.
        #expect(r.start("c-1", source: .resume, terminal: colB, pid: 3, 10) == id)
        #expect(r.session(id)?.terminalRuntimeID == colB)
        #expect(r.session(other)?.isOpen == false)
        #expect(r.openSession(inTerminal: colA) == nil)
    }

    @Test func agentOutsideWorkspaceAndLateDiscovery() {
        var r = AgentSessionRegistry()
        // Rail launched mid-session: first packet is a prompt, no SessionStart seen.
        let id = r.apply(.providerActivity(provider: .codex, providerSessionID: "x-5", projectID: asProject,
                                           terminalID: nil, agentPID: nil, at: asAt(0)))!
        #expect(r.session(id)?.terminalRuntimeID == nil)
        #expect(r.runtime[id]?.terminalAttached == false)
        #expect(r.apply(.providerActivity(provider: .codex, providerSessionID: "x-5", projectID: asProject,
                                          terminalID: nil, agentPID: nil, at: asAt(1))) == id)
    }

    @Test func sameProviderIDDifferentProviderDoNotCollide() {
        var r = AgentSessionRegistry()
        let a = r.start("same", .claude, terminal: nil)
        let b = r.start("same", .codex, terminal: nil)
        #expect(a != b)
    }

    @Test func lineageIsBounded() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-0", terminal: col, pid: 1)
        for i in 1...40 { r.start("c-\(i)", source: .clear, terminal: col, pid: 1, Double(i)) }
        #expect(r.session(id)?.previousProviderSessionIDs.count == AgentSessionRecord.maxLineage)
        #expect(r.session(id)?.previousProviderSessionIDs.last == "c-39")
    }

    @Test func pruneKeepsMissionSessionsLonger() {
        var r = AgentSessionRegistry()
        let a = r.start("c-1", terminal: nil)
        let b = r.start("c-2", terminal: nil)
        r.apply(.bindMission(b, MissionBinding(missionID: "M-003", role: .coordinator)))
        r.apply(.agentExited(provider: .claude, providerSessionID: "c-1", at: asAt(0)))
        r.apply(.agentExited(provider: .claude, providerSessionID: "c-2", at: asAt(0)))
        r.prune(now: asAt(AgentSessionRegistry.endedRetention + 1))
        #expect(r.session(a) == nil)
        #expect(r.session(b) != nil)
        #expect(r.session(provider: .claude, providerSessionID: "c-1") == nil)
        r.prune(now: asAt(AgentSessionRegistry.missionRetention + 1))
        #expect(r.session(b) == nil)
    }
}

@Suite struct MissionBindingByID {
    @Test func bindingFollowsSessionAcrossRestartAndColumnMove() throws {
        let url = asTempDir().appendingPathComponent("agent-sessions.json")
        var r = AgentSessionRegistry()
        let colA = UUID(), colB = UUID()
        r.start("c-1", terminal: colA, pid: 1)
        // Workspace "Create & Hand to Claude" knows only the column; resolve it to the session once.
        let id = try #require(r.openSession(inTerminal: colA)?.id)
        r.apply(.bindMission(id, MissionBinding(missionID: "M-003", role: .coordinator)))
        try AgentSessionStore.Writer.acquire(url).save(r)

        // App restart: column A's PTY is gone, the owner resumes in column B.
        var (r2, outcome) = try AgentSessionStore.read(url)
        #expect(outcome == .loaded)
        r2.apply(.terminalRuntimeEnded(terminalID: colA, at: asAt(50)))
        #expect(r2.start("c-1", source: .resume, terminal: colB, pid: 9, 60) == id)
        #expect(r2.session(id)?.missionBinding?.missionID == "M-003")
        #expect(r2.openSession(inTerminal: colB)?.missionBinding?.role == .coordinator)
    }
}

@Suite struct HarnessOptional {
    @Test func noHarnessGivesNilProjection() {
        var r = AgentSessionRegistry()
        let id = r.start("c-1", terminal: UUID())
        let dir = asTempDir().appendingPathComponent("_local/sessions")
        #expect(HarnessProjectionReader.read(sessionsDir: dir, record: r.session(id)!) == nil)
        #expect(r.session(id)?.isOpen == true)
    }

    @Test func harnessRecordProjects() throws {
        let dir = asTempDir().appendingPathComponent("_local/sessions")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"session_id":"c-1","user":"alice","lane":"app","ended":null}"#
            .write(to: dir.appendingPathComponent("c-1.json"), atomically: true, encoding: .utf8)
        // Lifecycle sidecars share the folder and are not records.
        try "{}".write(to: dir.appendingPathComponent("c-1.end.json"), atomically: true, encoding: .utf8)
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col, pid: 1)
        r.start("c-2", source: .clear, terminal: col, pid: 1, 5)
        let p = HarnessProjectionReader.read(sessionsDir: dir, record: r.session(id)!)
        #expect(p == HarnessProjection(lane: "app", user: "alice", ended: false))
    }

    @Test func pathLikeProviderIDRejected() {
        let dir = asTempDir()
        #expect(HarnessProjectionReader.read(sessionsDir: dir, providerSessionID: "../../etc/passwd") == nil)
        #expect(HarnessProjectionReader.read(sessionsDir: dir, providerSessionID: "") == nil)
    }

    @Test func mismatchedRecordIgnored() throws {
        let dir = asTempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"session_id":"other","lane":"app"}"#.write(to: dir.appendingPathComponent("c-1.json"), atomically: true, encoding: .utf8)
        #expect(HarnessProjectionReader.read(sessionsDir: dir, providerSessionID: "c-1") == nil)
    }
}

func asTempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("s1-spike-\(UUID())")
}
