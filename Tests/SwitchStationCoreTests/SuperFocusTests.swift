import Foundation
import Testing
@testable import SwitchStationCore

/// ADR-080 Super Focus (U06 §4sf, acceptance T.AF.3): countdown, what is muted, the recap from the current state,
/// persistence across a restart.
@Suite("SuperFocus")
struct SuperFocusTests {
    let t0 = Fixture.t0

    private func session(_ sid: String, _ state: SessionState) -> AgentSession {
        AgentSession(provider: .claude, sourceSessionId: sid, cwd: nil, label: sid, state: state, now: t0)
    }

    private func project(_ key: String?, _ states: [SessionState]) -> Project {
        Project(key: key, name: key ?? Project.otherName, pinned: false,
                sessions: states.enumerated().map { session("\(key ?? "other")-\($0.offset)", $0.element) })
    }

    @Test func countdownAndEnd() {
        let f = SuperFocus(projectKey: "/p/web", projectName: "Toolkit Web", minutes: 25, now: t0)
        #expect(f.countdown(at: t0) == "25:00")
        #expect(f.countdown(at: t0.addingTimeInterval(6 * 60 + 18)) == "18:42")
        #expect(f.countdown(at: t0.addingTimeInterval(24 * 60 + 59.2)) == "0:01")
        #expect(!f.isOver(at: t0.addingTimeInterval(25 * 60 - 1)))
        #expect(f.isOver(at: t0.addingTimeInterval(25 * 60)))
        #expect(f.countdown(at: t0.addingTimeInterval(3600)) == "0:00")
        #expect(SuperFocus(projectKey: "k", projectName: "n", minutes: 60, now: t0).countdown(at: t0) == "60:00")
        #expect(SuperFocus.durations == [15, 25, 45, 60])
        #expect(SuperFocus.defaultMinutes == 25)
    }

    /// Sleep / wake: the end is wall-clock, so a long sleep past it ends the focus at the next tick (SF-7).
    @Test func wallClockAcrossSleep() {
        let f = SuperFocus(projectKey: "/p/web", projectName: "Toolkit Web", minutes: 15, now: t0)
        #expect(f.isOver(at: t0.addingTimeInterval(3 * 3600)))
        #expect(f.elapsedMinutes(at: t0.addingTimeInterval(3 * 3600)) == 15)
        #expect(f.elapsedMinutes(at: t0.addingTimeInterval(4 * 60)) == 4)
    }

    @Test func onlyOtherProjectsAreMuted() {
        let f = SuperFocus(projectKey: "/p/web", projectName: "Toolkit Web", minutes: 25, now: t0)
        #expect(!f.mutes(projectKey: "/p/web"))
        #expect(f.mutes(projectKey: "/p/api"))
        #expect(f.mutes(projectKey: nil))  // "Other" group
    }

    /// The recap counts what is true now in the other projects; the focused project is left out (SF-6).
    @Test func recapFromCurrentStateOfOtherProjects() {
        let f = SuperFocus(projectKey: "/p/web", projectName: "Toolkit Web", minutes: 25, now: t0)
        let projects = [
            project("/p/web", [.needsFeedback, .needsInput]),           // focused: not counted
            project("/p/api", [.needsFeedback, .working, .idle]),
            project("/p/docs", [.needsInput, .needsFeedback, .working, .working]),
            project(nil, []),
        ]
        let recap = SuperFocusRecap(focus: f, projects: projects, now: t0.addingTimeInterval(25 * 60))
        #expect(recap.needsYou == 1)
        #expect(recap.finished == 2)
        #expect(recap.working == 3)
        #expect(recap.minutes == 25)
        #expect(!recap.nothingNeedsYou)
        #expect(recap.lines.map(\.text) == ["1 session needs you", "2 sessions finished", "3 still working"])
        #expect(recap.subtitle == "25 min on Toolkit Web · in your other projects now:")
    }

    @Test func recapNothingNeedsYou() {
        let f = SuperFocus(projectKey: "/p/web", projectName: "Web", minutes: 25, now: t0)
        let recap = SuperFocusRecap(focus: f, projects: [project("/p/api", [.working, .idle])], now: t0.addingTimeInterval(60))
        #expect(recap.nothingNeedsYou)
        #expect(recap.lines.map(\.text) == ["1 still working"])
        #expect(recap.minutes == 1)
    }

    /// Survives a Rail restart; cleared on end (SF-7). Dev / stable keep their own defaults (ADR-075).
    @Test func persistsInPreferences() throws {
        let suite = "superfocus-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.superFocus == nil)
        let f = SuperFocus(projectKey: "/p/web", projectName: "Toolkit Web", minutes: 45, now: t0)
        prefs.superFocus = f
        #expect(AppPreferences(defaults: defaults).superFocus == f)
        prefs.superFocus = nil
        #expect(AppPreferences(defaults: defaults).superFocus == nil)
    }

    // MARK: Am. 1 bring forward (SF-9)

    @Test func bringForwardDecision() {
        let on = NotificationChannels(banner: true, voice: true)
        func decide(_ kind: AnnouncementKind? = .waiting, channels: NotificationChannels? = nil, enabled: Bool = true,
                    focused: Bool = true, window: Bool = true, active: Bool = false, last: Date? = nil) -> SuperFocusBringForward.Decision {
            SuperFocusBringForward.decide(kind: kind, channels: channels ?? on, enabled: enabled, focusedProject: focused,
                                          hasWindow: window, windowActive: active, lastBroughtForward: last, now: t0)
        }
        #expect(decide() == .bringForward)
        #expect(decide(.done) == .bringForward)
        #expect(decide(nil) == .announceAsUsual)                 // nothing to announce
        #expect(decide(enabled: false) == .announceAsUsual)      // Settings off
        #expect(decide(focused: false) == .announceAsUsual)      // no Super Focus (grey ones never get here)
        #expect(decide(window: false) == .announceAsUsual)       // no window known: banner as usual
        #expect(decide(active: true) == .announceAsUsual)        // already in front
        #expect(decide(.done, channels: NotificationChannels(banner: true, voice: true, announceOnDone: false)) == .announceAsUsual)
        #expect(decide(last: t0.addingTimeInterval(-3)) == .speakOnly)       // quiet window
        #expect(decide(last: t0.addingTimeInterval(-10)) == .bringForward)
        // Voice off and banner off still bring the window forward: the event checkboxes decide, not the channels.
        #expect(decide(channels: NotificationChannels(banner: false, voice: false)) == .bringForward)
    }

    @Test func bringForwardSettingDefaultsOn() throws {
        let suite = "bringforward-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.superFocusBringForward)
        prefs.superFocusBringForward = false
        #expect(!AppPreferences(defaults: defaults).superFocusBringForward)
    }
}
