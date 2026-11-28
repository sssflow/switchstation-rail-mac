import CoreFoundation
import Foundation

/// A project workspace open in Sidepulse Terminal, as reported over IPC (T-IPC-05, U06 R-IPC-2).
/// Counts only - never terminal names, output or commands.
public struct TerminalPresence: Equatable, Sendable {
    public let terminalCount: Int
    /// Terminals with a command or agent running. Shown in U07/U08, never used for Rail badges.
    public let runningCount: Int
    /// Every terminal is held by the Session Host with no window open (ADR-070 "running in background").
    public let detached: Bool

    public init(terminalCount: Int, runningCount: Int, detached: Bool = false) {
        self.terminalCount = terminalCount
        self.runningCount = runningCount
        self.detached = detached
    }

    /// "4 terminals · 1 running" (U07 R-IPC-1, U08 R-IPC-2).
    public var summary: String {
        let terminals = "\(terminalCount) terminal\(terminalCount == 1 ? "" : "s")"
        return runningCount > 0 ? "\(terminals) · \(runningCount) running" : terminals
    }
}

/// One project in project display mode (U06–U08).
public struct Project: Identifiable, Sendable {
    /// `nil` key = the "Other" group (sessions without cwd).
    public let key: String?
    public let name: String
    public let pinned: Bool
    /// Sorted like the expanded Rail: state → drag order (U07 R2, ADR-008).
    public let sessions: [AgentSession]
    /// Open in Sidepulse Terminal (U06 R-IPC-2).
    public var terminal: TerminalPresence? = nil

    public var id: String { key ?? Project.otherID }
    public static let otherID = "__other__"
    public static let otherName = "Other"

    public var isOther: Bool { key == nil }
    /// Not dimmed (U06 R-IPC-3): has agent sessions or is open in Sidepulse Terminal.
    public var isRunning: Bool { !sessions.isEmpty || terminal != nil }
    /// ADR-070 R-LIFE-1: running, but only in the background - its Workspace terminals have no window and no session
    /// runs in another app (an editor window counts as open).
    public var isBackground: Bool {
        guard terminal?.detached == true else { return false }
        return !sessions.contains { $0.hostAppName != nil && $0.hostAppName != Project.workspaceHost }
    }
    public static let workspaceHost = "SwitchStation Workspace"
    public var sessionCount: Int { sessions.count }

    /// Badge state (U06 R2, R8-1): needs input > needs feedback > working; idle-only or empty → no badge.
    public var badgeState: SessionState? {
        if sessions.contains(where: { $0.state == .needsInput }) { return .needsInput }
        if sessions.contains(where: { $0.state == .needsFeedback }) { return .needsFeedback }
        if sessions.contains(where: { $0.state == .working }) { return .working }
        return nil
    }

    public var needsInputCount: Int { sessions.lazy.filter { $0.state == .needsInput }.count }
    public var needsFeedbackCount: Int { sessions.lazy.filter { $0.state == .needsFeedback }.count }
    public var workingCount: Int { sessions.lazy.filter { $0.state == .working }.count }

    /// Number of different bound windows (U10 R1). Two sessions in the same editor window count once;
    /// sessions without a binding are not counted.
    public var distinctWindowCount: Int {
        ProjectGrouping.distinctWindows(sessions).count
    }

    /// Active project (ACT-02, U06 R8-2): holds the resolver's primary session, so at most one
    /// project is active. Follows grouping, so pin-as-scope applies.
    public func isActive(_ focus: ActiveSessionResolver.Result) -> Bool {
        focus.primarySessionID.map { id in sessions.contains { $0.id == id } } ?? false
    }
}

/// What a click on a project icon / header does (U06 §5, U08 R5, U10 R2).
public enum ProjectClickAction: Equatable, Sendable {
    case revealInFinder(path: String)
    /// Open in Sidepulse Terminal, no sessions elsewhere → straight to its window (U06 R-IPC-4).
    case focusTerminal(root: String)
    /// Not running → open by the project's Preferred Host (U06 R-IPC-4, replaces PRJ-09 Finder).
    case open(root: String)
    case switchTo(sessionID: String)
    case showSessions
    case none
}

/// Sessions → projects, ordering and click behaviour (ADR-004, PRJ-03/05/06/11). Pure logic.
public enum ProjectGrouping {
    /// Pinned projects first in the user's order (kept even when empty), then unpinned projects with
    /// sessions by attention (U06 R3), then "Other" last (U08 §5). A pinned project also holds the
    /// sessions whose key lies inside it (ADR-007, deepest pin wins).
    /// `terminals`: Sidepulse Terminal workspaces by root (T-IPC-05). A workspace joins the project that
    /// owns its root (pin-as-scope like sessions); an unpinned one with no sessions still shows, unpinned.
    /// `names`: registry names by root - they win over the folder-derived name (ADR-021).
    public static func projects(sessions: some Sequence<AgentSession>, pinned: [String],
                                terminals: [String: TerminalPresence] = [:], names registered: [String: String] = [:]) -> [Project] {
        let roots = Array(terminals.keys)
        let byKey = Dictionary(grouping: sessions) { ProjectScope.effectiveKey($0.projectKey, pinned: pinned, workspaceRoots: roots) }
        var presence: [String: TerminalPresence] = [:]
        for (root, value) in terminals {
            guard let key = ProjectScope.effectiveKey(root, pinned: pinned, workspaceRoots: roots) else { continue }
            let old = presence[key]
            presence[key] = TerminalPresence(terminalCount: value.terminalCount + (old?.terminalCount ?? 0),
                                             runningCount: value.runningCount + (old?.runningCount ?? 0),
                                             detached: value.detached && (old?.detached ?? true))
        }
        let pinnedSet = Set(pinned)
        let keys = Set(byKey.keys.compactMap { $0 }).union(presence.keys)
        let names = ProjectIdentity.displayNames(for: keys.union(pinnedSet)).merging(registered) { _, registry in registry }

        func make(_ key: String?, pinned: Bool) -> Project {
            var project = Project(key: key, name: key.flatMap { names[$0] } ?? Project.otherName, pinned: pinned,
                                  sessions: SessionOrdering.sorted(byKey[key] ?? []))
            project.terminal = key.flatMap { presence[$0] }
            return project
        }

        var seen = Set<String>()
        let pinnedProjects = pinned.filter { seen.insert($0).inserted }.map { make($0, pinned: true) }
        let unpinned = keys.filter { !pinnedSet.contains($0) }
            .map { make($0, pinned: false) }
            .sorted(by: attentionOrder)
        let other = byKey[nil] == nil ? [] : [make(nil, pinned: false)]
        return pinnedProjects + unpinned + other
    }

    /// ADR-018 (R-HIDE-1): with the setting on, projects without sessions (in practice: empty pinned
    /// ones) are left out of the dock and the expanded list. Order is untouched.
    /// A project open in Sidepulse Terminal counts as active (U06 R-IPC-3).
    public static func visible(_ projects: [Project], hideInactive: Bool) -> [Project] {
        hideInactive ? projects.filter(\.isRunning) : projects
    }

    /// needs > working > idle, then most recently updated, then name (ADR-008: no priority).
    static func attentionOrder(_ a: Project, _ b: Project) -> Bool {
        let empty = SessionState.displayOrder.count
        let ra = a.sessions.first.map { $0.state.rank } ?? empty, rb = b.sessions.first.map { $0.state.rank } ?? empty
        if ra != rb { return ra < rb }
        let ua = a.sessions.map(\.updatedAt).max() ?? .distantPast, ub = b.sessions.map(\.updatedAt).max() ?? .distantPast
        if ua != ub { return ua > ub }
        return a.id < b.id
    }

    /// Click on a project (U10 R2, U06 R-IPC-4): open in Sidepulse Terminal only → its window; not running →
    /// open by Preferred Host; open in Terminal and elsewhere → the list (Terminal row first); one window
    /// and direct open on → go to the most important session in that window; otherwise the list.
    /// `inWorkspace`: sessions running in a Workspace column (ADR-020). When every session of a project open in
    /// Workspace runs there, nothing is "elsewhere": go straight to the column that needs you most (R-IPC-4).
    public static func clickAction(for project: Project, directOpen: Bool,
                                   inWorkspace: Set<String> = []) -> ProjectClickAction {
        if project.sessions.isEmpty {
            guard let key = project.key else { return .none }
            return project.terminal == nil ? .open(root: key) : .focusTerminal(root: key)
        }
        if project.terminal != nil {
            // Sessions are in attention order: the first one is the column to show.
            if project.sessions.allSatisfy({ inWorkspace.contains($0.id) }), let first = project.sessions.first {
                return .switchTo(sessionID: first.id)
            }
            return .showSessions
        }
        if directOpen {
            let windows = distinctWindows(project.sessions)
            let unbound = project.sessions.contains { $0.binding == nil }
            if windows.count == 1, !unbound, let first = windows.first?.first {
                return .switchTo(sessionID: first.id)
            }
        }
        return .showSessions
    }

    /// Groups bound sessions by window, preserving the given (attention) order inside each group.
    static func distinctWindows(_ sessions: [AgentSession]) -> [[AgentSession]] {
        var groups: [[AgentSession]] = []
        for session in sessions {
            guard let binding = session.binding else { continue }
            if let i = groups.firstIndex(where: { sameWindow($0[0].binding!, binding) }) {
                groups[i].append(session)
            } else {
                groups.append([session])
            }
        }
        return groups
    }

    /// Same AX element when both refs are live; otherwise same process + captured title.
    static func sameWindow(_ a: WindowBinding, _ b: WindowBinding) -> Bool {
        if let ra = a.windowRef, let rb = b.windowRef {
            return CFEqual(ra as CFTypeRef, rb as CFTypeRef)
        }
        return a.pid == b.pid && a.capturedTitle == b.capturedTitle
    }
}

/// Pinned-order edits (PRJ-06). Pure helpers so they can be unit-tested; stored by `AppPreferences`.
public enum PinnedOrder {
    /// Pins `key` at `index` (moving it if already pinned). Index is clamped.
    public static func pin(_ key: String, at index: Int? = nil, in order: [String]) -> [String] {
        var result = order.filter { $0 != key }
        let i = min(max(index ?? result.count, 0), result.count)
        result.insert(key, at: i)
        return result
    }

    /// Pins `key` right before `anchor` (moving it if already pinned), or last when `anchor` is `nil`
    /// or not pinned. Anchoring on a key keeps hidden pinned projects in place (ADR-018 R-HIDE-4).
    public static func pin(_ key: String, before anchor: String?, in order: [String]) -> [String] {
        var result = order.filter { $0 != key }
        let i = anchor.flatMap { result.firstIndex(of: $0) } ?? result.count
        result.insert(key, at: i)
        return result
    }

    public static func unpin(_ key: String, in order: [String]) -> [String] {
        order.filter { $0 != key }
    }
}
