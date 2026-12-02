import AppKit
import SwitchStationCore
import SwitchStationKit
import SwitchStationKitUI
import SwiftUI

/// ADR-087 Pop Up When Needed, on the Rail: which project keys carry the mark, and the project menu's switch.
struct PopUpState: Equatable {
    var mode: PopUpMode = .off
    var chosen: [String] = []
    func marks(_ key: String?) -> Bool { PopUpWhenNeeded.showsMark(mode: mode, projectKey: key, chosen: chosen) }
    func on(_ key: String?) -> Bool { PopUpWhenNeeded.applies(mode: mode, projectKey: key, chosen: chosen) }
}

private struct PopUpStateKey: EnvironmentKey { static let defaultValue = PopUpState() }

extension EnvironmentValues {
    var popUp: PopUpState {
        get { self[PopUpStateKey.self] }
        set { self[PopUpStateKey.self] = newValue }
    }
}

/// `.pen` B1 V4 (owner ✓ 2026-12-01): an arc inside the icon's top-left corner, short on the left (clear of the letters),
/// about as long along the top (balanced, owner 2026-12-01). Ink on a light icon, white on a dark one.
struct PopUpMark: View {
    let source: ProjectIconSource
    let size: CGFloat

    var body: some View {
        let s = size / 28
        Path { p in
            p.move(to: CGPoint(x: 2.17 * s, y: 5.71 * s))
            p.addArc(center: CGPoint(x: 7 * s, y: 7 * s), radius: 5 * s, startAngle: .degrees(195), endAngle: .degrees(270), clockwise: false)
            p.addLine(to: CGPoint(x: 8.9 * s, y: 2 * s))
        }
        .stroke(ink ? Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255) : Color.white, style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round))
        .opacity(0.75)                                   // quieter than the icon's letters (owner 2026-12-01)
        .shadow(color: ink ? .clear : .black.opacity(0.25), radius: 0.5)
        .frame(width: size, height: size, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The icon's fill is light (luminance over 0.6): an ink arc. Images and dark tiles: white.
    private var ink: Bool {
        switch source {
        case .monogram(_, let i), .symbol(_, let i), .emoji(_, let i):
            guard i > 0 else { return NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua }
            return Self.luminance(KitTokens.monoNSColor(i)) > 0.6
        case .image: return false
        }
    }

    static func luminance(_ color: NSColor) -> CGFloat {
        guard let c = color.usingColorSpace(.sRGB) else { return 0 }
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }
}
