import AppKit
import ApplicationServices
import SwitchStationCore

/// Thin, typed helpers over the public AXUIElement API. No private window-ID APIs (Tech Spec §10).
enum AXWindow {
    static func application(_ pid: pid_t) -> AXUIElement { AXUIElementCreateApplication(pid) }

    static func focusedWindow(of pid: pid_t) -> AXUIElement? {
        element(application(pid), kAXFocusedWindowAttribute)
    }

    static func windows(of pid: pid_t) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application(pid), kAXWindowsAttribute as CFString, &value) == .success,
              let list = value as? [AXUIElement] else { return [] }
        return list
    }

    static func title(_ window: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func frame(_ window: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &point)
        AXValueGetValue(size as! AXValue, .cgSize, &sz)
        return CGRect(origin: point, size: sz)
    }

    /// A destroyed window answers attribute reads with kAXErrorInvalidUIElement.
    static func isAlive(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &value) != .invalidUIElement
    }

    static func pid(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    /// Raise strategy proven in SPIKE-02 (20/20): app frontmost + window main + raise action.
    static func raise(_ window: AXUIElement, pid: pid_t) {
        AXUIElementSetAttributeValue(application(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    private static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}

/// WIN-02: capture the agent's window at SessionStart / UserPromptSubmit.
/// - Host app known and in front (the user typed the prompt there): its focused window - exact.
/// - Host app known but another app in front (e.g. a prompt that arrived from a Discord channel):
///   keep the session's binding if it already points at the host app; otherwise take the host app's
///   last focused window. Never bind the unrelated front app.
/// - Host unknown (old hook, no process chain): the front app's focused window, as before.
/// Without Accessibility the app is still recorded (so clicking can at least activate it).
@MainActor
struct AXWindowCapture: WindowCapturing {
    let accessibility: AccessibilityService

    func captureWindow(hostPID: pid_t?, existing: WindowBinding?, projectName: String?) -> WindowBinding? {
        let front = NSWorkspace.shared.frontmostApplication
        let app: NSRunningApplication
        if let hostPID, let host = NSRunningApplication(processIdentifier: hostPID) {
            if front?.processIdentifier != hostPID, existing?.pid == hostPID { return nil }
            app = host
        } else {
            guard let front else { return nil }
            app = front
        }
        // Never bind Sidepulse itself.
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        let pid = app.processIdentifier
        let window = accessibility.refresh() ? Self.projectWindow(of: pid, projectName: projectName) : nil
        return WindowBinding(
            bundleIdentifier: app.bundleIdentifier,
            applicationName: app.localizedName ?? app.bundleIdentifier ?? "App",
            pid: pid,
            capturedTitle: window.flatMap(AXWindow.title),
            capturedFrame: window.flatMap(AXWindow.frame),
            windowRef: window,
            capturedAt: Date()
        )
    }

    /// The focused window, unless it names another project and one sibling names this one (WIN-02).
    private static func projectWindow(of pid: pid_t, projectName: String?) -> AXUIElement? {
        let focused = AXWindow.focusedWindow(of: pid)
        guard projectName != nil else { return focused }
        let windows = AXWindow.windows(of: pid)
        let candidates = windows.map { WindowMatcher.Candidate(title: AXWindow.title($0), frame: nil) }
        let focusedIndex = focused.flatMap { f in windows.firstIndex { CFEqual($0, f) } }
        guard let index = WindowMatcher.captureIndex(focused: focusedIndex, projectName: projectName,
                                                     candidates: candidates) else { return focused }
        return windows[index]
    }

    func captureHostWindow(hostPID: pid_t, projectName: String) -> WindowBinding? {
        guard hostPID != ProcessInfo.processInfo.processIdentifier,
              let app = NSRunningApplication(processIdentifier: hostPID) else { return nil }
        var window: AXUIElement?
        if accessibility.refresh() {
            let windows = AXWindow.windows(of: hostPID)
            let candidates = windows.map { WindowMatcher.Candidate(title: AXWindow.title($0), frame: AXWindow.frame($0)) }
            let named = candidates.indices.filter { WindowMatcher.titleParts(candidates[$0].title).contains(projectName.lowercased()) }
            window = named.count == 1 ? windows[named[0]] : AXWindow.focusedWindow(of: hostPID)
        }
        return WindowBinding(
            bundleIdentifier: app.bundleIdentifier,
            applicationName: app.localizedName ?? app.bundleIdentifier ?? "App",
            pid: hostPID,
            capturedTitle: window.flatMap(AXWindow.title),
            capturedFrame: window.flatMap(AXWindow.frame),
            windowRef: window,
            capturedAt: Date()
        )
    }

    /// Nearest ancestor that is a regular (Dock) app - the editor or terminal hosting the agent.
    static func hostPID(in ancestry: [Int32]) -> pid_t? {
        let me = ProcessInfo.processInfo.processIdentifier
        return ProcessAncestry.host(in: ancestry) { pid in
            guard pid != me, let app = NSRunningApplication(processIdentifier: pid) else { return false }
            return app.activationPolicy == .regular
        }
    }
}
