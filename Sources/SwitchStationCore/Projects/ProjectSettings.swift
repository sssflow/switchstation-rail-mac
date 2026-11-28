import Combine
import Foundation

/// Observable view of the display preferences (U08, U10). Every surface (Rail header, menu bar,
/// Settings window, dock) reads and writes through this one object, so a change anywhere shows up
/// everywhere immediately (U10 §3).
@MainActor
public final class ProjectSettings: ObservableObject {
    private let preferences: AppPreferences

    @Published public var displayMode: RailDisplayMode {
        didSet { preferences.displayMode = displayMode }
    }
    @Published public var projectDirectOpen: Bool {
        didSet { preferences.projectDirectOpen = projectDirectOpen }
    }
    @Published public var keepRailOpenAfterSwitch: Bool {
        didSet { preferences.keepRailOpenAfterSwitch = keepRailOpenAfterSwitch }
    }
    @Published public var animateWorkingIndicator: Bool {
        didSet { preferences.animateWorkingIndicator = animateWorkingIndicator }
    }
    @Published public var showProjectDockCounts: Bool {
        didSet { preferences.showProjectDockCounts = showProjectDockCounts }
    }
    /// ADR-018 (PRJ-15).
    @Published public var hideInactiveProjects: Bool {
        didSet { preferences.hideInactiveProjects = hideInactiveProjects }
    }
    /// ADR-016 (FS-01, FS-04).
    @Published public var fullScreenRail: FullScreenRailMode {
        didSet { preferences.fullScreenRail = fullScreenRail }
    }
    /// ADR-011 (MOVE-03): Rail top edge as a fraction of the usable height; `nil` = default (0.33).
    @Published public var railTopFraction: Double? {
        didSet { preferences.railTopFraction = railTopFraction }
    }
    @Published public private(set) var pinnedProjects: [String] {
        didSet { preferences.pinnedProjects = pinnedProjects }
    }
    @Published public private(set) var iconOverrides: [String: ProjectIconOverride] {
        didSet { preferences.projectIconOverrides = iconOverrides }
    }
    /// Names from the Project Registry by root (renamed in Project Settings, ADR-021). Not persisted here - 
    /// the registry is the source; unregistered projects keep the folder-derived name.
    @Published public private(set) var projectNames: [String: String] = [:]

    public func setProjectNames(_ names: [String: String]) {
        if names != projectNames { projectNames = names }
    }

    /// Roots of registered projects set inactive (kit `ActiveProjects`, ADR-070 R-LIFE-4): they leave the Rail's pinned
    /// section; one with a running session or window still shows, unpinned.
    @Published public private(set) var inactiveRoots: Set<String> = []

    public func setInactiveRoots(_ roots: Set<String>) {
        if roots != inactiveRoots { inactiveRoots = roots }
    }

    /// The pins the Rail shows: every pin but the inactive projects.
    public var railPinned: [String] { pinnedProjects.filter { !inactiveRoots.contains($0) } }

    public init(preferences: AppPreferences) {
        self.preferences = preferences
        displayMode = preferences.displayMode
        projectDirectOpen = preferences.projectDirectOpen
        keepRailOpenAfterSwitch = preferences.keepRailOpenAfterSwitch
        animateWorkingIndicator = preferences.animateWorkingIndicator
        showProjectDockCounts = preferences.showProjectDockCounts
        hideInactiveProjects = preferences.hideInactiveProjects
        fullScreenRail = preferences.fullScreenRail
        railTopFraction = preferences.railTopFraction
        pinnedProjects = preferences.pinnedProjects
        iconOverrides = preferences.projectIconOverrides
    }

    /// MOVE-04: Reset is disabled at the default position.
    public var isRailAtDefaultPosition: Bool { RailPosition.isDefault(railTopFraction) }

    public func resetRailPosition() { railTopFraction = nil }

    public func isPinned(_ key: String) -> Bool { pinnedProjects.contains(key) }

    public func pin(_ key: String, at index: Int? = nil) {
        pinnedProjects = PinnedOrder.pin(key, at: index, in: pinnedProjects)
    }

    /// Drag to reorder (U06 R4, R-HIDE-4): pins `key` right before `anchor`, or last when `nil`.
    public func pin(_ key: String, before anchor: String?) {
        pinnedProjects = PinnedOrder.pin(key, before: anchor, in: pinnedProjects)
    }

    /// The Project Registry is the source of pins (U06 R-IPC-1): adopt its order at launch.
    public func replacePinned(_ keys: [String]) {
        if keys != pinnedProjects { pinnedProjects = keys }
    }

    public func unpin(_ key: String) {
        pinnedProjects = PinnedOrder.unpin(key, in: pinnedProjects)
    }

    public func setIconOverride(_ override: ProjectIconOverride?, for key: String) {
        iconOverrides[key] = override
    }
}
