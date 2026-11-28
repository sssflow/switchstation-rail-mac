import Foundation
import SwitchStationKit
import Testing
@testable import SwitchStationCore

/// ADR-054 (Remote R2): hook packet `src` / `tid` and the mapping into the AgentSession registry.
@Suite("AgentSession feed")
struct AgentSessionFeedTests {
    let now = Fixture.t0
    let column = UUID()

    private func normalize(_ json: String, terminalID: String? = nil) throws -> AgentEvent {
        try #require(HookPayloadNormalizer.normalize(Data(json.utf8), provider: .claude, now: now, terminalID: terminalID))
    }

    @Test func sourceKeptOnlyOnSessionStartAndOnlyKnownWords() throws {
        #expect(try normalize(#"{"hook_event_name":"SessionStart","session_id":"s","source":"clear"}"#).startSource == "clear")
        #expect(try normalize(#"{"hook_event_name":"SessionStart","session_id":"s","source":"/etc/passwd"}"#).startSource == nil)
        #expect(try normalize(#"{"hook_event_name":"Stop","session_id":"s","source":"clear"}"#).startSource == nil)
    }

    @Test func terminalIDMustBeAUUID() throws {
        #expect(try normalize(#"{"hook_event_name":"Stop","session_id":"s"}"#, terminalID: column.uuidString).terminalID == column)
        #expect(try normalize(#"{"hook_event_name":"Stop","session_id":"s"}"#, terminalID: "not-a-uuid").terminalID == nil)
        #expect(try normalize(#"{"hook_event_name":"Stop","session_id":"s"}"#).terminalID == nil)
    }

    @Test func packetRoundTripsAndValidatesSrcAndTid() throws {
        let event = try normalize(#"{"hook_event_name":"SessionStart","session_id":"s","source":"compact"}"#, terminalID: column.uuidString)
        let decoded = try PacketCodec.decode(try PacketCodec.encode(event))
        #expect(decoded.startSource == "compact")
        #expect(decoded.terminalID == column)
        #expect(throws: PacketError.invalidField("src")) {
            try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"sessionStart","sessionId":"s","ts":1,"src":"x"}"#.utf8))
        }
        #expect(throws: PacketError.invalidField("tid")) {
            try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"stop","sessionId":"s","ts":1,"tid":"../x"}"#.utf8))
        }
        // An older hook sends neither: still valid.
        let old = try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"stop","sessionId":"s","ts":1}"#.utf8))
        #expect(old.startSource == nil && old.terminalID == nil)
    }

    @Test func sessionStartStartsEverythingElseIsActivity() throws {
        let project = UUID()
        let start = try normalize(#"{"hook_event_name":"SessionStart","session_id":"s","source":"clear"}"#)
        guard case let .providerStarted(p, sid, source, pid, terminal, agent, _) =
                AgentSessionFeed.event(start, projectID: project, terminalID: column, agentPID: 42) else {
            Issue.record("expected providerStarted"); return
        }
        #expect(p == .claude && sid == "s" && source == .clear && pid == project && terminal == column && agent == 42)
        for name in ["UserPromptSubmit", "Stop", "SessionEnd", "PermissionRequest", "PostToolUse"] {
            let e = try normalize(#"{"hook_event_name":"\#(name)","session_id":"s"}"#)
            guard case .providerActivity = AgentSessionFeed.event(e, projectID: project, terminalID: nil, agentPID: nil) else {
                Issue.record("\(name) must be activity (SessionEnd never ends an AgentSession)"); continue
            }
        }
    }

    @Test func packetTerminalWinsOverPidBinding() throws {
        let fromHook = UUID()
        let e = try normalize(#"{"hook_event_name":"Stop","session_id":"s"}"#, terminalID: fromHook.uuidString)
        guard case let .providerActivity(_, _, _, terminal, _, _) = AgentSessionFeed.event(e, projectID: UUID(), terminalID: column, agentPID: nil) else {
            Issue.record("expected activity"); return
        }
        #expect(terminal == fromHook)
    }

    @Test func projectIDPrecedence() {
        let ws = UUID(), reg = UUID()
        #expect(AgentSessionFeed.projectID(workspaceProject: ws, registered: reg, root: "/a") == ws)
        #expect(AgentSessionFeed.projectID(workspaceProject: nil, registered: reg, root: "/a") == reg)
        #expect(AgentSessionFeed.projectID(workspaceProject: nil, registered: nil, root: "/a") == SwitchStationProject.stableID(root: "/a"))
        #expect(AgentSessionFeed.projectID(workspaceProject: nil, registered: nil, root: nil) == AgentSessionFeed.noProject)
    }

    @Test func attentionMapsEveryRailState() {
        #expect(SessionState.allCases.map(AgentSessionFeed.attention) == [.idle, .working, .needsFeedback, .needsInput])
    }

    @Test func missionIDsAreShortCodesOnly() {
        #expect(AgentSessionFeed.isValidMissionBinding(MissionBinding(missionID: "M-003", role: .coordinator)))
        #expect(!AgentSessionFeed.isValidMissionBinding(MissionBinding(missionID: "../../x")))
        #expect(!AgentSessionFeed.isValidMissionBinding(MissionBinding(missionID: String(repeating: "a", count: 40))))
    }

    /// End-to-end through the registry: /clear in a Workspace column keeps the SwitchStation Session ID.
    @Test func clearInColumnKeepsIDThroughFeed() throws {
        var registry = AgentSessionRegistry()
        let project = UUID()
        let a = try normalize(#"{"hook_event_name":"SessionStart","session_id":"c-1","source":"startup"}"#, terminalID: column.uuidString)
        let b = try normalize(#"{"hook_event_name":"SessionStart","session_id":"c-2","source":"clear"}"#, terminalID: column.uuidString)
        let id = registry.apply(AgentSessionFeed.event(a, projectID: project, terminalID: nil, agentPID: nil))
        let end = try normalize(#"{"hook_event_name":"SessionEnd","session_id":"c-1"}"#, terminalID: column.uuidString)
        registry.apply(AgentSessionFeed.event(end, projectID: project, terminalID: nil, agentPID: nil))
        #expect(registry.apply(AgentSessionFeed.event(b, projectID: project, terminalID: nil, agentPID: nil)) == id)
    }
}
