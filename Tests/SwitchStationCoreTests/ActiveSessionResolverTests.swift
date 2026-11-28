import Foundation
import Testing
@testable import SwitchStationCore

/// ACT-01 (ADR-006): which sessions / project are active for the focused window.
@Suite("ActiveSessionResolver")
struct ActiveSessionResolverTests {
    private func session(_ sid: String, project: String?, pid: Int32?, title: String,
                         state: SessionState = .working) -> AgentSession {
        var s = AgentSession(provider: .claude, sourceSessionId: sid, cwd: project, label: sid, state: state,
                             now: Fixture.t0)
        s.projectKey = project
        if let pid {
            s.binding = WindowBinding(bundleIdentifier: "x", applicationName: "Code", pid: pid, capturedTitle: title,
                                      capturedFrame: nil, windowRef: nil, capturedAt: Fixture.t0)
        }
        return s
    }

    private var sessions: [AgentSession] {
        [session("a", project: "/p/one", pid: 100, title: "one — main.swift"),
         session("b", project: "/p/two", pid: 100, title: "two — README.md"),
         session("c", project: "/p/three", pid: 200, title: "three"),
         session("d", project: "/p/one", pid: 100, title: "one — main.swift", state: .needsInput)]
    }

    @Test func focusedWindowMarksAllItsSessionsAndOneProject() {
        let r = ActiveSessionResolver.resolve(sessions: sessions, frontPID: 100,
                                              isFocusedWindow: { $0.capturedTitle == "one — main.swift" },
                                              lastSwitchedID: nil)
        #expect(r.sessionIDs == [Fixture.id("a"), Fixture.id("d")])
        #expect(r.projectKey == "/p/one")
    }

    /// Owner 2026-10-22: one window holding sessions of several projects lit up several projects.
    @Test func windowWithSeveralProjectsHasOneActiveProject() {
        let shared = [session("a", project: "/p/one", pid: 100, title: "term"),
                      session("b", project: "/p/two", pid: 100, title: "term", state: .needsInput),
                      session("c", project: "/p/three", pid: 100, title: "term")]
        let byOrder = ActiveSessionResolver.resolve(sessions: shared, frontPID: 100, isFocusedWindow: { _ in true },
                                                    lastSwitchedID: nil)
        #expect(byOrder.sessionIDs.count == 3)
        #expect(byOrder.primarySessionID == Fixture.id("b"))  // needs input sorts first
        let projects = ProjectGrouping.projects(sessions: shared, pinned: [])
        #expect(projects.filter { $0.isActive(byOrder) }.map(\.key) == ["/p/two"])

        let switched = ActiveSessionResolver.resolve(sessions: shared, frontPID: 100, isFocusedWindow: { _ in true },
                                                     lastSwitchedID: Fixture.id("c"))
        #expect(switched.primarySessionID == Fixture.id("c"))
        #expect(projects.filter { $0.isActive(switched) }.map(\.key) == ["/p/three"])
    }

    @Test func otherAppInFrontMeansNothingActive() {
        #expect(ActiveSessionResolver.resolve(sessions: sessions, frontPID: 999, isFocusedWindow: { _ in true },
                                              lastSwitchedID: Fixture.id("a")) == .none)
        #expect(ActiveSessionResolver.resolve(sessions: sessions, frontPID: nil, isFocusedWindow: nil,
                                              lastSwitchedID: Fixture.id("a")) == .none)
    }

    @Test func sameAppOtherWindowMovesActive() {
        let r = ActiveSessionResolver.resolve(sessions: sessions, frontPID: 100,
                                              isFocusedWindow: { $0.capturedTitle == "two — README.md" },
                                              lastSwitchedID: Fixture.id("a"))
        #expect(r.sessionIDs == [Fixture.id("b")])
        #expect(r.projectKey == "/p/two")
    }

    @Test func withoutAccessibilityFallsBackToLastSwitchWhileItsAppIsInFront() {
        let r = ActiveSessionResolver.resolve(sessions: sessions, frontPID: 200, isFocusedWindow: nil,
                                              lastSwitchedID: Fixture.id("c"))
        #expect(r.sessionIDs == [Fixture.id("c")])
        #expect(ActiveSessionResolver.resolve(sessions: sessions, frontPID: 100, isFocusedWindow: nil,
                                              lastSwitchedID: Fixture.id("c")) == .none)
    }
}
