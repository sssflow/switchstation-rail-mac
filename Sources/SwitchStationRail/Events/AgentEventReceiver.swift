import AppKit
import SwitchStationCore
import Foundation

/// Owns the runtime socket (EVT-02) and hands validated events to the dispatcher (EVT-04).
@MainActor
final class AgentEventReceiver {
    private var server: UnixSocketServer?
    private let dispatcher: EventDispatcher

    init(dispatcher: EventDispatcher) {
        self.dispatcher = dispatcher
    }

    func start(path: String = RuntimePaths.socketPath) throws {
        let server = UnixSocketServer(
            path: path,
            onPacket: { [weak self] data in
                let receivedAt = Date()
                let result = Result { try PacketCodec.decode(data) }
                Task { @MainActor in
                    switch result {
                    case .success(let event): self?.dispatcher.dispatch(event, receivedAt: receivedAt)
                    case .failure(let error): AppLog.write("packet rejected: \(AppLog.describe(error))")
                    }
                }
            },
            onReject: { reason in AppLog.write("packet rejected: \(reason)") }
        )
        try server.start()
        self.server = server
        AppLog.write("socket listening")
    }

    func stop() {
        server?.stop()
        server = nil
        AppLog.write("socket closed and removed")
    }
}

/// Packet → (window capture) → store (EVT-04). Target: event to rendered state < 250 ms.
@MainActor
final class EventDispatcher {
    private let store: SessionStore
    private let windowCapture: WindowCapturing
    /// P1-NOT-02: told about every applied event's before/after state.
    var onTransition: ((SessionTransition) -> Void)?
    /// ADR-020: every event's hook ancestry (pids only), before the store changes.
    var onAncestry: ((String, [Int32]) -> Void)?
    /// ADR-054: every applied event with its agent pid, after the store changed (AgentSession registry).
    var onApplied: ((AgentEvent, AgentProcess.Info?) -> Void)?

    init(store: SessionStore, windowCapture: WindowCapturing) {
        self.store = store
        self.windowCapture = windowCapture
    }

    /// R-APP-007: the agent process of each session, checked by `sweepDeadAgents`.
    private var liveness = AgentLiveness()
    private var livenessTimer: Timer?

    /// Every 30 s: sessions whose agent process died without SessionEnd (a killed `claude -p`) leave the Rail.
    func startLivenessChecks() {
        livenessTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.sweepDeadAgents() }
        }
    }

    func sweepDeadAgents() {
        let gone = liveness.dead(open: Set(store.sessions.keys), current: AgentProcess.info)
        guard !gone.isEmpty else { return }
        AppLog.write("agent process gone - removing \(gone.count) session(s)")
        for id in gone { store.remove(id) }
    }

    func dispatch(_ event: AgentEvent, receivedAt: Date) {
        let id = AgentSession.makeID(provider: event.provider, sourceSessionId: event.sessionId)
        let hostPID = AXWindowCapture.hostPID(in: event.processAncestry)
        let agent = AgentProcess.agent(in: event.processAncestry, info: AgentProcess.info)
        let headless = AgentProcess.isHeadless(provider: event.provider, chain: event.processAncestry,
                                               hostPID: hostPID, agent: agent)
        if event.eventType == .sessionEnd { liveness.forget(id) } else { liveness.note(session: id, agent: agent) }
        let existing = store.sessions[id]
        let binding: WindowBinding?
        // The scope root is fixed once known (ADR-007); a `cd` mid-session must not rename the project.
        let name = LabelDeriver().label(provider: event.provider, cwd: existing?.scopeRoot ?? event.projectDir ?? event.cwd,
                                        windowTitle: nil)
        if headless {
            // No terminal and no app above the agent: no window to bind, never the front app (R-APP-007).
            binding = nil
        } else if event.eventType.capturesWindow {
            binding = windowCapture.captureWindow(hostPID: hostPID, existing: existing?.binding, projectName: name)
        } else if event.eventType != .sessionEnd, existing?.binding == nil, let hostPID {
            // First seen via Stop: bind to the host app's window that names the project.
            binding = windowCapture.captureHostWindow(hostPID: hostPID, projectName: name)
        } else {
            binding = nil
        }
        onAncestry?(id, event.processAncestry)
        let transition = store.applyTransition(event, binding: binding)
        let outcome = transition.outcome
        let latencyMs = Int(Date().timeIntervalSince(receivedAt) * 1000)
        let hostNote = hostPID.flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName }.map { " host=\($0)" } ?? ""
        let bindNote = headless ? " bind=headless"
            : event.eventType.capturesWindow || binding != nil
            ? (binding == nil ? " bind=kept\(hostNote)" : " bind=\(binding!.applicationName)\(hostNote)") : ""
        AppLog.write("event \(event.provider.rawValue) \(event.eventType.rawValue) s=\(SessionTag.short(id)) cwd=\(AppLog.cwdForLog(event.cwd)) → \(outcome)\(bindNote) +\(latencyMs)ms")
        onApplied?(event, agent)
        onTransition?(transition)
    }
}
