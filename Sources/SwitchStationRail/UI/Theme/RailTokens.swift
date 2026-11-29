import AppKit
import SwitchStationCore
import SwiftUI

/// Single token source for the Rail. Values mirror the variables of the design file
/// (light / dark via the `mode` theme axis).
enum RailTokens {
    // MARK: colors
    static let surfaceBg = dynamic(0xFBFBFA, 0x232326)
    static let surfaceRaised = dynamic(0xFFFFFF, 0x2C2C30)
    static let surfaceBorder = dynamic(0xE3E3E0, 0x3A3A3F)
    static let surfaceHover = dynamic(0xF0F0EE, 0x323237)
    static let textPrimary = dynamic(0x1C1C1E, 0xF2F2F4)
    static let textSecondary = dynamic(0x6B6B70, 0xA1A1A8)
    static let textTertiary = dynamic(0x9C9CA1, 0x6E6E75)
    static let textInverse = dynamic(0xFFFFFF, 0x1C1C1E)
    static let stateNeedsInput = dynamic(0xD99A06, 0xF5B83D)
    static let stateNeedsFeedback = dynamic(0xE5484D, 0xFF6369)
    static let stateWorking = dynamic(0x2F7BF5, 0x4D94FF)
    static let stateIdle = dynamic(0x9C9CA1, 0x6E6E75)
    static let stateWarning = dynamic(0xC2740C, 0xF0A23B)
    /// "Installed" status green (U04 pills / success note, pen literal `#30A46C`).
    static let statusInstalled = Color(nsColor: NSColor(hex: 0x30A46C))
    /// AX banner fill (`#C2740C14` in the pen).
    static let warningBannerFill = Color(nsColor: NSColor(hex: 0xC2740C, alpha: 0x14 / 255.0))
    /// `notice-info-bg` / `notice-info-border` (required Rail update banner, U02 §4upd).
    static let noticeInfoBg = dynamic(0xEEF4FF, 0x1C2A40)
    static let noticeInfoBorder = dynamic(0xC9DCFD, 0x2D4A75)

    /// Monogram palette `mono-1` … `mono-8` (U09 R3). Same in light and dark.
    static let mono: [Color] = [0x5B6CF0, 0x0E9F8E, 0xD9622B, 0xB04FC9, 0x2F86C9, 0xC7476B, 0x6A8F2A, 0x8A6B4E]
        .map { Color(nsColor: NSColor(hex: $0)) }

    static func monoColor(_ index: Int) -> Color { mono[(max(index, 1) - 1) % mono.count] }

    static func stateColor(_ state: SessionState) -> Color {
        switch state {
        case .needsInput: stateNeedsInput
        case .needsFeedback: stateNeedsFeedback
        case .working: stateWorking
        case .idle: stateIdle
        }
    }

    // MARK: geometry (Tech Spec §6)
    static let collapsedWidth: CGFloat = 34          // rail-collapsed-width
    static let projectDockWidth: CGFloat = 44        // rail-project-width
    static let popoverWidth: CGFloat = 320
    static let expandedWidth: CGFloat = 320          // rail-expanded-width
    /// ADR-017: the expanded Rail / dock grows to 80% of the usable height (floor 520) - `RailPosition.maxHeight`.
    static let expandedMaxHeightFloor = RailPosition.maxHeightFloor  // rail-expanded-max-height
    static let expandedMaxHeightRatio = RailPosition.maxHeightRatio  // rail-expanded-max-height-ratio
    static let legendHeight: CGFloat = 24            // component.state-legend (POL-02)
    static let anchorFraction: CGFloat = 0.33        // top edge at 33% of the usable height (default, ADR-011)
    static let dockTopPadding: CGFloat = 3           // project dock: space above the counts block
    static let dockBottomPadding: CGFloat = 4        // project dock: space below the icon column
    static let radiusRail: CGFloat = 10
    static let radiusRow: CGFloat = 7
    static let sp1: CGFloat = 4
    static let sp2: CGFloat = 8
    static let sp3: CGFloat = 12
    static let sp4: CGFloat = 16

    // MARK: type - the pen uses Inter; the app uses the system font (Inter is not bundled).
    static let fsCaption: CGFloat = 10
    static let fsMeta: CGFloat = 11
    static let fsBody: CGFloat = 13

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    // MARK: motion
    static let expandDuration: TimeInterval = 0.15
    /// MOT-01: half a breathing cycle (1.6 s full), dimmest opacity.
    static let pulseHalfPeriod: TimeInterval = 0.8
    static let pulseMinOpacity: Double = 0.35

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
