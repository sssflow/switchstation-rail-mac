import AppKit
import SwitchStationKit
import ApplicationServices
import SwitchStationCore

/// Outcome of returning to a session's window (WIN-04 / WIN-05 / WIN-06).
enum SwitchResult: Equatable, CustomStringConvertible {
    case exactWindow
    case fallbackWindow(byTitle: Bool)
    case appOnly(BindingIssue)
    case failed(BindingIssue)
    case noBinding

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    var description: String {
        switch self {
        case .exactWindow: "exactWindow"
        case .fallbackWindow(let byTitle): "fallbackWindow(\(byTitle ? "title" : "frame"))"
        case .appOnly(let i): "appOnly(\(i.rawValue))"
        case .failed(let i): "failed(\(i.rawValue))"
        case .noBinding: "noBinding"
        }
    }

    var issue: BindingIssue? {
        switch self {
        case .exactWindow, .fallbackWindow, .noBinding: nil
        case .appOnly(let i), .failed(let i): i
        }
    }
}

/// Activates the host app and raises the bound window (Tech Spec §10). Never changes session state.
@MainActor
struct WindowSwitcher {
    let accessibility: AccessibilityService

    func activate(_ session: AgentSession) -> SwitchResult {
        guard let binding = session.binding else { return .noBinding }

        // Resolve the running app: same pid, else (editor restarted) same bundle id.
        var app = NSRunningApplication(processIdentifier: binding.pid)
        if app == nil || app?.isTerminated == true, let bundleID = binding.bundleIdentifier {
            app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        }
        guard let app, !app.isTerminated else { return .failed(.appNotRunning) }
        let pid = app.processIdentifier

        guard accessibility.refresh() else {
            Self.bringToFront(app)
            return .appOnly(.accessibilityUnavailable)
        }

        // Bound while Accessibility was off: nothing was captured. Now that access is on, look for
        // the window whose title names the project (or the app's only window).
        if binding.windowRef == nil, binding.capturedTitle == nil, binding.capturedFrame == nil {
            let windows = AXWindow.windows(of: pid)
            let candidates = windows.map { WindowMatcher.Candidate(title: AXWindow.title($0), frame: AXWindow.frame($0)) }
            if let i = WindowMatcher.byProjectName(session.label, candidates: candidates) {
                AXWindow.raise(windows[i], pid: pid)
                app.activate()
                return .fallbackWindow(byTitle: true)
            }
            Self.bringToFront(app)
            return .appOnly(.windowNotFound)
        }

        // 1. Stored AX reference, if it still belongs to this process and is alive.
        if pid == binding.pid, let ref = binding.windowRef, CFGetTypeID(ref) == AXUIElementGetTypeID() {
            let window = ref as! AXUIElement
            if AXWindow.isAlive(window) {
                AXWindow.raise(window, pid: pid)
                app.activate()
                return .exactWindow
            }
        }

        // 2. Fallback: match by captured title, then closest captured frame.
        let windows = AXWindow.windows(of: pid)
        let candidates = windows.map { WindowMatcher.Candidate(title: AXWindow.title($0), frame: AXWindow.frame($0)) }
        switch WindowMatcher.bestMatch(capturedTitle: binding.capturedTitle, capturedFrame: binding.capturedFrame,
                                       candidates: candidates) {
        case .title(let i):
            AXWindow.raise(windows[i], pid: pid)
            app.activate()
            return .fallbackWindow(byTitle: true)
        case .frame(let i):
            AXWindow.raise(windows[i], pid: pid)
            app.activate()
            return .fallbackWindow(byTitle: false)
        case nil:
            Self.bringToFront(app)
            return .appOnly(.windowNotFound)
        }
    }

    /// App-only fallback. From macOS 14, `NSRunningApplication.activate()` called by a background
    /// app can be ignored (cooperative activation) - without AX there is no raise to back it up.
    /// Opening the app through LaunchServices always brings it forward.
    static func bringToFront(_ app: NSRunningApplication) {
        guard let url = app.bundleURL else { app.activate(); return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        configuration.environment = AgentSessionEnvironment.cleaned()
        // No completion handler: it would be MainActor-isolated here but LaunchServices calls it on a
        // background queue (Swift 6 isolation trap - crashed in QA-05).
        NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
    }
}
