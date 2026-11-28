import CoreGraphics
import Foundation
import SwitchStationKit

/// ADR-023 · FIT-02: one-shot "Fit … Beside Rail" - which windows need their right edge on the Rail band and
/// where each one goes. Pure geometry; the app reads windows and applies frames through Accessibility (FIT-03).
///
/// Every rect is in Accessibility screen space (origin at the top-left of the main screen, y grows down).
/// `usable` is the main screen's visible frame (menu bar and Dock removed) in that space.
public enum WindowFitter {
    /// Gap kept between a fitted window and the collapsed Rail (ADR-023 Am. 2: a few points; 42a: 8, Am. 1: 0).
    public static let gap: CGFloat = RailBand.gap  // 4 pt - shared with Workspace zoom (T-UX-04)
    /// Gap between the toast and the Rail (U17 R5).
    public static let toastGap: CGFloat = 8
    /// A window is never shrunk below this width; it is moved instead. Growing is not limited.
    public static let minWidth: CGFloat = 480
    /// Right edges within this distance of the band count as fitted.
    public static let tolerance: CGFloat = 1

    public enum SkipReason: String, Sendable, Equatable {
        /// Neither size nor position can be set (AX attributes not settable).
        case notSettable
        /// Shrinking would go below `minWidth` and the window cannot be moved.
        case tooNarrow
        /// Moving left would push the window past the left edge of the usable area.
        case noRoom
        /// The app ignored or undid the change.
        case refused
    }

    /// One window as read from Accessibility.
    public struct Window: Sendable, Equatable {
        public var frame: CGRect
        public var canResize: Bool
        public var canMove: Bool
        public var isMinimized: Bool
        public var isFullScreen: Bool

        public init(frame: CGRect, canResize: Bool = true, canMove: Bool = true,
                    isMinimized: Bool = false, isFullScreen: Bool = false) {
            self.frame = frame
            self.canResize = canResize
            self.canMove = canMove
            self.isMinimized = isMinimized
            self.isFullScreen = isFullScreen
        }
    }

    public enum Step: Sendable, Equatable {
        /// Keep x, set this width (height unchanged).
        case resize(width: CGFloat)
        /// Keep the size, set this x (y unchanged).
        case move(x: CGFloat)
        case skip(SkipReason)
    }

    /// Left edge of the band the Rail owns: the collapsed Rail's left edge minus `gap`, full usable height (R1).
    public static func bandMinX(usable: CGRect, collapsedRailWidth: CGFloat) -> CGFloat {
        usable.maxX - collapsedRailWidth - gap
    }

    /// Whether the window's right edge already sits on the band.
    public static func isFitted(_ frame: CGRect, bandMinX: CGFloat) -> Bool {
        abs(frame.maxX - bandMinX) <= tolerance
    }

    /// R2 (Am. 2): on the main screen (centre inside `usable`), not minimized / full-screen, and its right edge
    /// is not on the band yet - whether it runs into the band or stops short of it.
    public static func needsFit(_ window: Window, usable: CGRect, bandMinX: CGFloat) -> Bool {
        guard !window.isMinimized, !window.isFullScreen else { return false }
        let centre = CGPoint(x: window.frame.midX, y: window.frame.midY)
        guard usable.contains(centre) else { return false }
        return !isFitted(window.frame, bandMinX: bandMinX)
    }

    /// R3, first attempt: change the width in place so the right edge lands on the band - shrink (never below
    /// `minWidth`) or grow; otherwise move the window at its width.
    public static func firstStep(for window: Window, usable: CGRect, bandMinX: CGFloat) -> Step {
        let width = (bandMinX - window.frame.minX).rounded(.down)
        if window.canResize, width >= minWidth || width > window.frame.width { return .resize(width: width) }
        return moveStep(width: window.frame.width, canMove: window.canMove, usable: usable, bandMinX: bandMinX,
                        otherwise: window.canResize ? .tooNarrow : .notSettable)
    }

    /// R3, after a resize the app did not fully honour (`actual` = frame read back): move the window, at the
    /// width it now has, so its right edge sits on the band.
    public static func fallbackStep(actual: CGRect, canMove: Bool, usable: CGRect, bandMinX: CGFloat) -> Step {
        moveStep(width: actual.width, canMove: canMove, usable: usable, bandMinX: bandMinX, otherwise: .refused)
    }

    private static func moveStep(width: CGFloat, canMove: Bool, usable: CGRect, bandMinX: CGFloat,
                                 otherwise: SkipReason) -> Step {
        guard canMove else { return .skip(otherwise) }
        let x = (bandMinX - width).rounded(.down)
        guard x >= usable.minX else { return .skip(.noRoom) }
        return .move(x: x)
    }
}

/// FIT-04: what one run did, and the toast text (U17 R6).
public struct FitResult: Sendable, Equatable {
    /// Windows whose right edge now sits on the band (resized or moved).
    public var fitted = 0
    /// Of `fitted`, how many were moved rather than shrunk (log only).
    public var moved = 0
    public var skipped: [WindowFitter.SkipReason] = []

    public init(fitted: Int = 0, moved: Int = 0, skipped: [WindowFitter.SkipReason] = []) {
        self.fitted = fitted
        self.moved = moved
        self.skipped = skipped
    }

    public var isAllClear: Bool { fitted == 0 && skipped.isEmpty }

    /// Main line of the toast.
    public var title: String {
        if isAllClear { return "All windows already beside the Rail" }
        return "Fitted \(fitted) \(fitted == 1 ? "window" : "windows")"
    }

    /// Secondary part, e.g. "· 1 skipped"; nil when nothing was skipped.
    public var detail: String? { skipped.isEmpty ? nil : "· \(skipped.count) skipped" }

    /// Log line: counts and reason codes only - never app names or window titles (R8).
    public var logLine: String {
        let reasons = Dictionary(grouping: skipped, by: \.rawValue).map { "\($0.key)=\($0.value.count)" }.sorted()
        return "fit windows: fitted=\(fitted) moved=\(moved) skipped=\(skipped.count)"
            + (reasons.isEmpty ? "" : " (\(reasons.joined(separator: " ")))")
    }
}

/// ADR-023 Am. 1 · Fit Front Window: the one outcome and its toast text (U17 R6a).
public enum FrontFitResult: String, Sendable, Equatable {
    case fitted
    case alreadyClear
    /// No front window, the app refused, or no room.
    case couldNotFit

    public var title: String {
        switch self {
        case .fitted: "Front window fitted"
        case .alreadyClear: "Front window already beside the Rail"
        case .couldNotFit: "Couldn't fit the front window"
        }
    }
}
