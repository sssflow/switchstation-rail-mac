import AppKit
import Combine
import SwitchStationCore

/// Owns the running Super Focus (ADR-080, U06 §4sf): start / end, the wall-clock timer, persistence, sleep / wake.
/// It only decides what is *shown*: `NotificationCoordinator` and the Rail views ask `mutes(…)`; the store,
/// hooks and liveness never see it (SF-8).
@MainActor
final class SuperFocusController: ObservableObject {
    enum EndReason: String { case timeUp, stopped, switched }

    @Published private(set) var focus: SuperFocus?
    /// The focus that ended last, for the recap's "Focus 25 min more".
    private(set) var lastEnded: SuperFocus?
    /// Am. 1: when a session's window last came forward (10 s quiet window).
    var lastBroughtForward: Date?
    /// Ticks once a second while a focus runs (countdown views observe this, not the whole Rail).
    let clock = SuperFocusClock()

    /// Effective project key of a session, as the Rail groups it (pins, Workspace roots).
    var projectKey: (AgentSession) -> String? = { _ in nil }
    /// Current projects, for the recap.
    var projects: () -> [Project] = { [] }
    /// Shows the recap beside the Rail.
    var onRecap: (SuperFocusRecap) -> Void = { _ in }

    private let preferences: AppPreferences
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?

    init(preferences: AppPreferences) {
        self.preferences = preferences
        focus = preferences.superFocus
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        if focus != nil { startTimer() }
    }

    /// Call once the Rail is up: a focus that ended while the Rail was closed gets its recap now (SF-7).
    func resumeAfterLaunch() {
        guard let focus else { return }
        if focus.isOver(at: Date()) { end(.timeUp) } else { AppLog.write("super focus resumed (\(focus.countdown(at: Date())) left)") }
    }

    func start(_ project: Project, minutes: Int) {
        guard let key = project.key else { return }
        lastBroughtForward = nil
        let next = SuperFocus(projectKey: key, projectName: project.name, minutes: minutes, now: Date())
        focus = next
        preferences.superFocus = next
        clock.now = Date()
        startTimer()
        AppLog.write("super focus start \(minutes) min p=\(SessionTag.short(key))")
    }

    /// Ends the focus and shows the recap from the current state (SF-6).
    func end(_ reason: EndReason) {
        guard let focus else { return }
        let now = Date()
        let recap = SuperFocusRecap(focus: focus, projects: projects(), now: now)
        self.focus = nil
        lastEnded = focus
        preferences.superFocus = nil
        timer?.invalidate()
        timer = nil
        AppLog.write("super focus end (\(reason.rawValue)) after \(recap.minutes) min")
        onRecap(recap)
    }

    /// Recap "Focus 25 min more": a new focus on the same project.
    func focusAgain(projectKey key: String, name: String, minutes: Int = SuperFocus.defaultMinutes) {
        let next = SuperFocus(projectKey: key, projectName: name, minutes: minutes, now: Date())
        focus = next
        preferences.superFocus = next
        clock.now = Date()
        startTimer()
        AppLog.write("super focus again \(minutes) min")
    }

    // MARK: what is muted (SF-2..5)

    var isActive: Bool { focus != nil }

    func mutes(projectKey key: String?) -> Bool { focus?.mutes(projectKey: key) ?? false }

    func mutes(_ session: AgentSession) -> Bool {
        guard let focus else { return false }
        return focus.mutes(projectKey: projectKey(session))
    }

    // MARK: timer

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard let focus else { return }
        let now = Date()
        clock.now = now
        if focus.isOver(at: now) { end(.timeUp) }
    }
}

/// The once-a-second clock behind every countdown.
@MainActor
final class SuperFocusClock: ObservableObject {
    @Published var now = Date()
}
