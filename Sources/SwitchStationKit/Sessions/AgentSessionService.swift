import Foundation

/// Read side of the Control Core SessionService (TT19.2, Remote R2). Clients (Mac Control Center, the
/// Remote simulator, iOS) see sessions only through this contract, never through Workspace views.
/// Actions (prompt, raw input, interrupt, compact, resume, close, onboard / finalize) come with their
/// precondition / error / idempotency rules in later phases; their failures already use `ControlError`.
public protocol SessionService: Sendable {
    func listSessions(project: UUID?) async -> [AgentSessionView]
    func getSession(_ id: SwitchStationSessionID) async throws(ControlError) -> AgentSessionView
    func getCapabilities(_ id: SwitchStationSessionID) async throws(ControlError) -> SessionCapabilities
}

/// One session as clients see it: durable record + transient runtime + optional Harness projection.
public struct AgentSessionView: Equatable, Sendable {
    public var record: AgentSessionRecord
    public var runtime: AgentSessionRuntime
    public var harness: HarnessProjection?
    public var lifecycle: HarnessLifecycle?
    public var capabilities: SessionCapabilities

    public init(record: AgentSessionRecord, runtime: AgentSessionRuntime, harness: HarnessProjection?,
                lifecycle: HarnessLifecycle? = nil) {
        self.record = record
        self.runtime = runtime
        self.harness = harness
        self.lifecycle = lifecycle
        self.capabilities = SessionCapabilities(record: record, runtime: runtime, harness: harness, lifecycle: lifecycle)
    }

    /// What clients outside the Core process get (Mac Control Center over IPC, later the Remote protocol):
    /// ids, states and counts only.
    public var control: ControlSession {
        ControlSession(id: record.id, projectID: record.projectID, provider: record.provider, attention: runtime.attention,
                       open: record.isOpen, terminalID: record.terminalRuntimeID, startedAt: record.createdAt,
                       lastSeenAt: record.lastSeenAt, mission: record.missionBinding, lifecycle: lifecycle,
                       capabilities: capabilities, providerSessionID: record.providerSessionID,
                       markedStillWorking: runtime.markedStillWorking ? true : nil)
    }
}

/// One session on the wire to a Control Core client (U24 Control Center, ADR-055). No content, no paths.
public struct ControlSession: Codable, Hashable, Sendable, Identifiable {
    public var id: SwitchStationSessionID
    public var projectID: UUID
    public var provider: AgentSessionProvider
    public var attention: AgentSessionRuntime.Attention
    public var open: Bool
    public var terminalID: UUID?
    public var startedAt: Date
    public var lastSeenAt: Date
    public var mission: MissionBinding?
    public var lifecycle: HarnessLifecycle?
    public var capabilities: SessionCapabilities
    /// For Resume only (Workspace types `claude --resume <id>`); never shown.
    public var providerSessionID: String?
    /// Working only because it was marked Still Working (R-APP-035b): clients offer Mark not working. Optional so
    /// an older Rail / Workspace decodes and omits it.
    public var markedStillWorking: Bool?

    public init(id: SwitchStationSessionID, projectID: UUID, provider: AgentSessionProvider,
                attention: AgentSessionRuntime.Attention, open: Bool, terminalID: UUID?, startedAt: Date, lastSeenAt: Date,
                mission: MissionBinding?, lifecycle: HarnessLifecycle?, capabilities: SessionCapabilities,
                providerSessionID: String? = nil, markedStillWorking: Bool? = nil) {
        self.id = id
        self.projectID = projectID
        self.provider = provider
        self.attention = attention
        self.open = open
        self.terminalID = terminalID
        self.startedAt = startedAt
        self.lastSeenAt = lastSeenAt
        self.mission = mission
        self.lifecycle = lifecycle
        self.capabilities = capabilities
        self.providerSessionID = providerSessionID
        self.markedStillWorking = markedStillWorking
    }
}

extension ControlSession {
    /// The longest prefix of `list` whose `controlSessions` message fits one IPC message (64 KB), with headroom.
    /// The list is ordered open-first, newest-first, so what drops off is the oldest ended sessions.
    public static func fittingOneMessage(_ list: [ControlSession]) -> [ControlSession] {
        let limit = IPCProtocol.maxMessageBytes - 2048
        func fits(_ n: Int) -> Bool { ((try? IPCCodec.encode(CoreToTerminal.controlSessions(Array(list.prefix(n)))))?.count ?? .max) <= limit }
        if fits(list.count) { return list }
        var lo = 0, hi = list.count
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if fits(mid) { lo = mid } else { hi = mid - 1 }
        }
        return Array(list.prefix(lo))
    }
}

/// A Control Core action from a client (ADR-055 §2). Prompt text never travels: the client types it into the
/// column the Core confirms (privacy §4, T-PRM).
public enum ControlAction: String, Codable, Hashable, Sendable {
    case focus, sendPrompt, endSession, compact, resume
    /// Still Working (Rail POL-04, R-APP-035): a Done / idle session turns green until its next Stop. Sent only to a
    /// Rail that lists `control.stillWorking.v1` (an older Rail cannot decode it).
    case stillWorking
    /// Undo a Still Working mark: back to Done at once (R-APP-035b). Only to a Rail listing `control.notWorking.v1`.
    case notWorking
    /// Mark Reviewed (Rail FR-009): a Done session seen, back to idle (Batch 149, R-MOB-69). Only to a Rail listing
    /// `control.reviewed.v1`.
    case reviewed
}

public struct ControlRequest: Codable, Hashable, Sendable {
    public var requestID: UUID
    public var sessionID: SwitchStationSessionID
    public var action: ControlAction

    public init(requestID: UUID = UUID(), sessionID: SwitchStationSessionID, action: ControlAction) {
        self.requestID = requestID
        self.sessionID = sessionID
        self.action = action
    }
}

/// The Core's deterministic answer: where to act, or a typed failure.
public enum ControlOutcome: Codable, Hashable, Sendable {
    /// Act now in this column (Workspace types / focuses).
    case ready(projectID: UUID, terminalID: UUID)
    /// The agent is working: the client keeps the prompt and sends it when the turn ends.
    case queued(projectID: UUID, terminalID: UUID)
    /// Resume an ended session: open the project and type the provider's resume command.
    case resume(projectID: UUID, provider: AgentSessionProvider, providerSessionID: String)
    /// Done by the Core itself, nothing for the client to type (Still Working). Only answers `stillWorking`.
    case applied
    case failed(ControlError)
}

/// What a client may offer for a session; anything false is hidden (T.41.1 S7: capability-gated).
public struct SessionCapabilities: Codable, Hashable, Sendable {
    /// A live terminal runtime to attach to.
    public var terminal: Bool
    /// The provider id is known, so the session can be resumed after it ended.
    public var resume: Bool
    /// Harness lifecycle actions (onboard / finalize) exist only with a Harness record.
    public var harnessLifecycle: Bool
    /// Bound to a Mission.
    public var mission: Bool
    /// A prompt can go to it now or once it finishes its turn (never while it waits on a question, T-PRM-10).
    public var sendPrompt: Bool
    /// End Session (`/proj-end-session`): Harness project, live column, not already finalizing.
    public var endSession: Bool
    /// Compact & Continue: only after End Session completed and before the next compact (ADR-053 `can_compact`).
    public var compact: Bool

    public init(terminal: Bool, resume: Bool, harnessLifecycle: Bool, mission: Bool,
                sendPrompt: Bool = false, endSession: Bool = false, compact: Bool = false) {
        self.terminal = terminal
        self.resume = resume
        self.harnessLifecycle = harnessLifecycle
        self.mission = mission
        self.sendPrompt = sendPrompt
        self.endSession = endSession
        self.compact = compact
    }

    public init(record: AgentSessionRecord, runtime: AgentSessionRuntime, harness: HarnessProjection?,
                lifecycle: HarnessLifecycle? = nil) {
        let live = record.isOpen && record.terminalRuntimeID != nil && runtime.processAlive
        let busyLifecycle: Set<HarnessLifecycle.Phase> = [.finalizing, .finalizationNeedsOwner, .compacting]
        // While End Session runs or asks, or a compact runs, typed text would land in that workflow (review R2.5 H1).
        let lifecycleBusy = lifecycle.map { busyLifecycle.contains($0.phase) } ?? false
        self.init(terminal: live,
                  resume: !record.isOpen && record.providerSessionID != nil && record.provider != .other,
                  harnessLifecycle: harness != nil,
                  mission: record.missionBinding != nil,
                  sendPrompt: live && runtime.attention != .needsInput && !lifecycleBusy,
                  endSession: live && harness != nil && runtime.attention != .needsInput
                      && !(lifecycle.map { busyLifecycle.contains($0.phase) || $0.canCompact } ?? false),
                  compact: live && harness != nil && runtime.attention != .needsInput && runtime.attention != .working
                      && (lifecycle?.canCompact ?? false))
    }
}

/// Typed, deterministic failure classes of Control Core operations (TT19.2 quality rule).
public enum ControlError: Error, Codable, Hashable, Sendable {
    case sessionNotFound
    /// The session exists but the operation is not available (see `SessionCapabilities`).
    case unsupported(String)
    /// State changed under the caller (e.g. ended); refetch and retry.
    case stale
    case unavailable
}

/// In-process SessionService over a registry snapshot provider (the Core owner supplies it).
public struct LocalSessionService: SessionService {
    public typealias Snapshot = @Sendable () async -> AgentSessionRegistry
    public typealias HarnessLookup = @Sendable (AgentSessionRecord) -> HarnessProjection?

    private let snapshot: Snapshot
    private let harness: HarnessLookup

    public init(snapshot: @escaping Snapshot, harness: @escaping HarnessLookup = { _ in nil }) {
        self.snapshot = snapshot
        self.harness = harness
    }

    public func listSessions(project: UUID?) async -> [AgentSessionView] {
        let registry = await snapshot()
        return registry.records.values
            .filter { project == nil || $0.projectID == project }
            .sorted { ($0.isOpen ? 0 : 1, -$0.lastSeenAt.timeIntervalSince1970) < ($1.isOpen ? 0 : 1, -$1.lastSeenAt.timeIntervalSince1970) }
            .map { view($0, registry) }
    }

    public func getSession(_ id: SwitchStationSessionID) async throws(ControlError) -> AgentSessionView {
        let registry = await snapshot()
        guard let record = registry.session(id) else { throw .sessionNotFound }
        return view(record, registry)
    }

    public func getCapabilities(_ id: SwitchStationSessionID) async throws(ControlError) -> SessionCapabilities {
        try await getSession(id).capabilities
    }

    private func view(_ record: AgentSessionRecord, _ registry: AgentSessionRegistry) -> AgentSessionView {
        AgentSessionView(record: record, runtime: registry.runtime[record.id] ?? AgentSessionRuntime(), harness: harness(record))
    }
}
