import Foundation
import SwitchStationKit
import Testing
@testable import SwitchStationCore

/// ADR-054 (Remote R2): the Control Core owner of the AgentSession registry, as the Rail wires it.
@MainActor
@Suite("AgentSession hub")
struct AgentSessionHubTests {
    let project = UUID()
    let column = UUID()

    private func storeURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("hub-\(UUID())/agent-sessions.json")
    }

    private func hook(_ name: String, _ sid: String, source: String? = nil, provider: AgentProvider = .claude,
                      terminal: UUID? = nil) -> AgentEvent {
        AgentEvent(provider: provider, eventType: AgentEventType(hookEventName: name)!, sessionId: sid, cwd: nil,
                   timestamp: Date(), startSource: source, terminalID: terminal)
    }

    private func agent(_ pid: Int32) -> AgentProcess.Info { AgentProcess.Info(pid: pid, name: "claude", hasTerminal: true) }

    @Test func restartKeepsTheSameID() throws {
        let url = storeURL()
        let first = AgentSessionHub(url: url)
        first.start()
        first.ingest(hook("SessionStart", "conv-0001", source: "startup", terminal: column), projectID: project, terminalID: nil, agent: agent(10))
        let id = try #require(first.id(provider: .claude, sessionID: "conv-0001"))
        first.stop()

        let second = AgentSessionHub(url: url)
        second.start()
        #expect(second.id(provider: .claude, sessionID: "conv-0001") == id)
        // Workspace relaunch: the column's PTY is gone, it types `claude --resume c-1`.
        second.terminalsEnded([column])
        second.resumeIntent(terminalID: column, provider: "claude", sessionID: "conv-0001")
        second.ingest(hook("SessionStart", "conv-0001", source: "resume", terminal: column), projectID: project, terminalID: nil, agent: agent(11))
        #expect(second.registry.openSession(inTerminal: column)?.id == id)
        second.stop()
    }

    @Test func secondOwnerRunsInMemoryAndNeverOverwrites() throws {
        let url = storeURL()
        let owner = AgentSessionHub(url: url)
        owner.start()
        owner.ingest(hook("SessionStart", "c-1", source: "startup"), projectID: project, terminalID: nil, agent: nil)
        owner.persistNow()
        let before = try Data(contentsOf: url)
        var lines: [String] = []
        let intruder = AgentSessionHub(url: url)
        intruder.log = { lines.append($0) }
        intruder.start()
        intruder.ingest(hook("SessionStart", "c-9", source: "startup"), projectID: project, terminalID: nil, agent: nil)
        intruder.persistNow()
        #expect(try Data(contentsOf: url) == before)
        #expect(lines.contains { $0.contains("in memory only") })
        owner.stop()
    }

    /// The store publishes a new session (bridge binds it) before `onApplied` delivers SessionStart: a bind for
    /// an unknown provider id must not create it, or /clear would split the identity.
    @Test func bindBeforeStartDoesNotSplitClear() throws {
        let hub = AgentSessionHub(url: storeURL())
        hub.start()
        hub.ingest(hook("SessionStart", "c-1", source: "startup"), projectID: project, terminalID: column, agent: agent(10))
        let id = try #require(hub.id(provider: .claude, sessionID: "c-1"))
        hub.bound(railID: "claude:c-2", to: TerminalRef(projectID: project, terminalID: column))
        #expect(hub.id(provider: .claude, sessionID: "c-2") == nil)
        hub.ingest(hook("SessionStart", "c-2", source: "clear"), projectID: project, terminalID: column, agent: agent(10))
        #expect(hub.id(provider: .claude, sessionID: "c-2") == id)
        hub.stop()
    }

    @Test func lateBindAttachesKnownSession() throws {
        let hub = AgentSessionHub(url: storeURL())
        hub.start()
        hub.ingest(hook("SessionStart", "x-1", source: "startup", provider: .codex), projectID: project, terminalID: nil, agent: nil)
        hub.bound(railID: "codex:x-1", to: TerminalRef(projectID: project, terminalID: column))
        #expect(hub.registry.openSession(inTerminal: column)?.providerSessionID == "x-1")
        hub.stop()
    }

    @Test func ownLivenessEndsSessionsEvenAfterSessionEnd() {
        let hub = AgentSessionHub(url: storeURL())
        hub.start()
        hub.ingest(hook("SessionStart", "c-1", source: "startup"), projectID: project, terminalID: column, agent: agent(10))
        hub.ingest(hook("SessionEnd", "c-1"), projectID: project, terminalID: column, agent: agent(10))
        #expect(hub.registry.openSession(inTerminal: column) != nil)       // SessionEnd never ends it
        hub.sweepDeadAgents(current: { _ in AgentProcess.Info(pid: 10, name: "claude", hasTerminal: true) })
        #expect(hub.registry.openSession(inTerminal: column) != nil)
        hub.sweepDeadAgents(current: { _ in nil })                         // process gone
        #expect(hub.registry.openSession(inTerminal: column) == nil)
        hub.stop()
    }

    @Test func onChangeOnlyForDurableChanges() {
        let hub = AgentSessionHub(url: storeURL())
        var changes = 0
        hub.onChange = { changes += 1 }
        hub.start()
        hub.ingest(hook("SessionStart", "c-1", source: "startup"), projectID: project, terminalID: column, agent: agent(10))
        let afterStart = changes
        #expect(afterStart == 1)
        for state in SessionState.allCases { hub.attention(provider: .claude, sessionID: "c-1", state: state) }
        hub.ingest(hook("Stop", "c-1"), projectID: project, terminalID: column, agent: agent(10))
        #expect(changes == afterStart)
        hub.stop()
    }

    @Test func untrustedIPCInputsAreRefused() {
        let hub = AgentSessionHub(url: storeURL())
        hub.start()
        hub.resumeIntent(terminalID: column, provider: "gpt", sessionID: "x")
        hub.resumeIntent(terminalID: column, provider: "claude", sessionID: "")
        #expect(hub.registry.resumeIntents.isEmpty)
        hub.ingest(hook("SessionStart", "c-1", source: "startup"), projectID: project, terminalID: column, agent: nil)
        hub.bindMission(terminalID: column, binding: MissionBinding(missionID: "../x"))
        #expect(hub.registry.openSession(inTerminal: column)?.missionBinding == nil)
        hub.bindMission(terminalID: column, binding: MissionBinding(missionID: "M-003", role: .coordinator))
        #expect(hub.registry.openSession(inTerminal: column)?.missionBinding?.missionID == "M-003")
        hub.stop()
    }

    @Test func serviceProjectsHarnessOnlyWhenTheProjectHasOne() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hub-root-\(UUID())")
        let hub = AgentSessionHub(url: storeURL())
        hub.projectRoot = { [project] in $0 == project ? root.path : nil }
        hub.start()
        hub.ingest(hook("SessionStart", "c-1", source: "startup"), projectID: project, terminalID: column, agent: agent(10))
        let id = try #require(hub.id(provider: .claude, sessionID: "c-1"))
        #expect(try await hub.service().getCapabilities(id).harnessLifecycle == false)   // Project Setup only
        let sessions = root.appendingPathComponent("_local/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".harness"), withIntermediateDirectories: true)
        try #"{"sessions_dir":"_local/sessions"}"#.write(to: root.appendingPathComponent(".harness/harness.json"), atomically: true, encoding: .utf8)
        try #"{"session_id":"c-1","user":"alice","lane":"app","ended":null}"#.write(to: sessions.appendingPathComponent("c-1.json"), atomically: true, encoding: .utf8)
        let view = try await hub.service().getSession(id)
        #expect(view.harness?.lane == "app")
        #expect(view.capabilities.harnessLifecycle)
        hub.stop()
    }

    @Test func railIDSplit() {
        #expect(AgentSessionHub.split("claude:abc:def").map { "\($0.0):\($0.1)" } == "claude:abc:def")
        #expect(AgentSessionHub.split("gpt:x") == nil)
        #expect(AgentSessionHub.split("claude:") == nil)
    }
}
