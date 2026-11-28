import Foundation

/// Runtime aggregation per project (T-PRJ-03): Terminal workspaces + agent sessions Core observes
/// (hooks from any host) → one state per registered project. Computed on demand, never persisted.
public enum ProjectRuntime {
    /// An agent session as Core sees it: only its cwd and mapped state, no content.
    public struct Session: Hashable, Sendable {
        public var cwd: String?
        public var state: ProjectRuntimeState

        public init(cwd: String?, state: ProjectRuntimeState) {
            self.cwd = cwd
            self.state = state
        }
    }

    /// Every registered project gets a state; nothing open or running → `.notRunning`.
    /// Sessions join by registered root (deepest wins); sessions outside every root are ignored here.
    /// An open workspace counts as at least `.idle` even with no terminals.
    public static func states(registry: ProjectRegistry, sessions: [Session] = [],
                              workspaces: [WorkspaceSnapshot] = [],
                              paths: ProjectPath = ProjectPath()) -> [UUID: ProjectRuntimeState] {
        var inputs: [UUID: [ProjectRuntimeState]] = [:]
        for workspace in workspaces where registry.project(id: workspace.projectID) != nil {
            inputs[workspace.projectID, default: []] += [.idle, workspace.attention]
        }
        for session in sessions {
            guard let cwd = session.cwd, let project = registry.resolve(cwd: cwd, paths: paths) else { continue }
            inputs[project.id, default: []].append(session.state)
        }
        var result: [UUID: ProjectRuntimeState] = [:]
        for project in registry.projects {
            result[project.id] = ProjectRuntimeState.aggregate(inputs[project.id] ?? [])
        }
        return result
    }
}
