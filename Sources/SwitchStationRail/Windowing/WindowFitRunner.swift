import AppKit
import ApplicationServices
import SwitchStationCore

/// ADR-023 · FIT-03: reads the windows of every regular app through Accessibility and moves the ones
/// whose right edge is not on the Rail band yet (geometry in `WindowFitter`). One shot, main screen only; never focuses an
/// app, never changes a height, never reads a window title (U17 R2–R4, R8).
@MainActor
enum WindowFitRunner {
    /// An unresponsive app must not stall the menu action.
    private static let messagingTimeout: Float = 0.5

    private enum Outcome { case fitted(moved: Bool), skipped(WindowFitter.SkipReason) }

    /// Main screen's usable area in Accessibility space (origin top-left of the main screen, y down).
    private static func usableArea() -> CGRect? {
        guard let main = NSScreen.screens.first else { return nil }
        let visible = main.visibleFrame
        return CGRect(x: visible.minX, y: main.frame.maxY - visible.maxY, width: visible.width, height: visible.height)
    }

    /// Fit All Windows Beside Rail.
    /// - Parameter collapsedRailWidth: width of the collapsed Rail in the current display mode.
    static func runAll(collapsedRailWidth: CGFloat) -> FitResult {
        var result = FitResult()
        guard let usable = usableArea() else { return result }
        let bandMinX = WindowFitter.bandMinX(usable: usable, collapsedRailWidth: collapsedRailWidth)
        let me = ProcessInfo.processInfo.processIdentifier

        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != me && !app.isTerminated {
            let element = AXWindow.application(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, messagingTimeout)
            for window in AXWindow.windows(of: app.processIdentifier) {
                AXUIElementSetMessagingTimeout(window, messagingTimeout)
                guard isStandard(window), let read = snapshot(window),
                      WindowFitter.needsFit(read, usable: usable, bandMinX: bandMinX) else { continue }
                switch fit(window, read, usable: usable, bandMinX: bandMinX) {
                case .fitted(let moved):
                    result.fitted += 1
                    if moved { result.moved += 1 }
                case .skipped(let reason):
                    result.skipped.append(reason)
                }
            }
        }
        return result
    }

    /// ADR-023 Am. 1 · Fit Front Window Beside Rail: the focused window of the app in front (opening the
    /// menu bar menu does not change the front app). Returns the outcome and a log line (no names, R8).
    static func runFront(collapsedRailWidth: CGFloat) -> (FrontFitResult, String) {
        guard let usable = usableArea(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return (.couldNotFit, "fit front window: no front app")
        }
        let element = AXWindow.application(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        guard let window = AXWindow.focusedWindow(of: app.processIdentifier) ?? mainWindow(element),
              let read = snapshot(window) else {
            return (.couldNotFit, "fit front window: no window")
        }
        let bandMinX = WindowFitter.bandMinX(usable: usable, collapsedRailWidth: collapsedRailWidth)
        guard WindowFitter.needsFit(read, usable: usable, bandMinX: bandMinX) else {
            return (.alreadyClear, "fit front window: already beside")
        }
        switch fit(window, read, usable: usable, bandMinX: bandMinX) {
        case .fitted(let moved): return (.fitted, "fit front window: fitted moved=\(moved)")
        case .skipped(let reason): return (.couldNotFit, "fit front window: skipped (\(reason.rawValue))")
        }
    }

    private static func fit(_ window: AXUIElement, _ read: WindowFitter.Window, usable: CGRect,
                            bandMinX: CGFloat) -> Outcome {
        var step = WindowFitter.firstStep(for: read, usable: usable, bandMinX: bandMinX)
        if case .resize(let width) = step {
            setSize(window, CGSize(width: width, height: read.frame.height))
            guard let actual = AXWindow.frame(window) else { return .skipped(.refused) }
            if WindowFitter.isFitted(actual, bandMinX: bandMinX) { return .fitted(moved: false) }
            step = WindowFitter.fallbackStep(actual: actual, canMove: read.canMove, usable: usable, bandMinX: bandMinX)
        }
        switch step {
        case .move(let x):
            let before = AXWindow.frame(window) ?? read.frame
            setPosition(window, CGPoint(x: x, y: before.minY))
            if let after = AXWindow.frame(window), WindowFitter.isFitted(after, bandMinX: bandMinX) {
                return .fitted(moved: true)
            }
            return .skipped(.refused)
        case .skip(let reason):
            return .skipped(reason)
        case .resize:
            return .skipped(.refused)
        }
    }

    private static func mainWindow(_ app: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    // MARK: Accessibility reads / writes

    private static func isStandard(_ window: AXUIElement) -> Bool {
        string(window, kAXSubroleAttribute) == kAXStandardWindowSubrole as String
    }

    private static func snapshot(_ window: AXUIElement) -> WindowFitter.Window? {
        guard let frame = AXWindow.frame(window) else { return nil }
        return WindowFitter.Window(frame: frame,
                                   canResize: settable(window, kAXSizeAttribute),
                                   canMove: settable(window, kAXPositionAttribute),
                                   isMinimized: bool(window, kAXMinimizedAttribute),
                                   isFullScreen: bool(window, "AXFullScreen"))
    }

    private static func setSize(_ window: AXUIElement, _ size: CGSize) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
    }

    private static func setPosition(_ window: AXUIElement, _ point: CGPoint) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    private static func settable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func bool(_ element: AXUIElement, _ attribute: String) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return false }
        return (value as? Bool) ?? false
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
