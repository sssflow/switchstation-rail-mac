import CoreGraphics
import Foundation

/// Tooltip beside a Rail icon (U06 §4k, R-APP-012): the project's full name after ~1 s of hover. The Rail
/// draws it itself because system tooltips (`.help`) never show on its non-activating panel while another
/// app is active.
public struct RailTooltip: Equatable, Sendable {
    /// R-TIP-1: continuous hover before the first tooltip.
    public static let showDelay: TimeInterval = 1.0
    /// R-TIP-2: the tooltip outlives the pointer leaving its icon this long, so the next icon switches at once.
    public static let hideDelay: TimeInterval = 0.3
    /// R-TIP-4: space between the Rail edge and the chip.
    public static let gap: CGFloat = 8

    public enum Command: Equatable, Sendable {
        case none
        case show(String)
        case hide
        /// Call `timerFired()` after this many seconds (replaces any pending timer).
        case schedule(TimeInterval)
    }

    /// The icon under the pointer (its label).
    public private(set) var hovered: String?
    /// The label on screen.
    public private(set) var shown: String?
    /// R-TIP-3: after a click / drag / menu the icon under the pointer stays quiet until the pointer leaves it.
    private var quietUntilExit = false

    public init() {}

    public mutating func hoverBegan(_ label: String) -> Command {
        hovered = label
        quietUntilExit = false
        if shown != nil {
            shown = label
            return .show(label)
        }
        return .schedule(Self.showDelay)
    }

    public mutating func hoverEnded(_ label: String) -> Command {
        guard hovered == label else { return .none }
        hovered = nil
        quietUntilExit = false
        return shown != nil ? .schedule(Self.hideDelay) : .schedule(0)
    }

    public mutating func timerFired() -> Command {
        if let hovered, shown == nil, !quietUntilExit {
            shown = hovered
            return .show(hovered)
        }
        if hovered == nil, shown != nil {
            shown = nil
            return .hide
        }
        return .none
    }

    /// R-TIP-3: press (click, drag, Rail move, context menu) or popover opening.
    public mutating func suppress() -> Command {
        quietUntilExit = hovered != nil
        guard shown != nil else { return .schedule(0) }
        shown = nil
        return .hide
    }

    /// R-TIP-4: origin (AppKit, y up) of a chip of `size` beside `icon` - the icon's cell, as wide as the
    /// Rail. Toward the inside of `screen`, vertically centred on the icon, kept on screen.
    public static func origin(icon: CGRect, size: CGSize, screen: CGRect) -> CGPoint {
        let railOnRight = icon.midX >= screen.midX
        var x = railOnRight ? icon.minX - gap - size.width : icon.maxX + gap
        x = min(max(x, screen.minX), screen.maxX - size.width)
        var y = icon.midY - size.height / 2
        y = min(max(y, screen.minY), screen.maxY - size.height)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}
