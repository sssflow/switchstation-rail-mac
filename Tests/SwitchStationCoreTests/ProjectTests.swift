import Foundation
import Testing
@testable import SwitchStationCore

/// ADR-004 project mode logic: PRJ-01, 03, 05, 06, 07, 08, 10, 11.
@Suite("Projects")
struct ProjectTests {
    // Fake filesystem: these directories contain a `.git` entry.
    static let gitDirs: Set<String> = ["/Users/me/code/repo", "/Users/me/code/repo-wt", "/Users/me/BIC/app", "/Users/me/SSS/app"]
    let identity = ProjectIdentity(exists: { path in
        ProjectTests.gitDirs.contains((path as NSString).deletingLastPathComponent) && path.hasSuffix("/.git")
    }, realpath: { $0.replacingOccurrences(of: "/link", with: "/Users/me/code") })

    private func session(_ sid: String, _ state: SessionState, project: String?,
                         at offset: TimeInterval = 0, binding: WindowBinding? = nil) -> AgentSession {
        var s = AgentSession(provider: .claude, sourceSessionId: sid, cwd: project, label: sid, state: state,
                             now: Fixture.t0.addingTimeInterval(offset))
        s.projectKey = project
        s.binding = binding
        return s
    }

    private func window(_ title: String, pid: Int32 = 100) -> WindowBinding {
        WindowBinding(bundleIdentifier: "x", applicationName: "Cursor", pid: pid, capturedTitle: title,
                      capturedFrame: nil, windowRef: nil, capturedAt: Fixture.t0)
    }

    // MARK: PRJ-01 identity (U08 AC-2)

    @Test func subdirectoryMapsToRepoRoot() {
        #expect(identity.key(forCwd: "/Users/me/code/repo") == "/Users/me/code/repo")
        #expect(identity.key(forCwd: "/Users/me/code/repo/packages/web") == "/Users/me/code/repo")
    }

    @Test func worktreeIsItsOwnProject() {
        #expect(identity.key(forCwd: "/Users/me/code/repo-wt/src") == "/Users/me/code/repo-wt")
    }

    @Test func symlinkResolvedAndNonRepoFallsBackToCwd() {
        #expect(identity.key(forCwd: "/link/repo/x") == "/Users/me/code/repo")
        #expect(identity.key(forCwd: "/tmp/scratch") == "/tmp/scratch")
    }

    @Test func noCwdIsOther() {
        #expect(identity.key(forCwd: nil) == nil)
        #expect(identity.key(forCwd: "relative") == nil)
    }

    @Test func reducerAssignsProjectKey() {
        var sessions: [String: AgentSession] = [:]
        let reducer = SessionReducer(labelDeriver: Fixture.noGit, projectIdentity: identity)
        reducer.apply(Fixture.event(.promptSubmitted, cwd: "/Users/me/code/repo/packages/web"), binding: nil,
                      to: &sessions, now: Fixture.t0)
        #expect(sessions[Fixture.id()]?.projectKey == "/Users/me/code/repo")
    }

    // MARK: PRJ-10 names (U08 AC-3)

    @Test func duplicateBasenamesGetParent() {
        let names = ProjectIdentity.displayNames(for: ["/Users/me/BIC/app", "/Users/me/SSS/app", "/Users/me/code/repo"])
        #expect(names["/Users/me/BIC/app"] == "app (BIC)")
        #expect(names["/Users/me/SSS/app"] == "app (SSS)")
        #expect(names["/Users/me/code/repo"] == "repo")
    }

    @Test func abbreviatedPath() {
        #expect(ProjectIdentity.abbreviatedPath("/Users/me/code/repo", home: "/Users/me") == "~/code/repo")
        #expect(ProjectIdentity.abbreviatedPath("/tmp/x", home: "/Users/me") == "/tmp/x")
    }

    // MARK: PRJ-03 / 05 / 06 grouping and order (U06 AC-1/4, U08 AC-2)

    @Test func groupsAndBadge() {
        let projects = ProjectGrouping.projects(sessions: [
            session("a", .needsFeedback, project: "/p/one"), session("b", .working, project: "/p/one"),
            session("c", .idle, project: "/p/two"),
        ], pinned: [])
        let one = projects.first { $0.key == "/p/one" }!
        #expect(one.sessionCount == 2)
        #expect(one.badgeState == .needsFeedback)
        #expect(projects.first { $0.key == "/p/two" }!.badgeState == nil)
    }

    @Test func needsInputBadgeWins() {
        let projects = ProjectGrouping.projects(sessions: [
            session("a", .needsFeedback, project: "/p/one"), session("b", .needsInput, project: "/p/one"),
            session("c", .working, project: "/p/two"),
        ], pinned: [])
        let one = projects.first { $0.key == "/p/one" }!
        #expect(one.badgeState == .needsInput)
        #expect(one.needsInputCount == 1)
        #expect(projects.first?.key == "/p/one")
    }

    @Test func pinnedFirstInUserOrderThenAttentionThenOther() {
        let projects = ProjectGrouping.projects(sessions: [
            session("idle", .idle, project: "/p/idle"),
            session("work-old", .working, project: "/p/work3", at: 0),
            session("work-new", .working, project: "/p/work1", at: 60),
            session("need", .needsFeedback, project: "/p/need"),
            session("other", .working, project: nil),
            session("pinA", .idle, project: "/p/pinA"),
        ], pinned: ["/p/pinB", "/p/pinA"])
        #expect(projects.map(\.id) == ["/p/pinB", "/p/pinA", "/p/need", "/p/work1", "/p/work3", "/p/idle", Project.otherID])
        #expect(projects[0].sessions.isEmpty && projects[0].pinned)
        #expect(projects.last?.name == "Other")
    }

    @Test func recencyBreaksTies() {
        let projects = ProjectGrouping.projects(sessions: [
            session("old", .working, project: "/p/old", at: 0), session("new", .working, project: "/p/new", at: 60),
        ], pinned: [])
        #expect(projects.map(\.id) == ["/p/new", "/p/old"])
    }

    @Test func pinnedOrderEdits() {
        #expect(PinnedOrder.pin("c", in: ["a", "b"]) == ["a", "b", "c"])
        #expect(PinnedOrder.pin("c", at: 1, in: ["a", "b"]) == ["a", "c", "b"])
        #expect(PinnedOrder.pin("a", at: 2, in: ["a", "b", "c"]) == ["b", "c", "a"])
        #expect(PinnedOrder.pin("x", at: 99, in: ["a"]) == ["a", "x"])
        #expect(PinnedOrder.unpin("b", in: ["a", "b"]) == ["a"])
    }

    // MARK: PRJ-15 hide inactive projects (ADR-018)

    @Test func hideInactiveDropsOnlyEmptyProjects() {
        let projects = ProjectGrouping.projects(sessions: [
            session("w", .working, project: "/p/pinW"), session("i", .idle, project: "/p/pinIdle"),
            session("u", .idle, project: "/p/unpinned"), session("o", .idle, project: nil),
        ], pinned: ["/p/empty1", "/p/pinW", "/p/empty2", "/p/pinIdle"])
        #expect(ProjectGrouping.visible(projects, hideInactive: false).map(\.id) == projects.map(\.id))
        // Idle-only projects stay; empty pinned ones go; order is unchanged.
        #expect(ProjectGrouping.visible(projects, hideInactive: true).map(\.id)
                == ["/p/pinW", "/p/pinIdle", "/p/unpinned", Project.otherID])
    }

    @Test func hideInactiveWithNothingActiveIsEmpty() {
        let projects = ProjectGrouping.projects(sessions: [AgentSession](), pinned: ["/p/a", "/p/b"])
        #expect(ProjectGrouping.visible(projects, hideInactive: true).isEmpty)
    }

    @Test func pinBeforeAnchorKeepsHiddenPinsInPlace() {
        // Full order a, H1, b, H2, c - H1/H2 hidden, the dock shows a, b, c.
        let order = ["a", "H1", "b", "H2", "c"]
        // Drop c before b (visible index 1) → lands right before b, H1 stays between a and c.
        #expect(PinnedOrder.pin("c", before: "b", in: order) == ["a", "H1", "c", "b", "H2"])
        // Drop a at the top (before b after removing a).
        #expect(PinnedOrder.pin("a", before: "b", in: order) == ["H1", "a", "b", "H2", "c"])
        // Drop at the end → after the last pinned project, hidden ones included.
        #expect(PinnedOrder.pin("a", before: nil, in: order) == ["H1", "b", "H2", "c", "a"])
        // Unpinned project dragged into the zone.
        #expect(PinnedOrder.pin("x", before: "a", in: order) == ["x", "a", "H1", "b", "H2", "c"])
        // Unknown anchor → last.
        #expect(PinnedOrder.pin("x", before: "zz", in: ["a"]) == ["a", "x"])
    }

    @Test func pinBeforeMatchesIndexWhenNothingHidden() {
        let order = ["a", "b", "c", "d"]
        for key in order {
            let others = order.filter { $0 != key }
            for index in 0...others.count {
                let anchor = index < others.count ? others[index] : nil
                #expect(PinnedOrder.pin(key, before: anchor, in: order) == PinnedOrder.pin(key, at: index, in: order))
            }
        }
    }

    // MARK: PRJ-13 pin-as-scope (ADR-007)

    @Test func pinnedFolderClaimsSessionsInside() {
        let projects = ProjectGrouping.projects(sessions: [
            session("a", .working, project: "/ws/repo1"), session("b", .idle, project: "/ws"),
            session("c", .idle, project: "/other"),
        ], pinned: ["/ws"])
        #expect(projects.map(\.key) == ["/ws", "/other"])
        #expect(Set(projects[0].sessions.map(\.sourceSessionId)) == ["a", "b"])
    }

    @Test func deepestPinWins() {
        let projects = ProjectGrouping.projects(sessions: [
            session("a", .working, project: "/ws/repo1"), session("b", .idle, project: "/ws/repo2"),
        ], pinned: ["/ws", "/ws/repo1"])
        #expect(projects.first { $0.key == "/ws/repo1" }?.sessions.map(\.sourceSessionId) == ["a"])
        #expect(projects.first { $0.key == "/ws" }?.sessions.map(\.sourceSessionId) == ["b"])
    }

    @Test func scopeNeedsAPathBoundary() {
        #expect(ProjectScope.effectiveKey("/a/repo1", pinned: ["/a/rep"]) == "/a/repo1")
        #expect(ProjectScope.effectiveKey("/a/rep", pinned: ["/a/rep"]) == "/a/rep")
        #expect(ProjectScope.effectiveKey("/a/repo1", pinned: []) == "/a/repo1")
        #expect(ProjectScope.effectiveKey(nil, pinned: ["/"]) == nil)
    }

    @Test func activeProjectFollowsGrouping() {
        let projects = ProjectGrouping.projects(sessions: [session("a", .working, project: "/ws/repo1")], pinned: ["/ws"])
        #expect(projects[0].isActive(.init(sessionIDs: [Fixture.id("a")], primarySessionID: Fixture.id("a"),
                                           projectKey: "/ws/repo1")))
        #expect(!projects[0].isActive(.none))
    }

    // MARK: PRJ-11 click behaviour (U06 AC-6, U10 AC-2/3, PRJ-09)

    @Test func oneWindowGoesDirect() {
        let w = window("repo — Cursor")
        let project = ProjectGrouping.projects(sessions: [
            session("claude", .working, project: "/p", binding: w),
            session("codex", .needsFeedback, project: "/p", binding: w),
        ], pinned: [])[0]
        #expect(project.distinctWindowCount == 1)
        #expect(ProjectGrouping.clickAction(for: project, directOpen: true) == .switchTo(sessionID: Fixture.id("codex")))
        #expect(ProjectGrouping.clickAction(for: project, directOpen: false) == .showSessions)
    }

    @Test func twoWindowsShowList() {
        let project = ProjectGrouping.projects(sessions: [
            session("a", .working, project: "/p", binding: window("repo — Cursor")),
            session("b", .working, project: "/p", binding: window("repo — Code", pid: 200)),
        ], pinned: [])[0]
        #expect(project.distinctWindowCount == 2)
        #expect(ProjectGrouping.clickAction(for: project, directOpen: true) == .showSessions)
    }

    @Test func unboundSessionShowsList() {
        let project = ProjectGrouping.projects(sessions: [
            session("a", .working, project: "/p", binding: window("w")), session("b", .working, project: "/p"),
        ], pinned: [])[0]
        #expect(project.distinctWindowCount == 1)
        #expect(ProjectGrouping.clickAction(for: project, directOpen: true) == .showSessions)
    }

    @Test func pinnedNotRunningOpensByPreferredHost() {
        let project = ProjectGrouping.projects(sessions: [], pinned: ["/p/pinned"])[0]
        #expect(!project.isRunning)
        #expect(ProjectGrouping.clickAction(for: project, directOpen: true) == .open(root: "/p/pinned"))
    }

    // MARK: T-IPC-02..04 Sidepulse Terminal (U06 R-IPC-1..4)

    @Test func terminalWorkspaceJoinsOwningProjectAndShowsUnpinned() {
        let two = TerminalPresence(terminalCount: 2, runningCount: 1)
        let projects = ProjectGrouping.projects(sessions: [session("a", .working, project: "/p/cursor")],
                                                pinned: ["/p/pin", "/p/idle"],
                                                terminals: ["/p/pin/sub": two, "/p/pin": two, "/p/loose": two])
        // A workspace rooted inside a pin is a project of its own since ADR-044 Am. 2 (Open as Separate Project).
        #expect(projects.map(\.id) == ["/p/pin", "/p/idle", "/p/cursor", "/p/loose", "/p/pin/sub"])
        #expect(projects[0].terminal == two)
        #expect(projects[0].isRunning && !projects[1].isRunning)
        // Unpinned Terminal-only project: no badge - shell commands never light the Rail.
        #expect(projects[3].badgeState == nil && projects[3].isRunning)
        #expect(ProjectGrouping.visible(projects, hideInactive: true).map(\.id) == ["/p/pin", "/p/cursor", "/p/loose", "/p/pin/sub"])
    }

    /// T-NEW-09 (ADR-044 Am. 2): sessions in a folder open in Workspace as its own project leave the pinned parent
    /// while the window is open; outside Workspace (no window) they go back to the pin.
    @Test func nestedWorkspaceProjectTakesItsSessions() {
        let presence = TerminalPresence(terminalCount: 1, runningCount: 1)
        let nested = session("n", .working, project: "/x/sidepulse/_local/empty-app")
        let parent = session("p", .idle, project: "/x/sidepulse/src")
        let open = ProjectGrouping.projects(sessions: [nested, parent], pinned: ["/x/sidepulse"],
                                            terminals: ["/x/sidepulse/_local/empty-app": presence])
        #expect(open.map(\.id) == ["/x/sidepulse", "/x/sidepulse/_local/empty-app"])
        #expect(open[0].sessions.map(\.sourceSessionId) == ["p"])
        #expect(open[1].sessions.map(\.sourceSessionId) == ["n"] && !open[1].pinned)
        let closed = ProjectGrouping.projects(sessions: [nested, parent], pinned: ["/x/sidepulse"])
        #expect(closed.map(\.id) == ["/x/sidepulse"])
        #expect(closed[0].sessions.count == 2)
        // A workspace root outside every pin changes nothing.
        #expect(ProjectScope.effectiveKey("/y/app/src", pinned: ["/x/sidepulse"], workspaceRoots: ["/y"]) == "/y/app/src")
        // The pinned root itself and the deepest nested root.
        #expect(ProjectScope.effectiveKey("/x/s/a/b/c", pinned: ["/x/s"], workspaceRoots: ["/x/s", "/x/s/a", "/x/s/a/b"]) == "/x/s/a/b")
    }

    @Test func clickGoesStraightToTerminalUnlessOtherHostsHaveSessions() {
        let presence = TerminalPresence(terminalCount: 1, runningCount: 0)
        let only = ProjectGrouping.projects(sessions: [], pinned: ["/p"], terminals: ["/p": presence])[0]
        #expect(ProjectGrouping.clickAction(for: only, directOpen: true) == .focusTerminal(root: "/p"))
        let both = ProjectGrouping.projects(sessions: [session("a", .working, project: "/p", binding: window("w"))],
                                            pinned: ["/p"], terminals: ["/p": presence])[0]
        #expect(ProjectGrouping.clickAction(for: both, directOpen: true) == .showSessions)
    }

    /// Owner 2026-10-26: one Claude in a Workspace column still opened the list. Sessions that run in Workspace
    /// columns are not "other hosts" - straight to the column that needs you most, even with direct open off.
    @Test func sessionsInWorkspaceColumnsGoStraightToTheMostUrgentColumn() {
        let presence = TerminalPresence(terminalCount: 2, runningCount: 1)
        let one = ProjectGrouping.projects(sessions: [session("claude", .working, project: "/p")],
                                           pinned: ["/p"], terminals: ["/p": presence])[0]
        #expect(ProjectGrouping.clickAction(for: one, directOpen: false, inWorkspace: [Fixture.id("claude")])
                == .switchTo(sessionID: Fixture.id("claude")))
        let two = ProjectGrouping.projects(sessions: [session("claude", .working, project: "/p"),
                                                      session("codex", .needsFeedback, project: "/p")],
                                           pinned: ["/p"], terminals: ["/p": presence])[0]
        #expect(ProjectGrouping.clickAction(for: two, directOpen: true, inWorkspace: [Fixture.id("claude"), Fixture.id("codex")])
                == .switchTo(sessionID: Fixture.id("codex")))
        // One of them in Cursor → the list (Workspace row first), as before.
        #expect(ProjectGrouping.clickAction(for: two, directOpen: true, inWorkspace: [Fixture.id("claude")]) == .showSessions)
    }

    @Test func terminalSummaryCountsOnly() {
        #expect(TerminalPresence(terminalCount: 4, runningCount: 1).summary == "4 terminals · 1 running")
        #expect(TerminalPresence(terminalCount: 1, runningCount: 0).summary == "1 terminal")
    }

    // MARK: PRJ-07 icon (U09 AC-1/2)

    @Test func monogramLetters() {
        #expect(ProjectMonogram.letters(for: "sde-studio") == "SS")
        #expect(ProjectMonogram.letters(for: "TradingWebsite") == "TW")
        #expect(ProjectMonogram.letters(for: "astrology_studio") == "AS")
        #expect(ProjectMonogram.letters(for: "poker") == "PO")
        #expect(ProjectMonogram.letters(for: "app (BIC)") == "AB")
        #expect(ProjectMonogram.letters(for: "---") == "?")
    }

    @Test func monogramColorStableAndInRange() {
        let a = ProjectMonogram.colorIndex(for: "/Users/me/BIC/app")
        #expect(a == ProjectMonogram.colorIndex(for: "/Users/me/BIC/app"))
        #expect((1...8).contains(a))
        let spread = Set((0..<64).map { ProjectMonogram.colorIndex(for: "/p/\($0)") })
        #expect(spread.count == 8)
    }

    @Test func logoFinderUsesFixedOrderAndSizeLimit() {
        let files: [String: Int] = ["/r/public/favicon.svg": 900, "/r/logo.png": 2_000, "/r/favicon.png": 5_000_000]
        let finder = ProjectLogoFinder(fileSize: { files[$0] }, listDirectory: { _ in [] })
        // root favicon.png is over 1 MB → skipped; root logo.png beats public/favicon.svg (root first).
        #expect(finder.find(in: "/r") == "/r/logo.png")
        let onlyPublic = ProjectLogoFinder(fileSize: { $0 == "/r/public/favicon.svg" ? 900 : nil }, listDirectory: { _ in [] })
        #expect(onlyPublic.find(in: "/r") == "/r/public/favicon.svg")
        #expect(ProjectLogoFinder(fileSize: { _ in nil }, listDirectory: { _ in [] }).find(in: "/r") == nil)
    }

    @Test func logoFinderXcodeAppIcon() {
        let dirs: [String: [String]] = ["/r": ["App"], "/r/App": ["Assets.xcassets"],
                                        "/r/App/Assets.xcassets/AppIcon.appiconset": ["16.png", "1024.png", "Contents.json"]]
        let sizes: [String: Int] = ["/r/App/Assets.xcassets/AppIcon.appiconset/16.png": 500,
                                    "/r/App/Assets.xcassets/AppIcon.appiconset/1024.png": 90_000]
        let finder = ProjectLogoFinder(fileSize: { sizes[$0] }, listDirectory: { dirs[$0] ?? [] })
        #expect(finder.find(in: "/r") == "/r/App/Assets.xcassets/AppIcon.appiconset/1024.png")
    }

    @Test func iconPrecedence() {
        let auto = ProjectIconResolution.resolve(key: "/p/x", name: "x-y", override: nil, overrideImagePath: { _ in nil }, detectedLogo: nil)
        #expect(auto == .monogram(letters: "XY", colorIndex: ProjectMonogram.colorIndex(for: "/p/x")))
        #expect(ProjectIconResolution.resolve(key: "/p/x", name: "x", override: nil, overrideImagePath: { _ in nil },
                                              detectedLogo: "/p/x/logo.svg") == .image(path: "/p/x/logo.svg"))
        #expect(ProjectIconResolution.resolve(key: "/p/x", name: "x", override: .emoji("🚀"), overrideImagePath: { _ in nil },
                                              detectedLogo: "/p/x/logo.svg") == .emoji("🚀"))
        // Custom image file missing → back to automatic (U09 §5).
        #expect(ProjectIconResolution.resolve(key: "/p/x", name: "x", override: .image(fileName: "gone.png"),
                                              overrideImagePath: { _ in nil }, detectedLogo: "/p/x/logo.svg") == .image(path: "/p/x/logo.svg"))
    }

    // MARK: preferences (U08 AC-1, U06 AC-3, U09 AC-3, U10 AC-3/4)

    /// R-APP-043: the Hub's waiting number is off until turned on; Set up shows while no integration is in place.
    @Test @MainActor func hubCountOffByDefaultAndSetUpRule() {
        let defaults = UserDefaults(suiteName: "ar-test-\(UUID().uuidString)")!
        let first = NotificationSettings(preferences: AppPreferences(defaults: defaults))
        #expect(!first.showHubAttentionCount)
        first.showHubAttentionCount = true
        #expect(NotificationSettings(preferences: AppPreferences(defaults: defaults)).showHubAttentionCount)
        #expect(IntegrationSetup.needsSetup([]))
        #expect(IntegrationSetup.needsSetup([.notInstalled, .configInvalid]))
        #expect(!IntegrationSetup.needsSetup([.notInstalled, .installed]))
        #expect(!IntegrationSetup.needsSetup([.needsRepair]))
    }

    /// ADR-087: Chosen by default with nothing chosen; All pops every project but marks none; Off pops none.
    @Test @MainActor func popUpModesAndChosenProjects() {
        let defaults = UserDefaults(suiteName: "ar-test-\(UUID().uuidString)")!
        let settings = NotificationSettings(preferences: AppPreferences(defaults: defaults))
        #expect(settings.popUpMode == .chosen && settings.popUpProjects.isEmpty)
        settings.togglePopUp("/p/a")
        #expect(settings.popsUp("/p/a"))
        let again = NotificationSettings(preferences: AppPreferences(defaults: defaults))
        #expect(again.popUpProjects == ["/p/a"])
        again.togglePopUp("/p/a")
        #expect(!again.popsUp("/p/a"))
        #expect(PopUpWhenNeeded.applies(mode: .chosen, projectKey: "/p/a", chosen: ["/p/a"]))
        #expect(!PopUpWhenNeeded.applies(mode: .chosen, projectKey: "/p/b", chosen: ["/p/a"]))
        #expect(PopUpWhenNeeded.applies(mode: .all, projectKey: "/p/b", chosen: []))
        #expect(!PopUpWhenNeeded.applies(mode: .all, projectKey: nil, chosen: []))
        #expect(!PopUpWhenNeeded.applies(mode: .off, projectKey: "/p/a", chosen: ["/p/a"]))
        #expect(PopUpWhenNeeded.showsMark(mode: .chosen, projectKey: "/p/a", chosen: ["/p/a"]))
        #expect(!PopUpWhenNeeded.showsMark(mode: .all, projectKey: "/p/a", chosen: ["/p/a"]))
    }

    @Test @MainActor func settingsPersistAcrossInstances() {
        let defaults = UserDefaults(suiteName: "ar-test-\(UUID().uuidString)")!
        let first = ProjectSettings(preferences: AppPreferences(defaults: defaults))
        #expect(first.displayMode == .state)
        #expect(first.projectDirectOpen)
        #expect(!first.keepRailOpenAfterSwitch)
        #expect(first.showProjectDockCounts)
        #expect(!first.hideInactiveProjects)
        first.showProjectDockCounts = false
        first.hideInactiveProjects = true
        first.displayMode = .project
        first.projectDirectOpen = false
        first.keepRailOpenAfterSwitch = true
        first.pin("/p/a"); first.pin("/p/b"); first.pin("/p/c", at: 0)
        first.setIconOverride(.emoji("🚀"), for: "/p/a")

        let second = ProjectSettings(preferences: AppPreferences(defaults: defaults))
        #expect(second.displayMode == .project)
        #expect(!second.projectDirectOpen)
        #expect(second.keepRailOpenAfterSwitch)
        #expect(!second.showProjectDockCounts)
        #expect(second.hideInactiveProjects)
        #expect(second.pinnedProjects == ["/p/c", "/p/a", "/p/b"])
        #expect(second.iconOverrides["/p/a"] == .emoji("🚀"))
        second.setIconOverride(nil, for: "/p/a")
        second.unpin("/p/a")
        let third = ProjectSettings(preferences: AppPreferences(defaults: defaults))
        #expect(third.iconOverrides.isEmpty)
        #expect(third.pinnedProjects == ["/p/c", "/p/b"])
    }
}
