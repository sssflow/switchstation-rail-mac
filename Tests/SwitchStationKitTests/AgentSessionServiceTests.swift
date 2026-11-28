import Foundation
import Testing
@testable import SwitchStationKit

@Suite struct AgentSessionServiceTests {
    @Test func lateTerminalHintAttachesOpenSession() {
        var r = AgentSessionRegistry()
        let id = r.start("x-1", .codex, terminal: nil)
        let col = UUID()
        #expect(r.apply(.providerActivity(provider: .codex, providerSessionID: "x-1", projectID: asProject,
                                          terminalID: col, agentPID: nil, at: asAt(5))) == id)
        #expect(r.openSession(inTerminal: col)?.id == id)
        // Activity after a (spurious) end reopens it while its column is free...
        r.apply(.agentExited(provider: .codex, providerSessionID: "x-1", at: asAt(6)))
        r.apply(.providerActivity(provider: .codex, providerSessionID: "x-1", projectID: asProject,
                                  terminalID: col, agentPID: nil, at: asAt(7)))
        #expect(r.session(id)?.isOpen == true)
        // ...but never evicts another agent that took the column.
        r.apply(.agentExited(provider: .codex, providerSessionID: "x-1", at: asAt(8)))
        let other = r.start("c-9", terminal: col, pid: 5, 9)
        r.apply(.providerActivity(provider: .codex, providerSessionID: "x-1", projectID: asProject,
                                  terminalID: col, agentPID: nil, at: asAt(10)))
        #expect(r.session(id)?.isOpen == false)
        #expect(r.openSession(inTerminal: col)?.id == other)
    }

    @Test func listGetAndCapabilities() async throws {
        var r = AgentSessionRegistry()
        let col = UUID(), other = UUID()
        let live = r.start("c-1", terminal: col, pid: 1)
        let ended = r.start("c-2", terminal: nil, 1)
        r.apply(.agentExited(provider: .claude, providerSessionID: "c-2", at: asAt(2)))
        r.apply(.bindMission(live, MissionBinding(missionID: "M-1")))
        let frozen = r
        let service = LocalSessionService(snapshot: { frozen },
                                          harness: { $0.providerSessionID == "c-1" ? HarnessProjection(lane: "app", user: "a", ended: false) : nil })
        let all = await service.listSessions(project: nil)
        #expect(all.map(\.record.id) == [live, ended])          // open first
        #expect(await service.listSessions(project: other).isEmpty)
        let caps = try await service.getCapabilities(live)
        #expect(caps == SessionCapabilities(terminal: true, resume: false, harnessLifecycle: true, mission: true, sendPrompt: true, endSession: true))
        let endedCaps = try await service.getCapabilities(ended)
        #expect(endedCaps == SessionCapabilities(terminal: false, resume: true, harnessLifecycle: false, mission: false))
        await #expect(throws: ControlError.sessionNotFound) { try await service.getSession(SwitchStationSessionID()) }
    }

    /// Harness OFF (Project Setup only, RMT-001): every read works, lifecycle actions are not offered.
    @Test func harnessOffProject() async throws {
        var r = AgentSessionRegistry()
        let id = r.start("c-1", terminal: UUID(), pid: 1)
        let frozen = r
        let view = try await LocalSessionService(snapshot: { frozen }).getSession(id)
        #expect(view.harness == nil)
        #expect(view.capabilities.harnessLifecycle == false)
        #expect(view.capabilities.terminal == true)
    }

    @Test func sessionsDirFromHarnessConfig() throws {
        let root = asTempDir()
        #expect(HarnessProjectionReader.sessionsDir(projectRoot: root) == nil)        // no Harness
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".harness"), withIntermediateDirectories: true)
        let cfg = root.appendingPathComponent(".harness/harness.json")
        try #"{"sessions_dir":"_local/sessions"}"#.write(to: cfg, atomically: true, encoding: .utf8)
        #expect(HarnessProjectionReader.sessionsDir(projectRoot: root)?.path == root.appendingPathComponent("_local/sessions").path)
        // No key: session.py's default.
        try #"{"project_name":"x"}"#.write(to: cfg, atomically: true, encoding: .utf8)
        #expect(HarnessProjectionReader.sessionsDir(projectRoot: root)?.lastPathComponent == ".sessions")
        for bad in [#"{"sessions_dir":"/etc"}"#, #"{"sessions_dir":"../x"}"#, #"{"sessions_dir":""}"#, #"{"sessions_dir":5}"#, "garbage"] {
            try bad.write(to: cfg, atomically: true, encoding: .utf8)
            #expect(HarnessProjectionReader.sessionsDir(projectRoot: root) == nil, "\(bad)")
        }
    }
}
