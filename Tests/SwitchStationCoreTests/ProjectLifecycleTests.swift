import Foundation
import Testing
@testable import SwitchStationCore

@Suite("Project lifecycle on the Rail (ADR-070)")
struct ProjectLifecycleTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func session(_ id: String, _ state: SessionState, cwd: String = "/p", host: String? = Project.workspaceHost,
                 quietFor: TimeInterval = 0) -> AgentSession {
        var s = AgentSession(provider: .claude, sourceSessionId: id, cwd: cwd, label: "", state: state, now: now.addingTimeInterval(-quietFor))
        s.hostAppName = host
        s.projectKey = cwd
        return s
    }

    @Test func needsFeedbackFadesOnlyInTheBackgroundAfterTwoHours() {
        let old = session("a", .needsFeedback, quietFor: FeedbackFade.quiet + 1)
        #expect(FeedbackFade.shouldFade(old, background: true, now: now))
        #expect(!FeedbackFade.shouldFade(old, background: false, now: now))
        #expect(!FeedbackFade.shouldFade(session("b", .needsFeedback, quietFor: 60), background: true, now: now))
        #expect(!FeedbackFade.shouldFade(session("c", .needsInput, quietFor: FeedbackFade.quiet + 1), background: true, now: now))
        var settling = old
        settling.waitingOnBackground = true
        #expect(!FeedbackFade.shouldFade(settling, background: true, now: now))
    }

    @Test func aProjectIsInTheBackgroundOnlyWhenEveryTerminalIsDetachedAndNoEditorRunsIt() {
        let detached = ["/p": TerminalPresence(terminalCount: 2, runningCount: 0, detached: true)]
        let open = ["/p": TerminalPresence(terminalCount: 2, runningCount: 0)]
        let workspace = [session("a", .needsFeedback)]
        #expect(ProjectGrouping.projects(sessions: workspace, pinned: ["/p"], terminals: detached)[0].isBackground)
        #expect(!ProjectGrouping.projects(sessions: workspace, pinned: ["/p"], terminals: open)[0].isBackground)
        let editor = [session("b", .working, host: "Visual Studio Code")]
        #expect(!ProjectGrouping.projects(sessions: editor, pinned: ["/p"], terminals: detached)[0].isBackground)
        #expect(!ProjectGrouping.projects(sessions: [], pinned: ["/p"])[0].isBackground)
    }

    @Test @MainActor func inactiveProjectsLeaveThePinnedSection() {
        let defaults = UserDefaults(suiteName: "lifecycle-\(UUID().uuidString)")!
        let settings = ProjectSettings(preferences: AppPreferences(defaults: defaults))
        settings.replacePinned(["/a", "/b", "/c"])
        settings.setInactiveRoots(["/b"])
        #expect(settings.railPinned == ["/a", "/c"])
        #expect(settings.pinnedProjects == ["/a", "/b", "/c"])
        // An inactive project with a running session still shows, unpinned.
        let projects = ProjectGrouping.projects(sessions: [session("x", .working, cwd: "/b")], pinned: settings.railPinned)
        #expect(projects.contains { $0.key == "/b" && !$0.pinned })
    }
}
