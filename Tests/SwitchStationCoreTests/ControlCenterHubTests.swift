import Foundation
import SwitchStationKit
import Testing
@testable import SwitchStationCore

/// U24 Control Center (ADR-055): the Core's session list and its answers to client actions.
@MainActor
@Suite("Control Center hub")
struct ControlCenterHubTests {
    let project = UUID()
    let column = UUID()
    let proc = AgentProcess.Info(pid: 77, name: "claude", hasTerminal: true)

    private func hub(harness: (events: String, end: String?)? = nil) throws -> AgentSessionHub {
        let h = AgentSessionHub(url: FileManager.default.temporaryDirectory.appendingPathComponent("cc-\(UUID())/agent-sessions.json"))
        if let harness {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("cc-root-\(UUID())")
            let dir = root.appendingPathComponent("_local/sessions")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: root.appendingPathComponent(".harness"), withIntermediateDirectories: true)
            try #"{"sessions_dir":"_local/sessions"}"#.write(to: root.appendingPathComponent(".harness/harness.json"), atomically: true, encoding: .utf8)
            try #"{"session_id":"c-1","lane":"app","ended":null}"#.write(to: dir.appendingPathComponent("c-1.json"), atomically: true, encoding: .utf8)
            try harness.events.write(to: dir.appendingPathComponent("c-1.events.jsonl"), atomically: true, encoding: .utf8)
            if let end = harness.end { try end.write(to: dir.appendingPathComponent("c-1.end.json"), atomically: true, encoding: .utf8) }
            let p = project
            h.projectRoot = { $0 == p ? root.path : nil }
        }
        return h
    }

    private func start(_ h: AgentSessionHub, _ state: SessionState = .needsFeedback) -> SwitchStationSessionID {
        h.ingest(AgentEvent(provider: .claude, eventType: .sessionStart, sessionId: "c-1", cwd: nil, timestamp: Date(), startSource: "startup"),
                 projectID: project, terminalID: column, agent: proc)
        h.attention(provider: .claude, sessionID: "c-1", state: state)
        return h.id(provider: .claude, sessionID: "c-1")!
    }

    @Test func listCarriesLifecycleAndCapabilities() throws {
        let h = try hub(harness: (#"{"v":1,"ts":"2026-11-17T10:00:00+00:00","event":"finalization_completed"}"#, #"{"commits":[{"repo":".","sha":"abc1234"}],"push":"pushed"}"#))
        let id = start(h)
        let s = try #require(h.controlSessions().first { $0.id == id })
        #expect(s.lifecycle?.phase == .finalized)
        #expect(s.lifecycle?.commits == 1)
        #expect(s.capabilities.compact && !s.capabilities.endSession)
        #expect(s.terminalID == column && s.projectID == project)
    }

    /// R-APP-035: Still Working from Workspace / a phone marks the Rail session, only when Done / idle.
    @Test func stillWorkingMarksTheRailSession() throws {
        let h = try hub()
        let id = start(h)
        let store = SessionStore(reducer: SessionReducer(labelDeriver: Fixture.noGit))
        _ = store.apply(AgentEvent(provider: .claude, eventType: .sessionStart, sessionId: "c-1", cwd: "/tmp", timestamp: Date(), startSource: "startup"))
        _ = store.apply(AgentEvent(provider: .claude, eventType: .stop, sessionId: "c-1", cwd: "/tmp", timestamp: Date()))
        let req = ControlRequest(sessionID: id, action: .stillWorking)
        #expect(h.handle(req) == .failed(.unsupported("stillWorking")))
        #expect(h.stillWorking(req, sessions: store.sessions) { store.markStillWorking($0) } == .applied)
        #expect(store.sessions.values.first?.state == .working)
        // Already working: nothing to mark.
        #expect(h.stillWorking(req, sessions: store.sessions) { store.markStillWorking($0) } == .failed(.unsupported("stillWorking")))
        #expect(h.stillWorking(ControlRequest(sessionID: SwitchStationSessionID(), action: .stillWorking), sessions: store.sessions) { _ in true }
                == .failed(.sessionNotFound))
    }

    /// R-APP-035b: the mark reaches clients, Mark Not Working undoes it, a real turn clears it.
    @Test func notWorkingUndoesTheMark() throws {
        let h = try hub()
        let id = start(h)
        let store = SessionStore(reducer: SessionReducer(labelDeriver: Fixture.noGit))
        _ = store.apply(AgentEvent(provider: .claude, eventType: .sessionStart, sessionId: "c-1", cwd: "/tmp", timestamp: Date(), startSource: "startup"))
        _ = store.apply(AgentEvent(provider: .claude, eventType: .stop, sessionId: "c-1", cwd: "/tmp", timestamp: Date()))
        let undo = ControlRequest(sessionID: id, action: .notWorking)
        #expect(h.stillWorking(undo, sessions: store.sessions) { store.markNotWorking($0) } == .failed(.unsupported("notWorking")))   // not marked
        #expect(store.toggleStillWorking("claude:c-1"))
        let marked = try #require(store.sessions["claude:c-1"])
        #expect(marked.state == .working && marked.markedStillWorking)
        h.marked(provider: .claude, sessionID: "c-1", true)
        #expect(h.controlSessions().first { $0.id == id }?.markedStillWorking == true)
        #expect(h.stillWorking(undo, sessions: store.sessions) { store.markNotWorking($0) } == .applied)
        #expect(store.sessions["claude:c-1"]?.state == .needsFeedback && store.sessions["claude:c-1"]?.markedStillWorking == false)
        // A real prompt replaces the mark.
        _ = store.markStillWorking("claude:c-1")
        _ = store.apply(AgentEvent(provider: .claude, eventType: .promptSubmitted, sessionId: "c-1", cwd: "/tmp", timestamp: Date()))
        #expect(store.sessions["claude:c-1"]?.state == .working && store.sessions["claude:c-1"]?.markedStillWorking == false)
        #expect(!store.markNotWorking("claude:c-1"))
    }

    /// R-MOB-69: Mark Reviewed from Workspace / a phone, like the Rail's own item: Done → idle, nothing else.
    @Test func reviewedMarksADoneSessionIdle() throws {
        let h = try hub()
        let id = start(h)
        let store = SessionStore(reducer: SessionReducer(labelDeriver: Fixture.noGit))
        _ = store.apply(AgentEvent(provider: .claude, eventType: .sessionStart, sessionId: "c-1", cwd: "/tmp", timestamp: Date(), startSource: "startup"))
        _ = store.apply(AgentEvent(provider: .claude, eventType: .promptSubmitted, sessionId: "c-1", cwd: "/tmp", timestamp: Date()))
        let req = ControlRequest(sessionID: id, action: .reviewed)
        #expect(h.handle(req) == .failed(.unsupported("reviewed")))
        // Working: no effect.
        #expect(h.stillWorking(req, sessions: store.sessions) { store.markDone($0) } == .failed(.unsupported("reviewed")))
        #expect(store.sessions["claude:c-1"]?.state == .working)
        _ = store.apply(AgentEvent(provider: .claude, eventType: .stop, sessionId: "c-1", cwd: "/tmp", timestamp: Date()))
        #expect(h.stillWorking(req, sessions: store.sessions) { store.markDone($0) } == .applied)
        #expect(store.sessions["claude:c-1"]?.state == .idle)
        // Already idle: nothing to mark.
        #expect(h.stillWorking(req, sessions: store.sessions) { store.markDone($0) } == .failed(.unsupported("reviewed")))
    }

    @Test func actionsAnswerDeterministically() throws {
        let h = try hub(harness: (#"{"v":1,"ts":"2026-11-17T10:00:00+00:00","event":"onboard_completed"}"#, nil))
        let id = start(h)
        #expect(h.handle(ControlRequest(sessionID: id, action: .focus)) == .ready(projectID: project, terminalID: column))
        #expect(h.handle(ControlRequest(sessionID: id, action: .endSession)) == .ready(projectID: project, terminalID: column))
        #expect(h.handle(ControlRequest(sessionID: id, action: .compact)) == .failed(.unsupported("compact")))
        #expect(h.handle(ControlRequest(sessionID: id, action: .resume)) == .failed(.stale))
        h.attention(provider: .claude, sessionID: "c-1", state: .working)
        #expect(h.handle(ControlRequest(sessionID: id, action: .sendPrompt)) == .queued(projectID: project, terminalID: column))
        h.attention(provider: .claude, sessionID: "c-1", state: .needsInput)
        #expect(h.handle(ControlRequest(sessionID: id, action: .sendPrompt)) == .failed(.unsupported("sendPrompt")))
        #expect(h.handle(ControlRequest(sessionID: SwitchStationSessionID(), action: .focus)) == .failed(.sessionNotFound))
    }

    @Test func noHarnessMeansNoLifecycleActions() throws {
        let h = try hub()
        let id = start(h)
        let s = try #require(h.controlSessions().first)
        #expect(s.lifecycle == nil)
        #expect(!s.capabilities.endSession && !s.capabilities.compact && s.capabilities.sendPrompt)
        #expect(h.handle(ControlRequest(sessionID: id, action: .endSession)) == .failed(.unsupported("endSession")))
    }

    @Test func endedSessionResumes() throws {
        let h = try hub()
        let id = start(h)
        h.sweepDeadAgents(current: { _ in nil })
        #expect(h.handle(ControlRequest(sessionID: id, action: .resume)) == .resume(projectID: project, provider: .claude, providerSessionID: "c-1"))
        #expect(h.handle(ControlRequest(sessionID: id, action: .sendPrompt)) == .failed(.stale))
    }

    @Test func listKeepsOpenFirstAndDropsOldEnded() throws {
        let h = try hub()
        _ = start(h)
        h.sweepDeadAgents(current: { _ in nil })
        #expect(h.controlSessions(now: Date()).count == 1)
        #expect(h.controlSessions(now: Date().addingTimeInterval(AgentSessionHub.controlEndedWindow + 60)).isEmpty)
    }

    /// Lifecycle is cached by file modification time and re-read when the events file changes.
    @Test func lifecycleCacheFollowsFileChanges() throws {
        let h = try hub(harness: (#"{"v":1,"ts":"2026-11-17T10:00:00+00:00","event":"finalization_completed"}"#, nil))
        let id = start(h)
        #expect(h.controlSessions().first { $0.id == id }?.lifecycle?.phase == .finalized)
        let root = try #require(h.projectRoot(project))
        let events = URL(fileURLWithPath: root).appendingPathComponent("_local/sessions/c-1.events.jsonl")
        try (#"{"v":1,"ts":"2026-11-17T10:00:00+00:00","event":"finalization_completed"}"# + "\n"
             + #"{"v":1,"ts":"2026-11-17T10:01:00+00:00","event":"session_started","source":"compact"}"#)
            .write(to: events, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: events.path)
        let after = try #require(h.controlSessions().first { $0.id == id })
        #expect(after.lifecycle?.phase == .compacted)
        #expect(!after.capabilities.compact)
    }

    /// A Harness project whose session has not onboarded yet (no record) is still a Harness session.
    @Test func harnessProjectBeforeOnboard() throws {
        let h = try hub(harness: ("", nil))
        let root = try #require(h.projectRoot(project))
        try FileManager.default.removeItem(atPath: root + "/_local/sessions/c-1.json")
        let id = start(h)
        let s = try #require(h.controlSessions().first { $0.id == id })
        #expect(s.lifecycle?.phase == .unknown)
        #expect(s.capabilities.harnessLifecycle && s.capabilities.endSession)
    }
}
