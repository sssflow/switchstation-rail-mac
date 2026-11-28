import Foundation
import SwitchStationKit

/// Rail display state (Tech Spec §22).
public enum RailDisplayState: String, Sendable {
    case collapsed
    case expanded
    case hidden
}

/// How the Rail groups sessions (ADR-004, PRJ-02). `state` is the default.
public enum RailDisplayMode: String, Sendable, CaseIterable {
    case state
    case project
}

/// Rail over full-screen apps (ADR-016, FS-01). `agentApps` is the default.
public enum FullScreenRailMode: String, Sendable, CaseIterable {
    /// Shown only when the full-screen app hosts a tracked session (terminal / editor).
    case agentApps
    case always
    case never
}

/// UserDefaults wrapper for the MVP preference keys (Tech Spec §24, FOUND-03).
/// Integration status is always derived from config files, never cached here. No sessions are persisted.
public final class AppPreferences {
    enum Key {
        static let railVisible = "railVisible"
        static let lastRailDisplayState = "lastRailDisplayState"
        static let displayMode = "displayMode"
        static let projectDirectOpen = "projectDirectOpen"
        static let keepRailOpenAfterSwitch = "keepRailOpenAfterSwitch"
        static let animateWorkingIndicator = "animateWorkingIndicator"
        static let showProjectDockCounts = "showProjectDockCounts"
        static let hideInactiveProjects = "hideInactiveProjects"
        static let pinnedProjects = "pinnedProjects"
        static let projectIconOverrides = "projectIconOverrides"
        static let bannerNotificationsEnabled = "bannerNotificationsEnabled"
        static let voiceEnabled = "voiceEnabled"
        static let announceOnDone = "announceOnDone"
        static let announceOnWaiting = "announceOnWaiting"
        static let doneSpokenText = "doneSpokenText"
        static let waitingSpokenText = "waitingSpokenText"
        static let railTopFraction = "railTopFraction"
        static let fullScreenRail = "fullScreenRail"
    }

    private let defaults: UserDefaults

    /// Stable: the app's standard domain (bundle id), as always. Dev builds: suite
    /// `com.sssflow.switchstation.rail.dev` (ADR-075), never the installed Rail's preferences.
    public init(defaults: UserDefaults = SwitchStationPaths.defaults(app: "rail")) {
        self.defaults = defaults
    }

    public var railVisible: Bool {
        get { defaults.object(forKey: Key.railVisible) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.railVisible) }
    }

    /// Last visible state (collapsed or expanded). `hidden` is expressed through `railVisible`.
    public var lastRailDisplayState: RailDisplayState {
        get {
            let raw = defaults.string(forKey: Key.lastRailDisplayState)
            let state = raw.flatMap(RailDisplayState.init(rawValue:)) ?? .collapsed
            return state == .hidden ? .collapsed : state
        }
        set {
            guard newValue != .hidden else { return }
            defaults.set(newValue.rawValue, forKey: Key.lastRailDisplayState)
        }
    }

    /// ADR-011 (MOVE-03): Rail top edge as a fraction of the usable height, from the top. `nil` = default.
    public var railTopFraction: Double? {
        get { defaults.object(forKey: Key.railTopFraction) as? Double }
        set {
            if let newValue { defaults.set(newValue, forKey: Key.railTopFraction) }
            else { defaults.removeObject(forKey: Key.railTopFraction) }
        }
    }

    /// ADR-016 (FS-01): whether the Rail stays over full-screen apps.
    public var fullScreenRail: FullScreenRailMode {
        get { defaults.string(forKey: Key.fullScreenRail).flatMap(FullScreenRailMode.init(rawValue:)) ?? .agentApps }
        set { defaults.set(newValue.rawValue, forKey: Key.fullScreenRail) }
    }

    // MARK: ADR-004 (project mode) - metadata only; sessions and window bindings are never persisted.

    public var displayMode: RailDisplayMode {
        get { defaults.string(forKey: Key.displayMode).flatMap(RailDisplayMode.init(rawValue:)) ?? .state }
        set { defaults.set(newValue.rawValue, forKey: Key.displayMode) }
    }

    /// Amendment 1: a project with one window opens it directly. Default on.
    public var projectDirectOpen: Bool {
        get { defaults.object(forKey: Key.projectDirectOpen) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.projectDirectOpen) }
    }

    /// Amendment 2: switching from the Rail leaves it expanded. Default off (HUD-06 collapses).
    public var keepRailOpenAfterSwitch: Bool {
        get { defaults.object(forKey: Key.keepRailOpenAfterSwitch) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Key.keepRailOpenAfterSwitch) }
    }

    /// MOT-01 (ADR-006): working dots pulse slowly. Default on; Reduce Motion still wins.
    public var animateWorkingIndicator: Bool {
        get { defaults.object(forKey: Key.animateWorkingIndicator) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.animateWorkingIndicator) }
    }

    /// POL-05 (ADR-008 Am. 1): summary counts above the project dock. Default on.
    public var showProjectDockCounts: Bool {
        get { defaults.object(forKey: Key.showProjectDockCounts) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.showProjectDockCounts) }
    }

    /// PRJ-15 (ADR-018): hide projects without sessions (pinned ones included) in project mode. Default off.
    public var hideInactiveProjects: Bool {
        get { defaults.object(forKey: Key.hideInactiveProjects) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Key.hideInactiveProjects) }
    }

    /// Pinned project keys in the user's order (PRJ-06).
    public var pinnedProjects: [String] {
        get { defaults.stringArray(forKey: Key.pinnedProjects) ?? [] }
        set { defaults.set(newValue, forKey: Key.pinnedProjects) }
    }

    /// Icon overrides by project key (PRJ-08).
    public var projectIconOverrides: [String: ProjectIconOverride] {
        get {
            guard let data = defaults.data(forKey: Key.projectIconOverrides) else { return [:] }
            return (try? JSONDecoder().decode([String: ProjectIconOverride].self, from: data)) ?? [:]
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.projectIconOverrides) }
    }

    // MARK: ADR-010 (P1-NOT-08/10/11) - shared by every project; never per project.

    /// Banner (`UNUserNotificationCenter`) when a session becomes Done. Default on.
    public var bannerNotificationsEnabled: Bool {
        get { defaults.object(forKey: Key.bannerNotificationsEnabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.bannerNotificationsEnabled) }
    }

    /// Spoken announcements (`AVSpeechSynthesizer`). Default off.
    public var voiceEnabled: Bool {
        get { defaults.object(forKey: Key.voiceEnabled) as? Bool ?? false }
        set { defaults.set(newValue, forKey: Key.voiceEnabled) }
    }

    public var announceOnDone: Bool {
        get { defaults.object(forKey: Key.announceOnDone) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.announceOnDone) }
    }

    public var announceOnWaiting: Bool {
        get { defaults.object(forKey: Key.announceOnWaiting) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.announceOnWaiting) }
    }

    /// User template for Done; empty = `SpokenText.defaultDone`.
    public var doneSpokenText: String {
        get { defaults.string(forKey: Key.doneSpokenText) ?? "" }
        set { defaults.set(newValue, forKey: Key.doneSpokenText) }
    }

    /// User template for Waiting for you; empty = `SpokenText.defaultWaiting`.
    public var waitingSpokenText: String {
        get { defaults.string(forKey: Key.waitingSpokenText) ?? "" }
        set { defaults.set(newValue, forKey: Key.waitingSpokenText) }
    }

    /// State to show at launch.
    public var launchDisplayState: RailDisplayState {
        railVisible ? lastRailDisplayState : .hidden
    }
}
