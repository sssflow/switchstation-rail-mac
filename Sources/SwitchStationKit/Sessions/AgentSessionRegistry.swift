import Foundation

// AgentSession registry (ADR-054, Remote R2): one SwitchStationSessionID per agent session, folded from
// hook / liveness / Workspace signals. Ported from the spike S1 prototype.

/// Signals the registry folds. Rail (hook packets, liveness), Workspace (columns, restore) and
/// Missions feed them; none of them carries chat content.
public enum AgentSessionEvent: Sendable {
    /// SessionStart hook (or the first packet of a session Rail had not seen).
    case providerStarted(provider: AgentSessionProvider, providerSessionID: String, source: ProviderStartSource,
                         projectID: UUID, terminalID: UUID?, agentPID: Int32?, at: Date)
    /// Any other hook packet (prompt, stop, tool, SessionEnd). Never ends the session: in headless mode
    /// SessionEnd fires after every turn (spike S0). A terminal hint attaches an open session to it.
    case providerActivity(provider: AgentSessionProvider, providerSessionID: String,
                          projectID: UUID, terminalID: UUID?, agentPID: Int32?, at: Date)
    /// Rail attention change. Transient; identity is not touched.
    case attention(provider: AgentSessionProvider, providerSessionID: String, AgentSessionRuntime.Attention)
    /// Liveness sweep saw the agent process gone.
    case agentExited(provider: AgentSessionProvider, providerSessionID: String, at: Date)
    /// Workspace view of a terminal runtime closed / reopened (Session Host keeps the PTY alive).
    case viewDetached(terminalID: UUID)
    case viewAttached(terminalID: UUID)
    /// The terminal runtime itself is gone (today: column closed, PTY killed).
    case terminalRuntimeEnded(terminalID: UUID, at: Date)
    /// Workspace restored a column and typed `claude --resume <id>` / `codex resume <id>` into it.
    case resumeIntent(terminalID: UUID, provider: AgentSessionProvider, providerSessionID: String, at: Date)
    case bindMission(SwitchStationSessionID, MissionBinding?)
}

public struct ResumeIntent: Codable, Equatable, Sendable {
    public var provider: AgentSessionProvider
    public var providerSessionID: String
    public var at: Date
}

/// Pure fold of registry events. Value type: callers persist it with `AgentSessionStore`.
public struct AgentSessionRegistry: Sendable {
    public private(set) var records: [SwitchStationSessionID: AgentSessionRecord] = [:]
    public private(set) var resumeIntents: [UUID: ResumeIntent] = [:]
    /// "provider:psid" (current and earlier ids) → session. Rebuilt on load, not persisted.
    private var index: [String: SwitchStationSessionID] = [:]
    /// Transient, rebuilt from live signals.
    public private(set) var runtime: [SwitchStationSessionID: AgentSessionRuntime] = [:]
    private var agentPIDs: [SwitchStationSessionID: Int32] = [:]

    public static let resumeIntentWindow: TimeInterval = 600
    public static let endedRetention: TimeInterval = 30 * 86_400
    public static let missionRetention: TimeInterval = 90 * 86_400
    /// An open record not seen for this long counts as ended (missed exit while Rail was off).
    public static let staleOpen: TimeInterval = 7 * 86_400
    /// `lastSeenAt` alone becomes a durable change at most this often.
    public static let lastSeenPersistInterval: TimeInterval = 300

    /// Bumped on every change worth persisting; the owner saves when it moves. Attention, liveness
    /// and frequent `lastSeenAt` touches do not bump it.
    public private(set) var durableRevision = 0
    private var persistedLastSeen: [SwitchStationSessionID: Date] = [:]

    public init() {}

    public init(records: [AgentSessionRecord], resumeIntents: [UUID: ResumeIntent]) {
        for r in records { self.records[r.id] = r; persistedLastSeen[r.id] = r.lastSeenAt }
        self.resumeIntents = resumeIntents
        rebuildIndex()
    }

    // MARK: lookups

    public func session(_ id: SwitchStationSessionID) -> AgentSessionRecord? { records[id] }

    public func session(provider: AgentSessionProvider, providerSessionID: String) -> AgentSessionRecord? {
        index[Self.key(provider, providerSessionID)].flatMap { records[$0] }
    }

    public func openSession(inTerminal terminalID: UUID) -> AgentSessionRecord? {
        records.values.filter { $0.isOpen && $0.terminalRuntimeID == terminalID }
            .max { $0.lastSeenAt < $1.lastSeenAt }
    }

    public func sessions(project: UUID) -> [AgentSessionRecord] {
        records.values.filter { $0.projectID == project }.sorted { $0.createdAt < $1.createdAt }
    }

    // MARK: fold

    /// The Rail's Still Working mark for a session (R-APP-035b). Returns the id when it changed.
    @discardableResult
    public mutating func setMarkedStillWorking(provider p: AgentSessionProvider, providerSessionID psid: String, _ on: Bool) -> SwitchStationSessionID? {
        guard let id = index[Self.key(p, psid)], runtime[id, default: .init()].markedStillWorking != on else { return nil }
        runtime[id, default: .init()].markedStillWorking = on
        return id
    }

    @discardableResult
    public mutating func apply(_ event: AgentSessionEvent) -> SwitchStationSessionID? {
        switch event {
        case let .providerStarted(p, psid, source, project, terminal, pid, at):
            return started(p, psid, source, project, terminal, pid, at)
        case let .providerActivity(p, psid, project, terminal, pid, at):
            guard let id = index[Self.key(p, psid)] else {
                return started(p, psid, .unknown, project, terminal, pid, at)
            }
            // Activity proves the agent is alive: an ended record (a spurious end) reopens, unless another agent
            // now holds the column it reports (a late packet of the replaced agent must not evict the new one).
            if records[id]?.isOpen == false {
                let column = terminal ?? records[id]?.terminalRuntimeID
                if let column, let other = openSession(inTerminal: column), other.id != id { return id }
                reopen(id)
            }
            // A terminal learned later (Codex column fallback, a resync) attaches the session.
            if let terminal { attach(id, to: terminal, at: at) }
            touch(id, at: at, pid: pid)
            return id
        case let .attention(p, psid, attention):
            guard let id = index[Self.key(p, psid)] else { return nil }
            runtime[id, default: .init()].attention = attention
            return id
        case let .agentExited(p, psid, at):
            guard let id = index[Self.key(p, psid)] else { return nil }
            end(id, at: at)
            return id
        case let .viewDetached(t):
            guard let id = openSession(inTerminal: t)?.id else { return nil }
            runtime[id, default: .init()].terminalAttached = false
            return id
        case let .viewAttached(t):
            guard let id = openSession(inTerminal: t)?.id else { return nil }
            runtime[id, default: .init()].terminalAttached = true
            return id
        case let .terminalRuntimeEnded(t, at):
            if resumeIntents.removeValue(forKey: t) != nil { durableRevision += 1 }
            let open = records.values.filter { $0.isOpen && $0.terminalRuntimeID == t }.map(\.id)
            for id in open { end(id, at: at) }
            return open.first
        case let .resumeIntent(t, p, psid, at):
            resumeIntents[t] = ResumeIntent(provider: p, providerSessionID: psid, at: at)
            durableRevision += 1
            return index[Self.key(p, psid)]
        case let .bindMission(id, binding):
            guard records[id] != nil else { return nil }
            if records[id]?.missionBinding != binding { records[id]?.missionBinding = binding; durableRevision += 1 }
            return id
        }
    }

    /// Drops ended sessions past retention (longer when a Mission was bound) and stale resume intents.
    public mutating func prune(now: Date) {
        let before = (records.count, resumeIntents.count)
        for (id, r) in records where r.isOpen && now.timeIntervalSince(r.lastSeenAt) > Self.staleOpen {
            records[id]?.endedAt = r.lastSeenAt
            runtime[id]?.processAlive = false
            agentPIDs[id] = nil
            durableRevision += 1
        }
        for (id, r) in records {
            guard let ended = r.endedAt else { continue }
            let keep = r.missionBinding == nil ? Self.endedRetention : Self.missionRetention
            if now.timeIntervalSince(ended) > keep {
                records[id] = nil; runtime[id] = nil; agentPIDs[id] = nil
            }
        }
        resumeIntents = resumeIntents.filter { now.timeIntervalSince($0.value.at) <= Self.resumeIntentWindow }
        if before != (records.count, resumeIntents.count) { durableRevision += 1 }
        rebuildIndex()
    }

    // MARK: private

    private mutating func started(_ p: AgentSessionProvider, _ psid: String, _ source: ProviderStartSource,
                                  _ project: UUID, _ terminal: UUID?, _ pid: Int32?, _ at: Date) -> SwitchStationSessionID {
        let key = Self.key(p, psid)
        // 1. Known provider id: same AgentSession, wherever it now runs (resume, Workspace relaunch).
        if let id = index[key] {
            if let terminal {
                attach(id, to: terminal, at: at)
                if resumeIntents.removeValue(forKey: terminal) != nil { durableRevision += 1 }
            }
            reopen(id)
            touch(id, at: at, pid: pid)
            return id
        }
        // 2. Same agent process got a new provider id (/clear, compact). Never for `resume`: an in-app
        //    /resume of an unseen older conversation keeps the pid but is a different conversation.
        if source != .resume, let cur = sameAgent(p, terminal: terminal, source: source, pid: pid) {
            rename(cur, to: psid, at: at, pid: pid)
            return cur
        }
        if let terminal {
            // 3. Workspace typed a resume into this terminal and the provider answered with a new id.
            if let intent = resumeIntents[terminal], intent.provider == p,
               at.timeIntervalSince(intent.at) <= Self.resumeIntentWindow,
               let id = index[Self.key(p, intent.providerSessionID)],
               records[id].map({ !$0.isOpen || $0.terminalRuntimeID == terminal }) == true {
                resumeIntents[terminal] = nil
                attach(id, to: terminal, at: at)
                rename(id, to: psid, at: at, pid: pid)
                reopen(id)
                return id
            }
        }
        // 4. New AgentSession; whatever ran in this terminal before is over.
        if let terminal, let prev = openSession(inTerminal: terminal) { end(prev.id, at: at) }
        if let terminal { resumeIntents[terminal] = nil }
        let id = SwitchStationSessionID()
        records[id] = AgentSessionRecord(id: id, projectID: project, provider: p, providerSessionID: psid,
                                         previousProviderSessionIDs: [], terminalRuntimeID: terminal,
                                         createdAt: at, lastSeenAt: at, endedAt: nil, missionBinding: nil)
        index[key] = id
        persistedLastSeen[id] = at
        durableRevision += 1
        var rt = AgentSessionRuntime()
        rt.processAlive = true
        rt.terminalAttached = terminal != nil
        runtime[id] = rt
        if let pid { agentPIDs[id] = pid }
        return id
    }

    private mutating func attach(_ id: SwitchStationSessionID, to terminal: UUID, at: Date) {
        // A terminal runs one agent at a time: whatever else is open there is over.
        for other in records.values where other.isOpen && other.terminalRuntimeID == terminal && other.id != id {
            end(other.id, at: at)
        }
        if records[id]?.terminalRuntimeID != terminal {
            records[id]?.terminalRuntimeID = terminal
            durableRevision += 1
        }
        runtime[id, default: .init()].terminalAttached = true
    }

    private mutating func rename(_ id: SwitchStationSessionID, to psid: String, at: Date, pid: Int32?) {
        guard var r = records[id] else { return }
        if let old = r.providerSessionID, old != psid {
            r.previousProviderSessionIDs.append(old)
            let overflow = r.previousProviderSessionIDs.count - AgentSessionRecord.maxLineage
            if overflow > 0 {
                for dropped in r.previousProviderSessionIDs.prefix(overflow) where index[Self.key(r.provider, dropped)] == id {
                    index[Self.key(r.provider, dropped)] = nil
                }
                r.previousProviderSessionIDs.removeFirst(overflow)
            }
        }
        r.providerSessionID = psid
        records[id] = r
        durableRevision += 1
        index[Self.key(r.provider, psid)] = id
        touch(id, at: at, pid: pid)
    }

    private mutating func touch(_ id: SwitchStationSessionID, at: Date, pid: Int32?) {
        if let last = records[id]?.lastSeenAt, at > last {
            records[id]?.lastSeenAt = at
            if at.timeIntervalSince(persistedLastSeen[id] ?? .distantPast) >= Self.lastSeenPersistInterval {
                persistedLastSeen[id] = at
                durableRevision += 1
            }
        }
        runtime[id, default: .init()].processAlive = true
        if let pid { agentPIDs[id] = pid }
    }

    private mutating func end(_ id: SwitchStationSessionID, at: Date) {
        guard records[id]?.isOpen == true else { return }
        records[id]?.endedAt = at
        runtime[id, default: .init()].processAlive = false
        agentPIDs[id] = nil
        durableRevision += 1
    }

    private mutating func reopen(_ id: SwitchStationSessionID) {
        guard records[id]?.isOpen == false else { return }
        records[id]?.endedAt = nil
        durableRevision += 1
    }

    /// The open session of the same agent process: in a terminal, the one open there (clear / compact
    /// or same pid); outside Workspace only a same-pid match is trusted.
    private func sameAgent(_ p: AgentSessionProvider, terminal: UUID?, source: ProviderStartSource, pid: Int32?) -> SwitchStationSessionID? {
        if let terminal {
            guard let cur = openSession(inTerminal: terminal), cur.provider == p else { return nil }
            let samePID = pid != nil && agentPIDs[cur.id] == pid
            return (source == .clear || source == .compact || samePID) ? cur.id : nil
        }
        guard let pid else { return nil }
        return records.values.first { $0.isOpen && $0.terminalRuntimeID == nil && $0.provider == p && agentPIDs[$0.id] == pid }?.id
    }

    private mutating func rebuildIndex() {
        index = [:]
        // Older sessions first so a provider id reused later points at the newest owner.
        for r in records.values.sorted(by: { $0.createdAt < $1.createdAt }) {
            for old in r.previousProviderSessionIDs { index[Self.key(r.provider, old)] = r.id }
            if let psid = r.providerSessionID { index[Self.key(r.provider, psid)] = r.id }
        }
    }

    static func key(_ p: AgentSessionProvider, _ psid: String) -> String { "\(p.rawValue):\(psid)" }
}
