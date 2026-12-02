import Foundation
import Testing
@testable import SwitchStationKit

@Suite("IPC (T-SPK-02)")
struct IPCTests {
    private func tempSocket() -> String {
        // sun_path is ~104 bytes: keep it short.
        "/tmp/spk-\(UUID().uuidString.prefix(8))/s.sock"
    }

    private let project = UUID()
    private let workspace = UUID()
    private let claude = UUID()
    private let devServer = UUID()

    private var snapshot: WorkspaceSnapshot {
        WorkspaceSnapshot(projectID: project, workspaceID: workspace, rootPath: "/p/app",
                          terminals: [TerminalSnapshot(id: claude, name: "Claude", state: .agentNeedsAttention,
                                                       agentSessionID: "claude:abc"),
                                      TerminalSnapshot(id: devServer, name: "Dev Server", state: .running)],
                          focusedTerminalID: claude)
    }

    @Test func bindsTheNearestColumnShellInTheHookAncestry() throws {
        let other = UUID()
        let a = WorkspaceSnapshot(projectID: project, workspaceID: workspace, rootPath: "/p/app",
                                  terminals: [TerminalSnapshot(id: claude, name: "Shell", state: .running, shellPID: 500),
                                              TerminalSnapshot(id: devServer, name: "Dev", state: .exited, shellPID: 600)])
        let b = WorkspaceSnapshot(projectID: other, workspaceID: UUID(), rootPath: "/p/web",
                                  terminals: [TerminalSnapshot(id: UUID(), name: "Shell", state: .idle, shellPID: 700)])
        // hook ← sh ← claude ← nested bash ← column shell 500 ← Sidepulse Terminal
        #expect(TerminalRef.resolve(ancestry: [900, 901, 902, 903, 500, 100], in: [a, b])
                == TerminalRef(projectID: project, terminalID: claude))
        #expect(TerminalRef.resolve(ancestry: [900, 600, 100], in: [a, b]) == nil)  // exited column
        #expect(TerminalRef.resolve(ancestry: [900, 42], in: [a, b]) == nil)  // tmux / other app
        // Older Terminal builds send no shellPID: decodes, binds nothing.
        let legacy = #"{"id":"\#(claude.uuidString)","name":"Shell","state":"idle"}"#
        let decoded = try JSONDecoder().decode(TerminalSnapshot.self, from: Data(legacy.utf8))
        #expect(decoded.shellPID == nil)
        let agents = CoreToTerminal.agents(projectID: project, agents: [TerminalAgent(terminalID: claude, provider: "claude", state: .needsYou)])
        #expect(try IPCCodec.decode(CoreToTerminal.self, from: IPCCodec.encode(agents)) == agents)
    }

    /// Needs input (permission / question) travels separately from Needs feedback; an unknown state from a newer
    /// Core reads as needsYou, never as idle (T-PRM-10).
    @Test func agentStateNeedsInputAndUnknownStates() throws {
        let agents = CoreToTerminal.agents(projectID: project, agents: [
            TerminalAgent(terminalID: claude, provider: "claude", state: .needsInput),
            TerminalAgent(terminalID: devServer, provider: "codex", state: nil)])
        #expect(try IPCCodec.decode(CoreToTerminal.self, from: IPCCodec.encode(agents)) == agents)
        let future = #"{"terminalID":"\#(claude.uuidString)","provider":"claude","state":"thinkingHard"}"#
        #expect(try JSONDecoder().decode(TerminalAgent.self, from: Data(future.utf8)).state == .needsYou)
        let idle = #"{"terminalID":"\#(claude.uuidString)","provider":"claude"}"#
        #expect(try JSONDecoder().decode(TerminalAgent.self, from: Data(idle.utf8)).state == nil)
    }

    /// ADR-070: a snapshot from the Session Host only is `detached`; an older Workspace sends none (= false).
    @Test func detachedSnapshotRoundTripsAndOldOnesDecode() throws {
        let snapshot = WorkspaceSnapshot(projectID: project, workspaceID: UUID(), rootPath: "/p", terminals: [], detached: true)
        let message = TerminalToCore.workspace(snapshot)
        #expect(try IPCCodec.decode(TerminalToCore.self, from: IPCCodec.encode(message)) == message)
        let older = #"{"projectID":"\#(project.uuidString)","workspaceID":"\#(UUID().uuidString)","rootPath":"/p","terminals":[]}"#
        #expect(try JSONDecoder().decode(WorkspaceSnapshot.self, from: Data(older.utf8)).detached == false)
        let stop = CoreToTerminal.stopProject(projectID: project)
        #expect(try IPCCodec.decode(CoreToTerminal.self, from: IPCCodec.encode(stop)) == stop)
    }

    /// The agent's session id rides along for resume after a restart (ADR-043); an older Core sends none.
    @Test func agentSessionIDRoundTripsAndIsOptional() throws {
        let agents = CoreToTerminal.agents(projectID: project, agents: [
            TerminalAgent(terminalID: claude, provider: "claude", state: .working, sessionID: "4f1c2a9e-0000-4000-8000-000000000001")])
        #expect(try IPCCodec.decode(CoreToTerminal.self, from: IPCCodec.encode(agents)) == agents)
        let older = #"{"terminalID":"\#(claude.uuidString)","provider":"claude","state":"working"}"#
        #expect(try JSONDecoder().decode(TerminalAgent.self, from: Data(older.utf8)).sessionID == nil)
    }

    /// ADR-054: the SwitchStation Session ID rides on `agents`; an older Core sends none.
    @Test func switchStationSessionIDRoundTripsAndIsOptional() throws {
        let sid = SwitchStationSessionID()
        let agents = CoreToTerminal.agents(projectID: project, agents: [
            TerminalAgent(terminalID: claude, provider: "claude", state: .working, sessionID: "c-1", agentSessionID: sid)])
        #expect(try IPCCodec.decode(CoreToTerminal.self, from: IPCCodec.encode(agents)) == agents)
        let older = #"{"terminalID":"\#(claude.uuidString)","provider":"claude","state":"working","sessionID":"c-1"}"#
        #expect(try JSONDecoder().decode(TerminalAgent.self, from: Data(older.utf8)).agentSessionID == nil)
        // On the wire it is a bare UUID string.
        let wire = String(decoding: try JSONEncoder().encode(sid), as: UTF8.self)
        #expect(wire == "\"\(sid.raw.uuidString)\"")
    }

    /// ADR-054: Workspace tells Core about a typed resume (ids only).
    @Test func resumeIntentRoundTrip() throws {
        let m = TerminalToCore.resumeIntent(projectID: project, terminalID: claude, provider: "codex", sessionID: "x-1")
        #expect(try IPCCodec.decode(TerminalToCore.self, from: IPCCodec.encode(m).dropLast()) == m)
    }

    @Test func codecRoundTrip() throws {
        let data = try IPCCodec.encode(TerminalToCore.workspace(snapshot))
        #expect(data.last == 0x0A)
        let decoded = try IPCCodec.decode(TerminalToCore.self, from: data.dropLast())
        #expect(decoded == .workspace(snapshot))
        let focus = CoreToTerminal.focusProject(projectID: project, terminalID: claude)
        #expect(try IPCCodec.decode(CoreToTerminal.self, from: IPCCodec.encode(focus).dropLast()) == focus)
    }

    /// A closed window takes its agents with it: the sessions bound to its columns are reported lost.
    @Test func sessionsLeavingTheirColumnAreLost() {
        let other = UUID()
        let a = TerminalRef(projectID: project, terminalID: claude)
        let b = TerminalRef(projectID: other, terminalID: UUID())
        #expect(TerminalRef.lost(before: ["s1": a, "s2": b], after: ["s2": b]) == ["s1"])
        #expect(TerminalRef.lost(before: ["s1": a], after: ["s1": a, "s3": b]).isEmpty)
        #expect(TerminalRef.lost(before: ["s1": a, "s2": b], after: [:]) == ["s1", "s2"])
    }

    /// T-HUB-08: the Hub messages survive the wire.
    @Test func hubMessagesRoundTrip() throws {
        #expect(try IPCCodec.decode(CoreToTerminal.self, from: IPCCodec.encode(CoreToTerminal.openHub).dropLast()) == .openHub)
        for key in [true, false] {
            let message = TerminalToCore.hub(isKey: key)
            #expect(try IPCCodec.decode(TerminalToCore.self, from: IPCCodec.encode(message).dropLast()) == message)
        }
    }

    @Test func refusesOtherVersionsAndGarbage() {
        let future = Data(#"{"v":2,"message":{"goodbye":{"pid":1}}}"#.utf8)
        #expect(throws: IPCCodecError.unsupportedVersion(2)) { try IPCCodec.decode(TerminalToCore.self, from: future) }
        #expect(throws: IPCCodecError.malformed) { try IPCCodec.decode(TerminalToCore.self, from: Data("nope".utf8)) }
        let wrongShape = Data(#"{"v":1,"message":{"bogus":{}}}"#.utf8)
        #expect(throws: IPCCodecError.malformed) { try IPCCodec.decode(TerminalToCore.self, from: wrongShape) }
    }

    @Test func refusesOversizedMessages() {
        let huge = WorkspaceSnapshot(projectID: project, workspaceID: workspace, rootPath: String(repeating: "x", count: 70_000),
                                     terminals: [])
        #expect(throws: IPCCodecError.oversized) { try IPCCodec.encode(TerminalToCore.workspace(huge)) }
    }

    @Test func attentionAggregatesTerminals() {
        #expect(snapshot.attention == .needsAttention)
        var quiet = snapshot
        quiet.terminals = quiet.terminals.map { TerminalSnapshot(id: $0.id, name: $0.name, state: .idle) }
        #expect(quiet.attention == .idle)
        quiet.terminals = []
        #expect(quiet.attention == .notRunning)
        #expect(ProjectRuntimeState.aggregate([.idle, .working, .notRunning]) == .working)
    }

    @Test func socketRoundTripBothDirections() async throws {
        let corePath = tempSocket(), terminalPath = tempSocket()
        let toCore = AsyncStream.makeStream(of: TerminalToCore.self)
        let toTerminal = AsyncStream.makeStream(of: CoreToTerminal.self)
        let core = IPCListener<TerminalToCore>(path: corePath) { toCore.continuation.yield($0) }
        let terminal = IPCListener<CoreToTerminal>(path: terminalPath) { toTerminal.continuation.yield($0) }
        try core.start(); try terminal.start()
        defer { core.stop(); terminal.stop() }

        #expect(IPCSender.send(TerminalToCore.workspace(snapshot), to: corePath).isSuccess)
        var it1 = toCore.stream.makeAsyncIterator()
        #expect(await it1.next() == .workspace(snapshot))

        let focus = CoreToTerminal.focusProject(projectID: project, terminalID: claude)
        #expect(IPCSender.send(focus, to: terminalPath).isSuccess)
        var it2 = toTerminal.stream.makeAsyncIterator()
        #expect(await it2.next() == focus)
    }

    @Test func deadPeerFailsFastInsteadOfBlocking() {
        let start = Date()
        let result = IPCSender.send(CoreToTerminal.focusProject(projectID: project, terminalID: nil), to: tempSocket())
        guard case .failure(.connectFailed) = result else { Issue.record("expected connectFailed, got \(result)"); return }
        #expect(Date().timeIntervalSince(start) < 0.5)
    }

    @Test func secondListenerDoesNotStealSocket() throws {
        let path = tempSocket()
        let first = IPCListener<TerminalToCore>(path: path) { _ in }
        try first.start()
        defer { first.stop() }
        #expect(throws: IPCSocketError.alreadyRunning) {
            try IPCListener<TerminalToCore>(path: path) { _ in }.start()
        }
    }

    @Test func garbageOnTheWireIsRejectedNotFatal() async throws {
        let path = tempSocket()
        let rejects = AsyncStream.makeStream(of: String.self)
        let messages = AsyncStream.makeStream(of: TerminalToCore.self)
        let listener = IPCListener<TerminalToCore>(path: path, onMessage: { messages.continuation.yield($0) },
                                                   onReject: { rejects.continuation.yield($0) })
        try listener.start()
        defer { listener.stop() }
        // Raw write of a non-JSON line.
        var addr = try IPCAddress.make(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(IPCAddress.connect(fd, &addr) == 0)
        _ = "garbage\n".withCString { write(fd, $0, 8) }
        close(fd)
        var r = rejects.stream.makeAsyncIterator()
        #expect(await r.next() != nil)
        // Listener still works afterwards.
        #expect(IPCSender.send(TerminalToCore.goodbye(pid: 7), to: path).isSuccess)
        var m = messages.stream.makeAsyncIterator()
        #expect(await m.next() == .goodbye(pid: 7))
    }
}

private extension Result {
    var isSuccess: Bool { if case .success = self { true } else { false } }
}

/// ADR-085: the update messages round-trip and stay small.
@Suite struct RailUpdateIPCTests {
    @Test func roundTrip() throws {
        let status = RailUpdateStatus(version: "1.0.2", phase: .installing, required: true, message: String(repeating: "x", count: 500))
        #expect(status.message?.count == 200)
        for message in [TerminalToCore.railUpdate(status), .railUpdate(nil)] {
            let data = try JSONEncoder().encode(IPCEnvelope(message))
            #expect(try JSONDecoder().decode(IPCEnvelope<TerminalToCore>.self, from: data).message == message)
        }
        let ask = CoreToTerminal.installRailUpdate(version: "1.0.2")
        #expect(try JSONDecoder().decode(IPCEnvelope<CoreToTerminal>.self, from: JSONEncoder().encode(IPCEnvelope(ask))).message == ask)
        #expect(LocalProtocol.capabilities.contains("app.update.v1"))
        #expect(LocalProtocol.capabilities.contains("control.stillWorking.v1"))
        #expect(LocalProtocol.capabilities.contains("control.notWorking.v1"))
    }
}
