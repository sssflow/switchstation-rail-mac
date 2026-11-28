import SwiftUI

/// Rail background: left corners rounded, flush with the right screen edge (U01 R4).
struct RailShape: Shape {
    var radius: CGFloat = RailTokens.radiusRail

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius,
                               bottomTrailingRadius: 0, topTrailingRadius: 0, style: .continuous)
            .path(in: rect)
    }
}

/// 1 pt border on top / left / bottom only - open on the screen-edge side.
struct RailBorder: Shape {
    var radius: CGFloat = RailTokens.radiusRail

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 0.5, dy: 0.5)
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + radius, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX, y: r.minY + radius), radius: radius)
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - radius))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX + radius, y: r.maxY), radius: radius)
        p.addLine(to: CGPoint(x: rect.maxX, y: r.maxY))
        return p
    }
}

extension View {
    /// Fill + 3-sided border used by both the collapsed and the expanded Rail. The drop shadow comes
    /// from the panel (`hasShadow`), which follows this shape's alpha.
    func railChrome() -> some View {
        background(RailShape().fill(RailTokens.surfaceBg))
            .overlay(RailBorder().stroke(RailTokens.surfaceBorder, lineWidth: 1))
            .clipShape(RailShape())
    }
}
