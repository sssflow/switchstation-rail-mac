import CoreGraphics
import Foundation
import Testing
@testable import SwitchStationCore

@Suite("FullScreenPolicy (ADR-016)")
struct FullScreenPolicyTests {
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    /// Zoomed window: below the 37 pt menu bar.
    let visible = CGRect(x: 0, y: 37, width: 1512, height: 945)
    let me: Int32 = 100

    @Test func coversScreenFrameOnly() {
        #expect(FullScreenPolicy.covers(screen, screenFrame: screen))
        #expect(FullScreenPolicy.covers(screen.insetBy(dx: -10, dy: -10), screenFrame: screen))
        #expect(!FullScreenPolicy.covers(visible, screenFrame: screen))
        #expect(!FullScreenPolicy.covers(CGRect(x: 0, y: 0, width: 1511, height: 982), screenFrame: screen))
    }

    @Test func ownerIsFrontMostCoveringNormalWindow() {
        let windows = [
            FullScreenPolicy.Window(pid: 7, layer: 25, bounds: screen),            // overlay level
            FullScreenPolicy.Window(pid: me, layer: 0, bounds: screen),            // our own window
            FullScreenPolicy.Window(pid: 8, layer: 0, bounds: screen, alpha: 0),   // invisible
            FullScreenPolicy.Window(pid: 9, layer: 0, bounds: visible),            // zoomed
            FullScreenPolicy.Window(pid: 10, layer: 0, bounds: screen),
            FullScreenPolicy.Window(pid: 11, layer: 0, bounds: screen),
        ]
        #expect(owner(windows) == 10)
        #expect(owner(Array(windows.prefix(4))) == nil)
    }

    private func owner(_ windows: [FullScreenPolicy.Window], space: Bool = false, front: Int32? = nil) -> Int32? {
        FullScreenPolicy.fullScreenOwner(windows: windows, screenFrame: screen, inFullScreenSpace: space,
                                         frontPID: front, excludingPID: me)
    }

    /// Notched display: the native full-screen window sits below the camera housing (y = 38), so only
    /// the Space tells it apart from a zoomed window.
    @Test func nativeFullScreenSpaceIsTheFrontApp() {
        let belowNotch = [FullScreenPolicy.Window(pid: 11, layer: 0, bounds: CGRect(x: 0, y: 38, width: 1512, height: 944))]
        #expect(owner(belowNotch, space: true, front: 11) == 11)
        // The user clicked into another display: the full-screen window still names the app.
        #expect(owner(belowNotch, space: true, front: 50) == 11)
        #expect(owner(belowNotch, space: false, front: 11) == nil)
        #expect(owner([], space: true, front: me) == nil)
        #expect(owner([], space: true, front: nil) == nil)
    }

    @Test func ownerOnOtherScreenDoesNotCount() {
        let other = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let windows = [FullScreenPolicy.Window(pid: 10, layer: 0, bounds: other)]
        #expect(owner(windows) == nil)
    }

    private func session(pid: Int32?, bundle: String? = "com.googlecode.iterm2") -> AgentSession {
        var s = AgentSession(provider: .claude, sourceSessionId: "s\(pid ?? 0)", cwd: nil, label: "s", state: .working,
                             now: Fixture.t0)
        if let pid {
            s.binding = WindowBinding(bundleIdentifier: bundle, applicationName: "iTerm2", pid: pid, capturedTitle: nil,
                                      capturedFrame: nil, windowRef: nil, capturedAt: Fixture.t0)
        }
        return s
    }

    @Test func agentHostByPidOrBundle() {
        let sessions = [session(pid: nil), session(pid: 42)]
        #expect(FullScreenPolicy.isAgentHost(pid: 42, bundleID: nil, sessions: sessions))
        #expect(FullScreenPolicy.isAgentHost(pid: 99, bundleID: "com.googlecode.iterm2", sessions: sessions))
        #expect(!FullScreenPolicy.isAgentHost(pid: 99, bundleID: "com.google.Chrome", sessions: sessions))
        #expect(!FullScreenPolicy.isAgentHost(pid: 99, bundleID: nil, sessions: sessions))
        #expect(!FullScreenPolicy.isAgentHost(pid: 42, bundleID: nil, sessions: [AgentSession]()))
    }

    @Test(arguments: [
        (FullScreenRailMode.agentApps, Bool?.none, true), (.agentApps, true, true), (.agentApps, false, false),
        (.always, nil, true), (.always, true, true), (.always, false, true),
        (.never, nil, true), (.never, true, false), (.never, false, false),
    ])
    func showRule(mode: FullScreenRailMode, host: Bool?, show: Bool) {
        #expect(FullScreenPolicy.shouldShowRail(mode: mode, fullScreenIsAgentHost: host) == show)
    }

    @Test func preferenceDefaultsToAgentAppsAndPersists() {
        let name = "fs-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        #expect(AppPreferences(defaults: d).fullScreenRail == .agentApps)
        AppPreferences(defaults: d).fullScreenRail = .never
        #expect(AppPreferences(defaults: d).fullScreenRail == .never)
        d.set("bogus", forKey: "fullScreenRail")
        #expect(AppPreferences(defaults: d).fullScreenRail == .agentApps)
    }
}
