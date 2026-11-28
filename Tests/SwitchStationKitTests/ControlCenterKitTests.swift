import Foundation
import Testing
@testable import SwitchStationKit

/// U24 Control Center (ADR-055): wire types, capabilities, Attention order.
@Suite struct ControlCenterKitTests {
    private func session(_ attention: AgentSessionRuntime.Attention, open: Bool = true, project: UUID = UUID(), seen: TimeInterval = 0,
                         lifecycle: HarnessLifecycle? = nil) -> ControlSession {
        ControlSession(id: SwitchStationSessionID(), projectID: project, provider: .claude, attention: attention, open: open,
                       terminalID: UUID(), startedAt: asAt(0), lastSeenAt: asAt(seen), mission: nil, lifecycle: lifecycle,
                       capabilities: SessionCapabilities(terminal: open, resume: !open, harnessLifecycle: lifecycle != nil, mission: false))
    }

    @Test func attentionOrderAndDedup() {
        let p = UUID()
        let feedbackOld = session(.needsFeedback, seen: 10)
        let feedbackNew = session(.needsFeedback, seen: 50)
        let input = session(.needsInput, seen: 40)
        let asking = session(.needsFeedback, seen: 30, lifecycle: HarnessLifecycle(phase: .finalizationNeedsOwner, onboarded: true,
                                                                                    finalized: false, canCompact: false, question: "push"))
        let working = session(.working)
        let ended = session(.needsFeedback, open: false)
        let items = ControlAttention.items(sessions: [feedbackNew, working, ended, asking, feedbackOld, input],
                                           missions: [.init(projectID: p, missionID: "M-004"), .init(projectID: p, missionID: "M-004")])
        #expect(items.map(\.kind) == [.needsInput, .missionDecision, .endSessionAsks, .needsFeedback, .needsFeedback])
        #expect(items[3].sessionID == feedbackOld.id)          // longest wait first
        #expect(!items.contains { $0.sessionID == asking.id && $0.kind == .needsFeedback })
        #expect(ControlAttention.count(sessions: [working, ended], missions: []) == 0)
    }

    @Test func capabilitiesFollowStateAndLifecycle() {
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col, pid: 1)
        let record = r.session(id)!
        var rt = AgentSessionRuntime(); rt.processAlive = true
        let harness = HarnessProjection(lane: "app", user: "a", ended: false)
        let ready = HarnessLifecycle(phase: .ready, onboarded: true, finalized: false, canCompact: false)
        let finalized = HarnessLifecycle(phase: .finalized, onboarded: true, finalized: true, canCompact: true)
        func caps(_ a: AgentSessionRuntime.Attention, _ l: HarnessLifecycle?, harness h: HarnessProjection? = harness) -> SessionCapabilities {
            rt.attention = a
            return SessionCapabilities(record: record, runtime: rt, harness: h, lifecycle: l)
        }
        #expect(caps(.needsFeedback, ready).endSession && !caps(.needsFeedback, ready).compact)
        #expect(caps(.needsFeedback, finalized).compact && !caps(.needsFeedback, finalized).endSession)
        #expect(!caps(.working, finalized).compact)                       // never compact mid-turn
        #expect(caps(.working, ready).sendPrompt)                          // queued by the client
        #expect(!caps(.needsInput, ready).sendPrompt && !caps(.needsInput, ready).endSession)
        #expect(!caps(.needsFeedback, nil, harness: nil).endSession)       // no Harness: no lifecycle actions
        #expect(!caps(.needsFeedback, HarnessLifecycle(phase: .finalizing, onboarded: true, finalized: false, canCompact: false)).endSession)
    }

    @Test func controlMessagesRoundTripWithoutContent() throws {
        let s = session(.needsFeedback, lifecycle: HarnessLifecycle(phase: .finalized, onboarded: true, finalized: true, canCompact: true, commits: 2, push: "pushed"))
        let messages: [CoreToTerminal] = [
            .controlSessions([s]),
            .controlResult(requestID: UUID(), .ready(projectID: UUID(), terminalID: UUID())),
            .controlResult(requestID: UUID(), .resume(projectID: UUID(), provider: .codex, providerSessionID: "x-12345678")),
            .controlResult(requestID: UUID(), .failed(.unsupported("compact"))),
            .openHubSection("attention"),
        ]
        for m in messages { #expect(try IPCCodec.decode(CoreToTerminal.self, from: IPCCodec.encode(m).dropLast()) == m) }
        let req = TerminalToCore.control(ControlRequest(sessionID: s.id, action: .sendPrompt))
        #expect(try IPCCodec.decode(TerminalToCore.self, from: IPCCodec.encode(req).dropLast()) == req)
        // A full list stays well inside one IPC message (64 KB).
        let many = (0..<120).map { _ in s }
        #expect(try IPCCodec.encode(CoreToTerminal.controlSessions(many)).count < 64 * 1024)
        let wire = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        #expect(!wire.contains("/Users/"))
    }

    /// Review R2.5 H1: no prompt while End Session runs / asks or a compact runs.
    @Test func noPromptDuringLifecycleWork() {
        var r = AgentSessionRegistry()
        let id = r.start("c-1", terminal: UUID(), pid: 1)
        var rt = AgentSessionRuntime(); rt.processAlive = true; rt.attention = .needsFeedback
        let h = HarnessProjection(lane: "app", user: "a", ended: false)
        for phase in [HarnessLifecycle.Phase.finalizing, .finalizationNeedsOwner, .compacting] {
            let l = HarnessLifecycle(phase: phase, onboarded: true, finalized: false, canCompact: false)
            #expect(!SessionCapabilities(record: r.session(id)!, runtime: rt, harness: h, lifecycle: l).sendPrompt, "\(phase)")
        }
    }

    /// Review R2.5 M1: the list is cut to what fits one IPC message, worst-case field lengths.
    @Test func listFitsOneMessage() throws {
        let big = String(repeating: "a", count: 32)
        let one = ControlSession(id: SwitchStationSessionID(), projectID: UUID(), provider: .codex, attention: .needsFeedback, open: true,
                                 terminalID: UUID(), startedAt: asAt(0), lastSeenAt: asAt(1),
                                 mission: MissionBinding(missionID: big, role: .coordinator, taskID: big),
                                 lifecycle: HarnessLifecycle(phase: .finalizationNeedsOwner, onboarded: true, finalized: false, canCompact: false,
                                                             question: String(repeating: "q", count: 40), commits: 9, push: "no_remote"),
                                 capabilities: SessionCapabilities(terminal: true, resume: false, harnessLifecycle: true, mission: true),
                                 providerSessionID: String(repeating: "p", count: 128))
        let list = (0..<200).map { _ in one }
        let fit = ControlSession.fittingOneMessage(list)
        #expect(fit.count < list.count && fit.count > 50)
        #expect(try IPCCodec.encode(CoreToTerminal.controlSessions(fit)).count <= IPCProtocol.maxMessageBytes)
        #expect(ControlSession.fittingOneMessage(Array(list.prefix(3))).count == 3)
    }
}
