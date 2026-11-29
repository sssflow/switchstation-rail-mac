import Foundation

/// An agent provider (ADR-077). An open set: a provider is known when `ProviderRegistry` has an adapter for it,
/// so a packet or hook argument naming anything else is rejected exactly as before. The raw value is the word on
/// the wire and in hook commands (`--provider claude`), so it never changes for an existing provider.
public struct ProviderID: RawRepresentable, Hashable, Codable, Sendable, CaseIterable, CustomStringConvertible {
    public let rawValue: String

    /// Known providers only; nil for an id with no adapter.
    public init?(rawValue: String) {
        guard ProviderRegistry.find(rawValue) != nil else { return nil }
        self.rawValue = rawValue
    }

    init(known rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let id = ProviderID(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown provider"))
        }
        self = id
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    public static let claude = ProviderID(known: "claude")
    public static let codex = ProviderID(known: "codex")
    public static let antigravity = ProviderID(known: "antigravity")

    /// Every provider with an adapter, in display order.
    public static var allCases: [ProviderID] { ProviderRegistry.all.map(\.id) }

    public var description: String { rawValue }

    public var adapter: any ProviderAdapter { ProviderRegistry.adapter(self) }
    /// "Claude" / "Codex": session labels, tooltips.
    public var displayName: String { adapter.displayName }
    /// "Claude Code" / "Codex": the integration's name in Integrations and the menu bar.
    public var integrationName: String { adapter.integrationName }
    public var fallbackLabel: String { "\(displayName) Session" }
    public var capabilities: ProviderCapabilities { adapter.capabilities }
    public var supportLevel: SupportLevel { adapter.profile.level }
}

/// What an adapter's signals allow beyond the shared hook path (ADR-078, ADR-079). The public support profile
/// (Full / Partial / Basic) is added with the Integrations design (Batch 131).
public struct ProviderCapabilities: Equatable, Sendable {
    /// The provider runs hooks under one shared daemon, not under the agent's terminal (Codex 0.164+): the hook's
    /// process chain, agent pid and Workspace column hint do not identify the session's terminal, so the Rail
    /// never concludes "headless" from them and binds a Workspace column by the agent's process name instead.
    public var hooksShareDaemon: Bool
    /// `p_comm` names of the agent process, used to find the Workspace column that runs it.
    public var agentProcessNames: [String]

    public init(hooksShareDaemon: Bool, agentProcessNames: [String]) {
        self.hooksShareDaemon = hooksShareDaemon
        self.agentProcessNames = agentProcessNames
    }
}

/// Where and how a lifecycle-hook provider keeps its user-level hook config.
public struct HookConfigSpec: Equatable, Sendable {
    public enum Format: Equatable, Sendable {
        /// `{"hooks": {"<Event>": [{"matcher"?, "hooks": [{type, command}]}]}}` - Claude Code, Codex, Gemini CLI.
        case grouped
        /// `{"<hook name>": {"<Event>": [{type, command}]}}` - Antigravity: SwitchStation owns one named entry;
        /// `toolEvents` take the `[{matcher, hooks: [{type, command}]}]` form instead.
        case named(toolEvents: Set<String>)
    }

    /// Relative to the home directory, e.g. `.claude/settings.json`.
    public var relativePath: String
    /// Hook events SwitchStation installs one handler for.
    public var events: [String]
    public var format: Format

    public init(relativePath: String, events: [String], format: Format = .grouped) {
        self.relativePath = relativePath
        self.events = events
        self.format = format
    }
}

/// One provider's integration (ADR-077, Batch 129 coupling report §5): pure data and functions, compiled into the
/// Rail and the hook bridge. No third-party code is loaded. Writing config files stays in
/// `HookIntegrationManager` (backup, invalid JSON refused, symlink-safe), which reads `hookConfig`.
public protocol ProviderAdapter: Sendable {
    var id: ProviderID { get }
    var displayName: String { get }
    var integrationName: String { get }
    var capabilities: ProviderCapabilities { get }
    /// What Rail can see (Integrations, `SUPPORT.md`); the support level follows from it.
    var profile: CapabilityProfile { get }
    var hookConfig: HookConfigSpec { get }
    /// Provider hook event name → normalized event.
    var hookEvents: [String: AgentEventType] { get }
    /// Payload key of the provider's session id.
    var sessionIDKey: String { get }
    /// Payload key of the hook event name.
    var eventNameKey: String { get }
    /// What the hook bridge prints for this provider. `nil` = nothing (Claude Code and Codex feed hook output to
    /// the model). Antigravity requires a JSON reply on every hook, so it gets `{}`: no decision, no effect.
    var hookStdout: String? { get }
    /// Environment variable with the agent's launch directory (stable across `cd`), read by the hook bridge.
    var projectDirEnvironmentKey: String? { get }
    /// The provider runs new hooks only after the user trusts them inside the provider: the step shown, e.g.
    /// "Run codex, type /hooks and approve". nil when hooks run as soon as they are installed.
    var hookApprovalStep: String? { get }
    /// How many of SwitchStation's hooks of `channel` the provider has not approved yet. Read-only.
    func unapprovedHookCount(hooksURL: URL, hooksRoot: [String: Any], channel: SwitchStationChannel) -> Int
}

extension ProviderAdapter {
    public var sessionIDKey: String { "session_id" }
    public var eventNameKey: String { "hook_event_name" }
    public var hookStdout: String? { nil }
    public var projectDirEnvironmentKey: String? { nil }
    public var hookApprovalStep: String? { nil }
    public func unapprovedHookCount(hooksURL: URL, hooksRoot: [String: Any], channel: SwitchStationChannel) -> Int { 0 }

    public func eventType(hookEventName: String) -> AgentEventType? { hookEvents[hookEventName] }
}

public enum ProviderRegistry {
    /// Every provider the Rail integrates, in the display order of Integrations and the menu bar.
    public static let all: [any ProviderAdapter] = [ClaudeAdapter(), CodexAdapter(), AntigravityAdapter()]

    public static func adapter(_ id: ProviderID) -> any ProviderAdapter {
        // A ProviderID only exists for a registered adapter (failable init), so this always finds one.
        find(id.rawValue)!
    }

    static func find(_ rawValue: String) -> (any ProviderAdapter)? {
        all.first { $0.id.rawValue == rawValue } ?? testing.adapter(rawValue)
    }

    /// Tests only: an extra adapter that shared code must handle without a change (T.AF.1, provider #3 gate).
    /// Never listed in `all`, so Integrations and the menu bar are unaffected.
    static func registerForTesting(_ adapter: any ProviderAdapter) { testing.add(adapter) }

    private static let testing = TestingAdapters()

    private final class TestingAdapters: @unchecked Sendable {
        private let lock = NSLock()
        private var adapters: [String: any ProviderAdapter] = [:]

        func add(_ adapter: any ProviderAdapter) {
            lock.lock(); defer { lock.unlock() }
            adapters[adapter.id.rawValue] = adapter
        }

        func adapter(_ rawValue: String) -> (any ProviderAdapter)? {
            lock.lock(); defer { lock.unlock() }
            return adapters[rawValue]
        }
    }
}
