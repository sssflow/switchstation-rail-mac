import CryptoKit
import Foundation

/// Where a project opens by default (T-PRJ-04). Decides the default launch, never exclusivity:
/// sessions from any host still join the project.
public enum PreferredHost: String, Codable, CaseIterable, Sendable {
    /// SwitchStation Workspace. Saved as "sidepulseTerminal" before RB-11 - still read (`init(from:)`).
    case workspace
    case cursor
    case vscode
    case antigravity
    case other
    case askEveryTime

    public var displayName: String {
        switch self {
        case .workspace: "SwitchStation Workspace"
        case .cursor: "Cursor"
        case .vscode: "VS Code"
        case .antigravity: "Antigravity"
        case .other: "Other"
        case .askEveryTime: "Ask Every Time"
        }
    }

    /// Opening the project needs the user to pick a host first.
    public var asksOnOpen: Bool { self == .askEveryTime }

    /// Opens in an external editor/IDE: Sidepulse can only focus its window, not a terminal (ADR-019 §3).
    public var isExternal: Bool {
        switch self {
        case .cursor, .vscode, .antigravity, .other: true
        case .workspace, .askEveryTime: false
        }
    }
}

/// Project priority (ADR-019 §4): identity only, used to sort Projects mode. Sessions have none (ADR-008).
public enum ProjectPriority: Int, Codable, CaseIterable, Comparable, Sendable {
    case p1 = 1, p2 = 2, p3 = 3

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Aggregate runtime state of a project (T-PRJ-03). Never persisted.
public enum ProjectRuntimeState: String, Codable, CaseIterable, Sendable {
    case needsAttention
    case working
    case idle
    case notRunning

    /// needsAttention > working > idle > notRunning.
    public static func aggregate(_ states: some Sequence<ProjectRuntimeState>) -> ProjectRuntimeState {
        states.min { $0.rank < $1.rank } ?? .notRunning
    }

    var rank: Int {
        switch self {
        case .needsAttention: 0
        case .working: 1
        case .idle: 2
        case .notRunning: 3
        }
    }
}

/// The root entity (T-PRJ-01, `product.md` T8). Exists whether or not anything is running.
/// Workspace and Harness profiles are opaque references owned elsewhere (Terminal / Harness);
/// runtime state is computed (`ProjectRuntime`), never stored here.
public struct SwitchStationProject: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    /// Realpath of the project root (`ProjectPath.normalized`). Unique within a registry.
    public var rootPath: String
    /// Emoji or 1–2 letters; `nil` → monogram from the name.
    public var icon: String?
    /// Hex `#RRGGBB`; `nil` → derived from the root path.
    public var accent: String?
    public var priority: ProjectPriority?
    public var preferredHost: PreferredHost
    /// Terminal-owned workspace state reference (T-WIN-03/04).
    public var workspaceProfileID: String?
    /// Harness profile reference (T-HAR-01). Reference only - no Harness content.
    public var harnessProfileID: String?
    /// The icon picked on the Rail (U09) or in Project Settings (U16) - one source for both apps
    /// (ADR-021 Am. 1). `nil` → Automatic (repo logo or monogram).
    public var iconChoice: ProjectIconOverride?
    /// Unused since ADR-021 Am. 2 (agents in columns are always followed); kept so files that carry it still
    /// round-trip. Missing = on.
    public var monitorAgents: Bool
    /// Free limits (Batch 58, ADR-026 §6): set when the user activates the project (Hub `Kez7f`), so it counts as the
    /// most recent. `nil` → its last use decides.
    public var activatedAt: Date?
    /// Free limits: the user set it inactive to activate another. Inactive = saved and readable, not opened in a
    /// Workspace window; nothing is deleted.
    public var inactive: Bool = false

    public init(id: UUID = UUID(), name: String, rootPath: String, icon: String? = nil, accent: String? = nil,
                priority: ProjectPriority? = nil, preferredHost: PreferredHost = .askEveryTime,
                workspaceProfileID: String? = nil, harnessProfileID: String? = nil,
                iconChoice: ProjectIconOverride? = nil, monitorAgents: Bool = true) {
        self.id = id
        self.name = name
        self.rootPath = rootPath
        self.icon = icon
        self.accent = accent
        self.priority = priority
        self.preferredHost = preferredHost
        self.workspaceProfileID = workspaceProfileID
        self.harnessProfileID = harnessProfileID
        self.iconChoice = iconChoice
        self.monitorAgents = monitorAgents
    }

    public var rootURL: URL { URL(fileURLWithPath: rootPath, isDirectory: true) }

    private enum CodingKeys: String, CodingKey {
        case id, name, rootPath, icon, accent, priority, preferredHost, workspaceProfileID, harnessProfileID, iconChoice, monitorAgents
        case activatedAt, inactive
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(rootPath, forKey: .rootPath)
        try c.encodeIfPresent(icon, forKey: .icon)
        try c.encodeIfPresent(accent, forKey: .accent)
        try c.encodeIfPresent(priority, forKey: .priority)
        try c.encode(preferredHost, forKey: .preferredHost)
        try c.encodeIfPresent(workspaceProfileID, forKey: .workspaceProfileID)
        try c.encodeIfPresent(harnessProfileID, forKey: .harnessProfileID)
        try c.encodeIfPresent(iconChoice, forKey: .iconChoice)
        try c.encode(monitorAgents, forKey: .monitorAgents)
        try c.encodeIfPresent(activatedAt, forKey: .activatedAt)
        if inactive { try c.encode(true, forKey: .inactive) }
    }

    /// Tolerant decode: a host or priority written by a newer build falls back instead of dropping the project.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        rootPath = try c.decode(String.self, forKey: .rootPath)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        accent = try c.decodeIfPresent(String.self, forKey: .accent)
        priority = (try? c.decodeIfPresent(ProjectPriority.self, forKey: .priority)) ?? nil
        preferredHost = (try? c.decodeIfPresent(PreferredHost.self, forKey: .preferredHost)) ?? .askEveryTime
        workspaceProfileID = try c.decodeIfPresent(String.self, forKey: .workspaceProfileID)
        harnessProfileID = try c.decodeIfPresent(String.self, forKey: .harnessProfileID)
        iconChoice = (try? c.decodeIfPresent(ProjectIconOverride.self, forKey: .iconChoice)) ?? nil
        monitorAgents = (try? c.decodeIfPresent(Bool.self, forKey: .monitorAgents)) ?? true
        activatedAt = (try? c.decodeIfPresent(Date.self, forKey: .activatedAt)) ?? nil
        inactive = (try? c.decodeIfPresent(Bool.self, forKey: .inactive)) ?? false
    }
}

extension PreferredHost {
    /// Registries written before RB-11 say "sidepulseTerminal".
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if raw == "sidepulseTerminal" { self = .workspace; return }
        guard let host = PreferredHost(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown host \(raw)"))
        }
        self = host
    }
}

extension SwitchStationProject {
    /// UUIDv5-shaped SHA-256 of the root path: the same unregistered folder always gets the same id, in Workspace
    /// (its workspace file) and in Core (its AgentSessions, ADR-054).
    public static func stableID(root: String) -> UUID {
        var b = Array(SHA256.hash(data: Data(root.utf8)).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
