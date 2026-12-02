import Foundation

/// The primary identity of one agent session across Rail, Workspace, Remote and Harness (TT19.1 rule 1).
public struct SwitchStationSessionID: Hashable, Codable, Sendable, CustomStringConvertible {
    public init?(uuidString: String) {
        guard let u = UUID(uuidString: uuidString) else { return nil }
        raw = u
    }
    public let raw: UUID
    public init(_ raw: UUID = UUID()) { self.raw = raw }
    public var description: String { raw.uuidString }

    public init(from decoder: Decoder) throws { raw = try decoder.singleValueContainer().decode(UUID.self) }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(raw)
    }
}

/// The agent behind a session. Rail adapters beyond Claude / Codex (ADR-077) are written as `other`, and an
/// unknown value read from a file or a newer peer decodes as `other` instead of failing the whole registry or
/// IPC message (Batch 129 coupling report §2.3).
public enum AgentSessionProvider: String, Codable, Sendable {
    case claude, codex, other

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AgentSessionProvider(rawValue: raw) ?? .other
    }
}

/// How a provider session started, as the SessionStart hook reports it (`source`).
public enum ProviderStartSource: String, Codable, Sendable { case startup, resume, clear, compact, unknown }

public struct MissionBinding: Codable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable { case coordinator, worker }
    public var missionID: String
    public var role: Role?
    public var taskID: String?
    public init(missionID: String, role: Role? = nil, taskID: String? = nil) {
        self.missionID = missionID; self.role = role; self.taskID = taskID
    }
}

/// Durable part of an AgentSession (persisted). Attention and runtime liveness are transient and
/// never stored here (TT19.1 rule 6).
public struct AgentSessionRecord: Codable, Equatable, Sendable {
    public let id: SwitchStationSessionID
    public var projectID: UUID
    public var provider: AgentSessionProvider
    /// Current provider session id (rule 2: an attribute, may change on /clear or a provider resume).
    public var providerSessionID: String?
    /// Earlier provider ids of the same AgentSession, oldest first (bounded).
    public var previousProviderSessionIDs: [String]
    /// Terminal runtime currently running this agent; nil when it runs outside Workspace.
    public var terminalRuntimeID: UUID?
    public var createdAt: Date
    public var lastSeenAt: Date
    public var endedAt: Date?
    public var missionBinding: MissionBinding?

    public var isOpen: Bool { endedAt == nil }
    public static let maxLineage = 16

    public init(id: SwitchStationSessionID, projectID: UUID, provider: AgentSessionProvider, providerSessionID: String?,
                previousProviderSessionIDs: [String] = [], terminalRuntimeID: UUID?, createdAt: Date, lastSeenAt: Date,
                endedAt: Date? = nil, missionBinding: MissionBinding? = nil) {
        self.id = id
        self.projectID = projectID
        self.provider = provider
        self.providerSessionID = providerSessionID
        self.previousProviderSessionIDs = previousProviderSessionIDs
        self.terminalRuntimeID = terminalRuntimeID
        self.createdAt = createdAt
        self.lastSeenAt = lastSeenAt
        self.endedAt = endedAt
        self.missionBinding = missionBinding
    }
}

/// Transient view state, rebuilt from live signals after a restart.
public struct AgentSessionRuntime: Equatable, Sendable {
    public enum Attention: String, Codable, Sendable { case idle, working, needsInput, needsFeedback }
    public var attention: Attention = .idle
    public var processAlive = false
    public var terminalAttached = false
    /// Working only because the owner marked it Still Working (Rail POL-04); the next Stop or prompt clears it.
    public var markedStillWorking = false
    public init() {}
}

/// Optional Harness projection (rule 4). nil = project has no Harness or no record for this session.
public struct HarnessProjection: Equatable, Sendable {
    public var lane: String?
    public var user: String?
    public var ended: Bool

    public init(lane: String?, user: String?, ended: Bool) {
        self.lane = lane
        self.user = user
        self.ended = ended
    }
}
