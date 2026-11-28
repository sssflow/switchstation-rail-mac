import Foundation
import SwitchStationKit
import Testing
@testable import SwitchStationCore

/// Regressions from the independent adversarial review of Remote R2 (2026-11-17), one per finding.
@MainActor
@Suite("AgentSession R2 review")
struct AgentSessionReviewR2Tests {
    let project = UUID()
    let colA = UUID()
    let colB = UUID()
    let daemon = AgentProcess.Info(pid: 4242, name: "codex", hasTerminal: false)
    let claudeProc = AgentProcess.Info(pid: 77, name: "claude", hasTerminal: true)

    private func url() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("rv-\(UUID())/agent-sessions.json") }
    private func ev(_ name: String, _ sid: String, src: String? = nil, p: AgentProvider = .claude, tid: UUID? = nil) -> AgentEvent {
        AgentEvent(provider: p, eventType: AgentEventType(hookEventName: name)!, sessionId: sid, cwd: nil,
                   timestamp: Date(), startSource: src, terminalID: tid)
    }

    /// HIGH 1: the shared Codex daemon pid never merges two conversations (outside Workspace or in one column).
    @Test func codexDaemonPidNeverMerges() {
        let hub = AgentSessionHub(url: url())
        hub.ingest(ev("SessionStart", "x-1", src: "startup", p: .codex), projectID: project, terminalID: nil, agent: daemon)
        hub.ingest(ev("SessionStart", "y-1", src: "startup", p: .codex), projectID: project, terminalID: nil, agent: daemon)
        #expect(hub.id(provider: .codex, sessionID: "x-1") != hub.id(provider: .codex, sessionID: "y-1"))
        hub.ingest(ev("SessionStart", "x-2", src: "startup", p: .codex), projectID: project, terminalID: colA, agent: daemon)
        hub.ingest(ev("SessionStart", "x-3", src: "startup", p: .codex), projectID: project, terminalID: colA, agent: daemon)
        #expect(hub.id(provider: .codex, sessionID: "x-2") != hub.id(provider: .codex, sessionID: "x-3"))
        #expect(AgentSessionFeed.trustedAgent(daemon) == nil)
        #expect(AgentSessionFeed.trustedAgent(claudeProc) == claudeProc)
    }

    /// HIGH 2: activity reopens a spuriously ended session, so Mission binding and capabilities come back.
    @Test func activityReopensEndedSession() throws {
        let hub = AgentSessionHub(url: url())
        hub.ingest(ev("SessionStart", "c-1", src: "startup"), projectID: project, terminalID: colA, agent: claudeProc)
        hub.terminalsEnded([colA])
        hub.ingest(ev("UserPromptSubmit", "c-1"), projectID: project, terminalID: colA, agent: claudeProc)
        let id = try #require(hub.id(provider: .claude, sessionID: "c-1"))
        #expect(hub.registry.session(id)?.isOpen == true)
        hub.bindMission(terminalID: colA, binding: MissionBinding(missionID: "M-001", role: .coordinator))
        #expect(hub.registry.session(id)?.missionBinding != nil)
    }

    /// HIGH 2 guard: a late packet of a replaced agent never evicts the agent now in its column.
    @Test func latePacketOfReplacedAgentDoesNotEvict() throws {
        let hub = AgentSessionHub(url: url())
        hub.ingest(ev("SessionStart", "c-1", src: "startup"), projectID: project, terminalID: colA, agent: claudeProc)
        hub.ingest(ev("SessionStart", "c-2", src: "startup"), projectID: project, terminalID: colA,
                   agent: AgentProcess.Info(pid: 88, name: "claude", hasTerminal: true))
        hub.ingest(ev("Stop", "c-1"), projectID: project, terminalID: colA, agent: claudeProc)
        let old = try #require(hub.id(provider: .claude, sessionID: "c-1"))
        let new = try #require(hub.id(provider: .claude, sessionID: "c-2"))
        #expect(hub.registry.session(old)?.isOpen == false)
        #expect(hub.registry.openSession(inTerminal: colA)?.id == new)
    }

    /// MED 1: a lost binding ends only that session, never the agent that now runs in the column.
    @Test func lostBindingEndsOnlyItsOwnSession() throws {
        let hub = AgentSessionHub(url: url())
        hub.ingest(ev("SessionStart", "x-1", src: "startup", p: .codex), projectID: project, terminalID: colA, agent: daemon)
        hub.ingest(ev("SessionStart", "c-1", src: "startup"), projectID: project, terminalID: colA, agent: claudeProc)
        hub.sessionsLost(["codex:x-1"])
        let c = try #require(hub.id(provider: .claude, sessionID: "c-1"))
        #expect(hub.registry.session(c)?.isOpen == true)
    }

    /// MED 2: a hook's column hint counts only for Claude and only for a column open in Workspace.
    @Test func inheritedTerminalHintIsIgnored() {
        let codex = ev("Stop", "x-1", p: .codex, tid: colA)
        #expect(AgentSessionFeed.trustedTerminal(codex, openColumns: [colA]) == nil)
        let stale = ev("Stop", "c-1", tid: colA)
        #expect(AgentSessionFeed.trustedTerminal(stale, openColumns: [colB]) == nil)
        #expect(AgentSessionFeed.trustedTerminal(stale, openColumns: [colA]) == colA)
    }

    /// LOW: a later agent in the badge column does not inherit the coordinator's Mission.
    @Test func missionStaysWithTheFirstAgentOfTheColumn() throws {
        let hub = AgentSessionHub(url: url())
        let binding = MissionBinding(missionID: "M-003", role: .coordinator)
        hub.ingest(ev("SessionStart", "c-1", src: "startup"), projectID: project, terminalID: colA, agent: claudeProc)
        hub.bindMission(terminalID: colA, binding: binding)
        hub.ingest(ev("SessionStart", "c-2", src: "startup"), projectID: project, terminalID: colA,
                   agent: AgentProcess.Info(pid: 88, name: "claude", hasTerminal: true))
        hub.bindMission(terminalID: colA, binding: binding)
        #expect(hub.registry.session(try #require(hub.id(provider: .claude, sessionID: "c-1")))?.missionBinding == binding)
        #expect(hub.registry.session(try #require(hub.id(provider: .claude, sessionID: "c-2")))?.missionBinding == nil)
    }

    /// LOW: resume ids from IPC use the alphabet Workspace types; anything else is dropped.
    @Test func resumeIDsAreValidated() {
        let hub = AgentSessionHub(url: url())
        hub.resumeIntent(terminalID: colA, provider: "claude", sessionID: "bad id\n")
        hub.resumeIntent(terminalID: colA, provider: "claude", sessionID: "short")
        #expect(hub.registry.resumeIntents.isEmpty)
        hub.resumeIntent(terminalID: colA, provider: "claude", sessionID: "4f1c2a9e-0000-4000-8000-000000000001")
        #expect(hub.registry.resumeIntents[colA] != nil)
    }
}
