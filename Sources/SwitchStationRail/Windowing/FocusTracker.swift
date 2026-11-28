import AppKit
import ApplicationServices
import SwitchStationCore
import Combine

/// ACT-01 (ADR-006): follows the frontmost app and its focused window, and publishes which
/// sessions / project are "active" on the Rail. Public AX API only (`AXObserver`), plus
/// `NSWorkspace` activation. Without Accessibility it falls back to the last Rail switch.
@MainActor
final class FocusTracker: ObservableObject {
    @Published private(set) var active = ActiveSessionResolver.Result.none

    private let store: SessionStore
    private let accessibility: AccessibilityService
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var lastSwitchedID: String?
    private var cancellables: Set<AnyCancellable> = []
    /// Workspace columns know their sessions exactly: with Workspace in front, its focused window (titled with the
    /// project name) decides, whatever window a session captured when it started.
    weak var terminal: TerminalBridge?
    var projectName: (String) -> String = { ($0 as NSString).lastPathComponent }

    init(store: SessionStore, accessibility: AccessibilityService) {
        self.store = store
        self.accessibility = accessibility
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] _ in self?.frontAppChanged() }
            .store(in: &cancellables)
        // Bindings change on prompts / switches; recompute after the store has applied the change.
        store.objectWillChange.merge(with: accessibility.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        frontAppChanged()
    }

    /// A Rail switch succeeded: show it as active right away (and remember it for the no-AX fallback).
    func noteSwitched(to id: String) {
        lastSwitchedID = id
        refresh()
    }

    private func frontAppChanged() {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if pid != observedPID { observe(pid) }
        refresh()
    }

    private func refresh() {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        // Accessibility granted after launch: attach to the current front app now.
        if observer == nil, accessibility.isTrusted, let front, front != ProcessInfo.processInfo.processIdentifier {
            observe(front)
        }
        let matcher = focusedWindowMatcher(front: front)
        var next = ActiveSessionResolver.resolve(sessions: store.sessions.values, frontPID: front,
                                                 isFocusedWindow: matcher, lastSwitchedID: lastSwitchedID)
        if let workspace = workspaceActive(front: front) { next = workspace }
        if next != active { active = next }
    }

    private func workspaceActive(front: pid_t?) -> ActiveSessionResolver.Result? {
        guard accessibility.isTrusted, let front, let terminal,
              NSRunningApplication(processIdentifier: front)?.bundleIdentifier == TerminalBridge.bundleIdentifier,
              let focused = AXWindow.focusedWindow(of: front), let title = AXWindow.title(focused) else { return nil }
        let ids = terminal.sessionIDs(inWindowTitled: title, name: projectName)
        let sessions = SessionOrdering.sorted(store.sessions.values.filter { ids.contains($0.id) })
        guard let primary = sessions.first(where: { $0.id == lastSwitchedID }) ?? sessions.first else { return nil }
        return .init(sessionIDs: Set(sessions.map(\.id)), primarySessionID: primary.id, projectKey: primary.projectKey)
    }

    /// P1-NOT-07: the session's own window is focused right now. Only answered with Accessibility - 
    /// without it the "active" session is a guess (last Rail switch), so nothing is suppressed.
    func isWindowFocused(_ session: AgentSession) -> Bool {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let binding = session.binding, binding.pid == front,
              let matcher = focusedWindowMatcher(front: front) else { return false }
        return matcher(binding)
    }

    /// Whether a binding points at the front app's focused window; `nil` without Accessibility.
    private func focusedWindowMatcher(front: pid_t?) -> ((WindowBinding) -> Bool)? {
        guard accessibility.isTrusted else { return nil }
        let focused: AXUIElement? = front.flatMap(AXWindow.focusedWindow(of:))
        return { binding in
            guard let focused else { return false }
            if let ref = binding.windowRef, CFGetTypeID(ref) == AXUIElementGetTypeID(), AXWindow.isAlive(ref as! AXUIElement) {
                return CFEqual(ref, focused)
            }
            // Stale reference: same fallback rule as switching (title, then frame) - Tech §10.
            let candidate = WindowMatcher.Candidate(title: AXWindow.title(focused), frame: AXWindow.frame(focused))
            return WindowMatcher.bestMatch(capturedTitle: binding.capturedTitle, capturedFrame: binding.capturedFrame,
                                           candidates: [candidate]) != nil
        }
    }

    // MARK: AX observer on the front app (focused / main window changes)

    private func observe(_ pid: pid_t?) {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        observedPID = pid
        guard let pid, accessibility.isTrusted, pid != ProcessInfo.processInfo.processIdentifier else { return }
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let tracker = Unmanaged<FocusTracker>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { tracker.refresh() }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let app = AXWindow.application(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification] {
            AXObserverAddNotification(created, app, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
    }
}
