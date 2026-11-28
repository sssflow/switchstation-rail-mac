import Foundation

/// One session's state around a single `SessionReducer.apply` (P1-NOT-03). `before` is `nil` for a
/// session the event created; `after` is `nil` for one it removed.
public struct SessionTransition: Sendable {
    public let before: AgentSession?
    public let after: AgentSession?
    public let outcome: SessionReducer.Outcome

    public init(before: AgentSession?, after: AgentSession?, outcome: SessionReducer.Outcome) {
        self.before = before
        self.after = after
        self.outcome = outcome
    }
}

/// What a transition announces (ADR-010): Done = into NEEDS_FEEDBACK, Waiting = into NEEDS_INPUT.
public enum AnnouncementKind: String, Sendable {
    case done
    case waiting
}

public enum AnnouncementChannel: String, Sendable {
    case banner
    case voice
}

public struct Announcement: Equatable, Sendable {
    public let channel: AnnouncementChannel
    public let kind: AnnouncementKind
    public let sessionId: String
}

/// Snapshot of the notification preferences the policy needs (Tech Spec P1.7a).
public struct NotificationChannels: Equatable, Sendable {
    public var banner: Bool
    public var voice: Bool
    /// Which events are announced, on every enabled channel (ADR-010 Am. 1).
    public var announceOnDone: Bool
    public var announceOnWaiting: Bool

    public init(banner: Bool, voice: Bool, announceOnDone: Bool = true, announceOnWaiting: Bool = true) {
        self.banner = banner
        self.voice = voice
        self.announceOnDone = announceOnDone
        self.announceOnWaiting = announceOnWaiting
    }
}

/// Transition → announcements (P1-NOT-03, P1-NOT-10, ADR-010). Pure logic; reads states only,
/// never event content. The coordinator owns delivery; `SessionStore` owns the state.
public enum NotificationPolicy {
    /// A live event moved the session *into* NEEDS_FEEDBACK / NEEDS_INPUT from another state, or
    /// created it already there (first seen via Stop / PermissionRequest). Repeats, dropped events
    /// and removals announce nothing; Mark Done never goes through the reducer.
    public static func kind(for transition: SessionTransition) -> AnnouncementKind? {
        guard transition.outcome == .created || transition.outcome == .updated,
              let after = transition.after else { return nil }
        guard transition.before?.state != after.state else { return nil }
        switch after.state {
        case .needsFeedback: return .done
        case .needsInput: return .waiting
        case .idle, .working: return nil
        }
    }

    /// - Parameter windowActive: the session's own window is focused right now (P1-NOT-07); the
    ///   user is already looking at it, so neither channel fires.
    /// The event checkboxes (`announceOnDone` / `announceOnWaiting`) apply to both channels - banner
    /// and voice announce the same events (ADR-010 Am. 1).
    public static func announcements(for transition: SessionTransition, channels: NotificationChannels,
                                     windowActive: Bool) -> [Announcement] {
        guard !windowActive, let kind = kind(for: transition), let id = transition.after?.id else { return [] }
        guard kind == .done ? channels.announceOnDone : channels.announceOnWaiting else { return [] }
        var result: [Announcement] = []
        if channels.banner { result.append(Announcement(channel: .banner, kind: kind, sessionId: id)) }
        if channels.voice { result.append(Announcement(channel: .voice, kind: kind, sessionId: id)) }
        return result
    }
}

/// Spoken phrase rendering (P1-NOT-10). Never contains prompt or response text - only the user's
/// template and the project label.
public enum SpokenText {
    public static let defaultDone = "I finished"
    public static let defaultWaiting = "I need your input"
    public static let placeholder = "{project}"
    public static let maxLength = 80

    public static func defaultText(_ kind: AnnouncementKind) -> String {
        kind == .done ? defaultDone : defaultWaiting
    }

    /// `{project}` → label, whitespace collapsed, trimmed, cut at 80 characters (graphemes).
    /// An empty template - or one that renders to nothing - falls back to the default phrase.
    public static func render(template: String, kind: AnnouncementKind, label: String) -> String {
        let rendered = normalize(template.replacingOccurrences(of: placeholder, with: label))
        return rendered.isEmpty ? defaultText(kind) : rendered
    }

    /// What the Settings field keeps while typing: at most 80 characters (U10 R13).
    public static func clamp(_ input: String) -> String {
        input.count > maxLength ? String(input.prefix(maxLength)) : input
    }

    private static func normalize(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(collapsed.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
    }
}
