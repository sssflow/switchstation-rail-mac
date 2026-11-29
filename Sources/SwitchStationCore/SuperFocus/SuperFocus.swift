import Foundation

/// Super Focus (ADR-080, U06 §4sf): for a while, one project keeps the Rail's attention and every other project is
/// shown grey and silent. Presentation only: hooks, states, counts and liveness never change because of it.
public struct SuperFocus: Codable, Equatable, Sendable {
    /// The project's effective key on the Rail (`Project.key`).
    public let projectKey: String
    public let projectName: String
    public let startedAt: Date
    /// Wall-clock end, so it survives a Rail restart and sleep (SF-7).
    public let endsAt: Date

    /// Menu choices (SF-1); 25 is the default.
    public static let durations = [15, 25, 45, 60]
    public static let defaultMinutes = 25

    public init(projectKey: String, projectName: String, minutes: Int, now: Date) {
        self.projectKey = projectKey
        self.projectName = projectName
        self.startedAt = now
        self.endsAt = now.addingTimeInterval(TimeInterval(max(1, minutes) * 60))
    }

    public func remaining(at now: Date) -> TimeInterval { max(0, endsAt.timeIntervalSince(now)) }
    public func isOver(at now: Date) -> Bool { now >= endsAt }

    /// Minutes the focus has lasted at `now`, at most its planned length (recap "25 min on …").
    public func elapsedMinutes(at now: Date) -> Int {
        let end = min(now, endsAt)
        return max(1, Int((end.timeIntervalSince(startedAt) / 60).rounded()))
    }

    /// "18:42" (mm:ss; minutes can exceed 59 only for the 60-minute choice: "60:00").
    public func countdown(at now: Date) -> String {
        let seconds = Int(remaining(at: now).rounded(.up))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// Sessions and projects outside the focused project are muted (SF-2, SF-3). `nil` = the "Other" group, muted.
    public func mutes(projectKey key: String?) -> Bool { key != projectKey }
}

/// "While you were focused" (SF-6): what is true now in the other projects, never a replay.
public struct SuperFocusRecap: Equatable, Sendable {
    public let projectName: String
    public let minutes: Int
    public let needsYou: Int
    public let finished: Int
    public let working: Int

    public init(projectName: String, minutes: Int, needsYou: Int, finished: Int, working: Int) {
        self.projectName = projectName
        self.minutes = minutes
        self.needsYou = needsYou
        self.finished = finished
        self.working = working
    }

    /// Counts from the projects as they are when the focus ends, the focused project left out.
    public init(focus: SuperFocus, projects: [Project], now: Date) {
        let others = projects.filter { focus.mutes(projectKey: $0.key) }
        self.init(projectName: focus.projectName, minutes: focus.elapsedMinutes(at: now),
                  needsYou: others.reduce(0) { $0 + $1.needsInputCount },
                  finished: others.reduce(0) { $0 + $1.needsFeedbackCount },
                  working: others.reduce(0) { $0 + $1.workingCount })
    }

    /// Nothing waits for the user: the recap says so and closes by itself (SF-6).
    public var nothingNeedsYou: Bool { needsYou == 0 && finished == 0 }

    /// Lines shown, only counts above zero: needs you · finished · still working.
    public var lines: [(state: SessionState, text: String)] {
        var out: [(SessionState, String)] = []
        if needsYou > 0 { out.append((.needsInput, "\(needsYou) session\(needsYou == 1 ? "" : "s") need\(needsYou == 1 ? "s" : "") you")) }
        if finished > 0 { out.append((.needsFeedback, "\(finished) session\(finished == 1 ? "" : "s") finished")) }
        if working > 0 { out.append((.working, "\(working) still working")) }
        return out
    }

    public var subtitle: String { "\(minutes) min on \(projectName) · in your other projects now:" }
}

extension AppPreferences {
    private static let superFocusKey = "superFocus"

    /// The running Super Focus, or `nil` (SF-7). Kept until the recap was shown, so one that ended while the Rail
    /// was closed still gets its recap on the next launch.
    public var superFocus: SuperFocus? {
        get {
            guard let data = defaults.data(forKey: Self.superFocusKey) else { return nil }
            return try? JSONDecoder().decode(SuperFocus.self, from: data)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Self.superFocusKey)
            } else {
                defaults.removeObject(forKey: Self.superFocusKey)
            }
        }
    }
}

/// ADR-080 Am. 1 "Bring the session forward" (U06 SF-9): during Super Focus, a focused-project session that turns
/// Done or Waiting for you comes to the front instead of posting a banner; voice still speaks.
public enum SuperFocusBringForward {
    /// Several at once: the first comes forward, the next ones within this window only speak (no ping-pong).
    public static let quietWindow: TimeInterval = 10

    public enum Decision: Equatable, Sendable {
        /// Not this feature's business: announce as usual.
        case announceAsUsual
        /// Raise the session's window; drop the banner, keep voice.
        case bringForward
        /// Another session came forward a moment ago: drop the banner, keep voice, no raise.
        case speakOnly
    }

    /// - Parameters:
    ///   - kind: what the transition announces (nil = nothing to announce).
    ///   - focusedProject: the session belongs to the running Super Focus' project.
    ///   - hasWindow: the Rail knows the session's window (else: banner as usual).
    ///   - windowActive: its window is already in front (P1-NOT-07: nothing fires at all).
    ///   - lastBroughtForward: when a window last came forward this way.
    public static func decide(kind: AnnouncementKind?, channels: NotificationChannels, enabled: Bool,
                              focusedProject: Bool, hasWindow: Bool, windowActive: Bool,
                              lastBroughtForward: Date?, now: Date) -> Decision {
        guard enabled, focusedProject, hasWindow, !windowActive, let kind else { return .announceAsUsual }
        guard kind == .done ? channels.announceOnDone : channels.announceOnWaiting else { return .announceAsUsual }
        if let last = lastBroughtForward, now.timeIntervalSince(last) < quietWindow { return .speakOnly }
        return .bringForward
    }
}

extension AppPreferences {
    private static let bringForwardKey = "superFocusBringForward"

    /// Settings › SUPER FOCUS › Bring the session forward (ADR-080 Am. 1), on by default.
    public var superFocusBringForward: Bool {
        get { defaults.object(forKey: Self.bringForwardKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Self.bringForwardKey) }
    }
}
