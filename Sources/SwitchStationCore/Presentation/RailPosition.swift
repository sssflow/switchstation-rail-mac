import CoreGraphics

/// Vertical placement of the Rail along the right screen edge (ADR-011, MOVE-01..04). Pure logic.
/// Screen coordinates are AppKit's (y up); the stored value is the top edge as a fraction of the usable
/// height measured from the top, so it survives resolution, Dock and menu bar changes.
public enum RailPosition {
    /// Tech Spec §6: top edge at 33% of the usable height.
    public static let defaultFraction = 0.33
    /// Press + vertical move below this stays a click (MOVE-01).
    public static let dragThreshold: CGFloat = 4

    /// ADR-017: the Rail grows to this share of the usable height before its list scrolls…
    public static let maxHeightRatio: CGFloat = 0.8
    /// …but never below the pre-ADR-017 cap (Tech Spec §6), unless the usable area itself is smaller.
    public static let maxHeightFloor: CGFloat = 520

    /// Tallest the expanded Rail / project dock may grow on a usable area of `usableHeight` (RAIL-04).
    public static func maxHeight(usableHeight: CGFloat) -> CGFloat {
        let usable = max(0, usableHeight)
        return min(usable, max(maxHeightFloor, (usable * maxHeightRatio).rounded()))
    }

    /// Top edge (maxY) for a Rail of `height`, kept fully inside `usable`. `nil` fraction = default.
    public static func top(fraction: Double?, height: CGFloat, usable: CGRect) -> CGFloat {
        let wanted = usable.maxY - usable.height * CGFloat(clampFraction(fraction ?? defaultFraction))
        return clampTop(wanted, height: height, usable: usable)
    }

    /// Keeps a Rail of `height` inside `usable`; a Rail taller than the area hangs from the top.
    public static func clampTop(_ top: CGFloat, height: CGFloat, usable: CGRect) -> CGFloat {
        let lowest = min(usable.minY + height, usable.maxY)
        return min(max(top, lowest), usable.maxY)
    }

    /// Fraction to store for a Rail whose top edge is at `top`.
    public static func fraction(forTop top: CGFloat, usable: CGRect) -> Double {
        guard usable.height > 0 else { return defaultFraction }
        return clampFraction(Double((usable.maxY - top) / usable.height))
    }

    /// Whether the press has moved far enough vertically to be a drag.
    public static func isDrag(from start: CGPoint, to current: CGPoint) -> Bool {
        abs(current.y - start.y) >= dragThreshold
    }

    /// Reset is disabled at the default position (MOVE-04).
    public static func isDefault(_ fraction: Double?) -> Bool {
        guard let fraction else { return true }
        return abs(fraction - defaultFraction) < 0.0005
    }

    private static func clampFraction(_ value: Double) -> Double { min(max(value, 0), 1) }
}
