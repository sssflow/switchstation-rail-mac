import Foundation
import SwitchStationKit

/// Control Core owner of the AgentSession registry (ADR-054, Remote R2). Lives in the Rail because the Rail
/// already receives every hook packet and talks to Workspace. Keeps the registry in memory (with its transient
/// attention / liveness) and holds the single-writer lease on `agent-sessions.json`; saves only durable changes,
/// coalesced. Ids, timestamps and Mission ids only - no paths, no content.
@MainActor
public final class AgentSessionHub {
    public private(set) var registry = AgentSessionRegistry()
    private var writer: AgentSessionStore.Writer?
    private var savedRevision = -1
    private var saveScheduled = false
    private var pruneTimer: Timer?
    private var livenessTimer: Timer?
    /// Agent process per open AgentSession. The Rail's own liveness forgets a session at SessionEnd (which
    /// fires every headless turn), so the registry checks its sessions itself.
    private var liveness = AgentLiveness()
    private struct MissionColumn: Hashable { let terminalID: UUID; let missionID: String }
    private var missionOwners: [MissionColumn: SwitchStationSessionID] = [:]
    private let url: URL
    /// Session ids changed (new, re-found, ended): the bridge re-sends its `agents` lists.
    public var onChange: () -> Void = {}
    /// Diagnostics (counts and outcomes only); the app routes it to its log.
    public var log: (String) -> Void = { _ in }
    /// Project root by id, for the optional Harness projection.
    public var projectRoot: (UUID) -> String? = { _ in nil }

    public init(url: URL = AgentSessionStore.defaultURL()) { self.url = url }

    /// An error for the log: the store's own cases (codes only), else domain + code. A Foundation error's message
    /// can carry the file path, which holds the user name.
    nonisolated static func describe(_ error: Error) -> String {
        if let store = error as? AgentSessionStore.StoreError { return "\(store)" }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    public func start() {
        do {
            let writer = try AgentSessionStore.Writer.acquire(url)
            let (loaded, outcome) = try writer.load()
            self.writer = writer
            registry = loaded
            log("agent sessions: \(outcome) (\(loaded.records.count))")
        } catch {
            // Another owner (a second Rail) or a newer schema: run in memory, never overwrite.
            log("agent sessions: in memory only - \(Self.describe(error))")
        }
        registry.prune(now: Date())
        persistSoon()
        livenessTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.sweepDeadAgents() }
        }
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in
                self?.registry.prune(now: Date())
                self?.persistSoon()
            }
        }
    }

    public func stop() {
        pruneTimer?.invalidate()
        livenessTimer?.invalidate()
        persistNow()
        writer?.release()
        writer = nil
    }

    // MARK: inputs

    public func ingest(_ event: AgentEvent, projectID: UUID, terminalID: UUID?, agent: AgentProcess.Info?) {
        let agent = AgentSessionFeed.trustedAgent(agent)
        let id = apply(AgentSessionFeed.event(event, projectID: projectID, terminalID: terminalID, agentPID: agent?.pid))
        if let id { liveness.note(session: id.description, agent: agent) }
    }

    public func sweepDeadAgents(current: (Int32) -> AgentProcess.Info? = AgentProcess.info) {
        let open = Set(registry.records.values.filter(\.isOpen).map(\.id.description))
        for key in liveness.dead(open: open, current: current) {
            guard let raw = UUID(uuidString: key), let r = registry.session(SwitchStationSessionID(raw)),
                  let sid = r.providerSessionID else { continue }
            apply(.agentExited(provider: r.provider, providerSessionID: sid, at: Date()))
        }
    }

    public func attention(provider: ProviderID, sessionID: String, state: SessionState) {
        registry.apply(.attention(provider: AgentSessionFeed.provider(provider), providerSessionID: sessionID,
                                  AgentSessionFeed.attention(state)))
    }

    /// The bridge bound a column to a session (pid ancestry, Codex fallback). Only sessions the registry already
    /// knows are attached: the store publishes a new session before `onApplied` delivers its SessionStart, and
    /// creating it here would lose the start `source` (a /clear would split into a new id).
    public func bound(railID: String, to ref: TerminalRef) {
        guard let (provider, sid) = Self.split(railID),
              let record = registry.session(provider: AgentSessionFeed.provider(provider), providerSessionID: sid) else { return }
        apply(.providerActivity(provider: record.provider, providerSessionID: sid, projectID: record.projectID,
                                terminalID: ref.terminalID, agentPID: nil, at: Date()))
    }

    /// The bridge lost these sessions' columns while the Rail still had them (column gone, Codex fallback gave
    /// up): only those sessions end, never another agent that now runs in the same column.
    public func sessionsLost(_ railIDs: [String]) {
        for railID in railIDs {
            guard let (provider, sid) = Self.split(railID) else { continue }
            apply(.agentExited(provider: AgentSessionFeed.provider(provider), providerSessionID: sid, at: Date()))
        }
    }

    /// The columns' terminal runtimes are gone (window closed, Workspace quit).
    public func terminalsEnded(_ terminalIDs: [UUID]) {
        for t in terminalIDs { apply(.terminalRuntimeEnded(terminalID: t, at: Date())) }
    }

    public func resumeIntent(terminalID: UUID, provider: String, sessionID: String) {
        guard let p = ProviderID(rawValue: provider), AgentSessionFeed.isValidResumeID(sessionID) else { return }
        apply(.resumeIntent(terminalID: terminalID, provider: AgentSessionFeed.provider(p), providerSessionID: sessionID, at: Date()))
    }

    public func bindMission(terminalID: UUID, binding: MissionBinding) {
        guard AgentSessionFeed.isValidMissionBinding(binding) else { log("mission bind refused: bad id"); return }
        // The Mission goes to the agent open in the column when its badge first shows there (or the first one to
        // open after); a later agent in the same column never inherits it.
        let key = MissionColumn(terminalID: terminalID, missionID: binding.missionID)
        if let owner = missionOwners[key] {
            if registry.session(owner)?.missionBinding != binding { apply(.bindMission(owner, binding)) }
            return
        }
        guard let record = registry.openSession(inTerminal: terminalID) else { return }
        missionOwners[key] = record.id
        if record.missionBinding != binding { apply(.bindMission(record.id, binding)) }
    }

    // MARK: reads

    public func id(provider: ProviderID, sessionID: String) -> SwitchStationSessionID? {
        registry.session(provider: AgentSessionFeed.provider(provider), providerSessionID: sessionID)?.id
    }

    /// Read side of the Control Core (TT19.2) for in-process clients (Mac Control Center, R2.5).
    public func service() -> LocalSessionService {
        let frozen = registry
        let roots = Dictionary(uniqueKeysWithValues: Set(frozen.records.values.map(\.projectID)).compactMap { id in projectRoot(id).map { (id, $0) } })
        return LocalSessionService(snapshot: { frozen }, harness: { record in
            guard let root = roots[record.projectID],
                  let dir = HarnessProjectionReader.sessionsDir(projectRoot: URL(fileURLWithPath: root)) else { return nil }
            return HarnessProjectionReader.read(sessionsDir: dir, record: record)
        })
    }

    // MARK: Control Center (U24, ADR-055)

    /// Sessions a Control Core client may show: open ones and those ended in the last 7 days, newest first, capped
    /// so the list fits one IPC message. Harness lifecycle read from the project's own files (data only).
    public static let controlListLimit = 120
    public static let controlEndedWindow: TimeInterval = 7 * 86_400

    public func controlSessions(now: Date = Date()) -> [ControlSession] {
        let records = registry.records.values
            .filter { $0.isOpen || now.timeIntervalSince($0.endedAt ?? now) <= Self.controlEndedWindow }
            .sorted { ($0.isOpen ? 0 : 1, -$0.lastSeenAt.timeIntervalSince1970) < ($1.isOpen ? 0 : 1, -$1.lastSeenAt.timeIntervalSince1970) }
            .prefix(Self.controlListLimit)
        var dirs: [UUID: URL?] = [:]
        let list = records.map { view($0, now: now, dirs: &dirs).control }
        let live = Set(list.compactMap(\.providerSessionID))
        lifecycleCache = lifecycleCache.filter { live.contains(($0.key as NSString).lastPathComponent) }
        return list
    }

    /// Deterministic answer to a client action: where to act, queue, resume, or a typed failure.
    public func handle(_ request: ControlRequest, now: Date = Date()) -> ControlOutcome {
        guard let record = registry.session(request.sessionID) else { return .failed(.sessionNotFound) }
        var dirs: [UUID: URL?] = [:]
        let v = view(record, now: now, dirs: &dirs)
        let caps = v.capabilities
        let working = v.runtime.attention == .working
        func column(_ allowed: Bool, _ what: String, queue: Bool = false) -> ControlOutcome {
            guard allowed else { return .failed(record.isOpen ? .unsupported(what) : .stale) }
            guard let terminal = record.terminalRuntimeID else { return .failed(.unsupported("terminal")) }
            return queue && working ? .queued(projectID: record.projectID, terminalID: terminal)
                : .ready(projectID: record.projectID, terminalID: terminal)
        }
        switch request.action {
        case .focus: return column(caps.terminal, "terminal")
        case .sendPrompt: return column(caps.sendPrompt, "sendPrompt", queue: true)
        case .endSession: return column(caps.endSession, "endSession", queue: true)
        case .compact: return column(caps.compact, "compact")
        case .resume:
            guard caps.resume, let sid = record.providerSessionID else { return .failed(record.isOpen ? .stale : .unsupported("resume")) }
            return .resume(projectID: record.projectID, provider: record.provider, providerSessionID: sid)
        case .stillWorking, .notWorking, .reviewed:
            return .failed(.unsupported(request.action.rawValue))   // the Rail store keeps that state: `stillWorking(_:sessions:mark:)`
        }
    }

    /// Still Working from Workspace / a phone (R-APP-035, POL-04): the Rail session behind this registry session is
    /// marked like the Rail's own menu item does (`mark` = `SessionStore.markStillWorking`, which re-checks Done / idle).
    /// Also Mark Not Working (`mark` = `SessionStore.markNotWorking`, R-APP-035b) and Mark Reviewed from a phone
    /// (`mark` = `SessionStore.markDone`: Done → idle, nothing else; Batch 149, R-MOB-69).
    public func stillWorking(_ request: ControlRequest, sessions: [String: AgentSession], mark: (String) -> Bool) -> ControlOutcome {
        guard let record = registry.session(request.sessionID) else { return .failed(.sessionNotFound) }
        guard record.isOpen else { return .failed(.stale) }
        guard let rail = sessions.values.first(where: { id(provider: $0.provider, sessionID: $0.sourceSessionId) == request.sessionID }) else {
            return .failed(.unsupported(request.action.rawValue))
        }
        return mark(rail.id) ? .applied : .failed(.unsupported(request.action.rawValue))
    }

    /// The Rail's Still Working mark, so clients can say "marked" and offer Mark not working (R-APP-035b).
    public func marked(provider: ProviderID, sessionID: String, _ on: Bool) {
        registry.setMarkedStillWorking(provider: AgentSessionFeed.provider(provider), providerSessionID: sessionID, on)
    }

    private func view(_ record: AgentSessionRecord, now: Date, dirs: inout [UUID: URL?]) -> AgentSessionView {
        if dirs[record.projectID] == nil {
            dirs[record.projectID] = projectRoot(record.projectID).flatMap { HarnessProjectionReader.sessionsDir(projectRoot: URL(fileURLWithPath: $0)) }
        }
        let dir = dirs[record.projectID] ?? nil
        // A Harness project whose session has not onboarded yet has no record: still a Harness session, lifecycle
        // `unknown` (Onboarded is the step to do), never "this project has no Harness".
        let harness = dir.map { HarnessProjectionReader.read(sessionsDir: $0, record: record) ?? HarnessProjection(lane: nil, user: nil, ended: false) }
        let lifecycle = dir.map { d in
            record.providerSessionID.flatMap { cachedLifecycle(d, $0, now: now) }
                ?? HarnessLifecycle(phase: .unknown, onboarded: false, finalized: false, canCompact: false)
        }
        return AgentSessionView(record: record, runtime: registry.runtime[record.id] ?? AgentSessionRuntime(), harness: harness, lifecycle: lifecycle)
    }

    /// Lifecycle files change only on hook / workflow steps: re-read when their modification times change
    /// (a running compact is always re-folded, its timeout depends on `now`).
    private var lifecycleCache: [String: (stamp: [Date?], value: HarnessLifecycle?)] = [:]

    private func cachedLifecycle(_ dir: URL, _ sid: String, now: Date) -> HarnessLifecycle? {
        let files = ["\(sid).json", "\(sid).events.jsonl", "\(sid).end.json"].map { dir.appendingPathComponent($0).path }
        let stamp = files.map { (try? FileManager.default.attributesOfItem(atPath: $0)[.modificationDate]) as? Date }
        let key = dir.path + "/" + sid
        if let hit = lifecycleCache[key], hit.stamp == stamp, hit.value?.phase != .compacting { return hit.value }
        let value = HarnessLifecycle.read(sessionsDir: dir, providerSessionID: sid, now: now)
        lifecycleCache[key] = (stamp, value)
        return value
    }

    // MARK: private

    @discardableResult
    private func apply(_ event: AgentSessionEvent) -> SwitchStationSessionID? {
        let before = registry.durableRevision
        let id = registry.apply(event)
        if registry.durableRevision != before {
            persistSoon()
            onChange()
        }
        return id
    }

    private func persistSoon() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MainActor.assumeIsolated { [weak self] in
                self?.saveScheduled = false
                self?.persistNow()
            }
        }
    }

    /// Saves now if anything durable changed (the app saves at quit; tests call it directly).
    public func persistNow() {
        guard let writer, registry.durableRevision != savedRevision else { return }
        do {
            try writer.save(registry)
            savedRevision = registry.durableRevision
        } catch {
            log("agent sessions: save failed - \(Self.describe(error))")
        }
    }

    public static func split(_ railID: String) -> (ProviderID, String)? {
        guard let i = railID.firstIndex(of: ":"), let p = ProviderID(rawValue: String(railID[..<i])) else { return nil }
        let sid = String(railID[railID.index(after: i)...])
        return sid.isEmpty ? nil : (p, sid)
    }
}
