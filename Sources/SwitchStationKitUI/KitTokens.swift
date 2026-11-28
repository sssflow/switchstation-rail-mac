import AppKit
import SwiftUI

/// The shared surfaces' tokens (same values as the Rail's `RailTokens` / the `.pen` variables), so a sheet
/// shown by either app looks the same.
public enum KitTokens {
    public static let surfaceBg = dynamic(0xFBFBFA, 0x232326)
    public static let surfaceRaised = dynamic(0xFFFFFF, 0x2C2C30)
    public static let surfaceBorder = dynamic(0xE3E3E0, 0x3A3A3F)
    public static let surfaceHover = dynamic(0xF0F0EE, 0x323237)
    public static let textPrimary = dynamic(0x1C1C1E, 0xF2F2F4)
    public static let textSecondary = dynamic(0x6B6B70, 0xA1A1A8)
    public static let textTertiary = dynamic(0x9C9CA1, 0x6E6E75)
    public static let textInverse = dynamic(0xFFFFFF, 0x1C1C1E)
    public static let stateWorking = dynamic(0x2F7BF5, 0x4D94FF)
    public static let stateNeedsFeedback = dynamic(0xE5484D, 0xFF6369)
    public static let stateWarning = dynamic(0xC2740C, 0xF0A23B)
    public static let mono: [UInt32] = [0x5B6CF0, 0x0E9F8E, 0xD9622B, 0xB04FC9, 0x2F86C9, 0xC7476B, 0x6A8F2A, 0x8A6B4E]
    public static let fsCaption: CGFloat = 10
    public static let fsMeta: CGFloat = 11
    public static let fsBody: CGFloat = 13

    public static func monoColor(_ index: Int) -> Color { Color(nsColor: monoNSColor(index)) }

    public static func monoNSColor(_ index: Int) -> NSColor { rgb(mono[(max(index, 1) - 1) % mono.count]) }

    public static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark) : rgb(light)
        })
    }
}
