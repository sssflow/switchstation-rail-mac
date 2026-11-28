import Foundation

public enum AgentProvider: String, Codable, Sendable, CaseIterable {
    case claude
    case codex

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }

    public var fallbackLabel: String { "\(displayName) Session" }
}

public enum SessionState: String, Codable, Sendable, CaseIterable {
    case idle
    case working
    case needsFeedback
    /// Waiting for the user mid-turn (ADR-006).
    case needsInput

    /// Top-level sort / section order (PRD §9, ADR-006): needs input → needs feedback → working → idle.
    public var rank: Int {
        switch self {
        case .needsInput: 0
        case .needsFeedback: 1
        case .working: 2
        case .idle: 3
        }
    }

    /// Display order of sections and collapsed indicators.
    public static let displayOrder: [SessionState] = [.needsInput, .needsFeedback, .working, .idle]
}

/// Host window captured at SessionStart / UserPromptSubmit (Tech Spec §8).
/// `windowRef` holds the runtime-only AXUIElement; it is never serialized.
public struct WindowBinding: @unchecked Sendable {
    public let bundleIdentifier: String?
    public let applicationName: String
    public let pid: Int32
    public let capturedTitle: String?
    public let capturedFrame: CGRect?
    public let windowRef: AnyObject?
    public let capturedAt: Date

    public init(bundleIdentifier: String?, applicationName: String, pid: Int32,
                capturedTitle: String?, capturedFrame: CGRect?, windowRef: AnyObject?, capturedAt: Date) {
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
        self.pid = pid
        self.capturedTitle = capturedTitle
        self.capturedFrame = capturedFrame
        self.windowRef = windowRef
        self.capturedAt = capturedAt
    }
}

public struct AgentSession: Identifiable, Sendable {
    /// `provider + ":" + sourceSessionId`
    public let id: String
    public let provider: AgentProvider
    public let sourceSessionId: String

    /// Latest working directory reported by the agent; follows `cd`, never re-groups the session.
    public var cwd: String?
    /// Project scope anchor (ADR-007, PRJ-12): launch directory (`projectDir`) or first known cwd.
    /// Set once; project key and label derive from it.
    public var scopeRoot: String?
    /// Project key (ADR-004, PRJ-01): git-root realpath of `scopeRoot`, else its realpath; `nil` = "Other".
    public var projectKey: String?
    public var label: String
    public var state: SessionState
    /// User-defined order inside a section (ADR-008, POL-03): lower first; new sessions go last.
    /// Runtime only, like the rest of the session.
    public var manualRank: Int
    /// DONE while background tasks the agent started are still running (ADR-009 Am. 1, BG-04).
    public var waitingOnBackground = false
    /// `inputKey` of the PermissionRequest the session is waiting on (NEEDS_INPUT only, ADR-006 Am. 3).
    public var pendingInputKey: String?

    public var hostAppName: String?
    public var binding: WindowBinding?
    /// Set after a failed switch (WIN-06); cleared whenever a fresh binding is captured.
    public var bindingIssue: BindingIssue?

    public var createdAt: Date
    public var updatedAt: Date
    /// Millisecond timestamp of the last lifecycle event applied; used to drop out-of-order packets.
    public var lastEventMs: Int64?

    public static func makeID(provider: AgentProvider, sourceSessionId: String) -> String {
        "\(provider.rawValue):\(sourceSessionId)"
    }

    public init(provider: AgentProvider, sourceSessionId: String, cwd: String?, label: String,
                state: SessionState, manualRank: Int = 0, now: Date) {
        self.id = Self.makeID(provider: provider, sourceSessionId: sourceSessionId)
        self.provider = provider
        self.sourceSessionId = sourceSessionId
        self.cwd = cwd
        self.scopeRoot = cwd
        self.label = label
        self.state = state
        self.manualRank = manualRank
        self.createdAt = now
        self.updatedAt = now
    }
}
