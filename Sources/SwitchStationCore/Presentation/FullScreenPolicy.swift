import CoreGraphics

/// ADR-016 (FS-02): is something full-screen on the Rail's screen, and should the Rail stay over it.
/// Pure - the App target feeds it `CGWindowListCopyWindowInfo` bounds (never window titles).
public enum FullScreenPolicy {
    /// One on-screen window: owner, layer and bounds in global top-left coordinates.
    public struct Window: Equatable, Sendable {
        public let pid: Int32
        public let layer: Int
        public let bounds: CGRect
        public let alpha: Double

        public init(pid: Int32, layer: Int, bounds: CGRect, alpha: Double = 1) {
            self.pid = pid
            self.layer = layer
            self.bounds = bounds
            self.alpha = alpha
        }
    }

    /// Bounds may differ from the screen frame by rounding only.
    static let tolerance: CGFloat = 0.5

    /// Whether `bounds` covers the whole screen `frame` (menu bar area included). A zoomed window
    /// fills only the visible frame, so it does not count.
    public static func covers(_ bounds: CGRect, screenFrame: CGRect) -> Bool {
        bounds.minX <= screenFrame.minX + tolerance && bounds.minY <= screenFrame.minY + tolerance
            && bounds.maxX >= screenFrame.maxX - tolerance && bounds.maxY >= screenFrame.maxY - tolerance
    }

    /// Owner of the full-screen app on the screen; `nil` = none. Our own process never counts.
    /// `windows` is front-to-back, as the window server lists them.
    /// - `inFullScreenSpace` (the App target sees no desktop on the screen): a native full-screen Space.
    ///   Its app owns the front-most large normal window there - on a notched display that window sits
    ///   below the camera housing, so bounds alone cannot tell it from a zoomed one. Front app if none.
    /// - Otherwise a normal window (layer 0, visible) covering the whole frame: borderless full-screen.
    public static func fullScreenOwner(windows: [Window], screenFrame: CGRect, inFullScreenSpace: Bool,
                                       frontPID: Int32?, excludingPID: Int32) -> Int32? {
        let normal = windows.filter { $0.layer == 0 && $0.alpha > 0 && $0.pid != excludingPID }
        guard inFullScreenSpace else { return normal.first { covers($0.bounds, screenFrame: screenFrame) }?.pid }
        let half = screenFrame.width * screenFrame.height / 2
        let large = normal.first { window in
            let visible = window.bounds.intersection(screenFrame)
            return !visible.isNull && visible.width * visible.height >= half
        }
        if let large { return large.pid }
        return frontPID == excludingPID ? nil : frontPID
    }

    /// The full-screen app hosts a tracked session: same process, or same app (bundle id) as a binding.
    public static func isAgentHost(pid: Int32, bundleID: String?, sessions: some Sequence<AgentSession>) -> Bool {
        sessions.contains { session in
            guard let binding = session.binding else { return false }
            if binding.pid == pid { return true }
            if let bundleID, let bound = binding.bundleIdentifier { return bound == bundleID }
            return false
        }
    }

    /// `fullScreenIsAgentHost` = `nil` when nothing is full-screen.
    public static func shouldShowRail(mode: FullScreenRailMode, fullScreenIsAgentHost: Bool?) -> Bool {
        guard let isAgentHost = fullScreenIsAgentHost else { return true }
        switch mode {
        case .always: return true
        case .never: return false
        case .agentApps: return isAgentHost
        }
    }
}
