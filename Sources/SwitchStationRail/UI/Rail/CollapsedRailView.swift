import SwitchStationCore
import SwiftUI

/// U01 · Collapsed Rail (HUD-02). Pen frames `sMa8M` / `OAXLk` / `MCVg2` / `xlyOf`.
struct CollapsedRailView: View {
    let content: CollapsedRailContent
    let expand: () -> Void
    var endSuperFocus: () -> Void = {}
    @Environment(\.superFocusMute) private var superFocus

    var body: some View {
        VStack(spacing: 0) {
            // ADR-080 SF-2: countdown on top while a Super Focus runs; the counts below turn grey.
            if let focus = superFocus.focus {
                SuperFocusCap(focus: focus, width: RailTokens.collapsedWidth, end: endSuperFocus)
                Rectangle().fill(RailTokens.surfaceBorder).frame(width: 16, height: 1)
            }
            switch content {
            case .neutralHandle:
                NeutralHandle()
            case .indicators(let items):
                ForEach(Array(items.enumerated()), id: \.element.state) { index, item in
                    if index > 0 {
                        Rectangle().fill(RailTokens.surfaceBorder).frame(width: 16, height: 1)
                    }
                    CountIndicator(indicator: item)
                        .superFocusMuted(superFocus.isActive, opacity: 0.45)
                }
            }
        }
        .padding(.vertical, 3)
        .frame(width: RailTokens.collapsedWidth)
        .railChrome()
        .contentShape(Rectangle())
        .onTapGesture(perform: expand)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Attention Rail")
        .accessibilityValue(accessibilityCounts)
    }

    private var accessibilityCounts: String {
        guard case .indicators(let items) = content else { return "" }
        return items.map { "\(RailPresentation.stateText($0.state)) \($0.count)" }.joined(separator: ", ")
    }
}

/// `component.count-indicator` (`NuK7D`); a zero slot is dimmed (ADR-013, U01 R-STABLE-2, `.pen` `e9t6Rs`).
struct CountIndicator: View {
    let indicator: CollapsedRailContent.Indicator
    var width: CGFloat = RailTokens.collapsedWidth

    var body: some View {
        VStack(spacing: 3) {
            // Summary count: static (POL-01).
            Circle().fill(RailTokens.stateColor(indicator.state)).frame(width: 8, height: 8)
                .opacity(indicator.isEmpty ? 0.3 : 1)
            Text(indicator.text)
                .font(RailTokens.font(12, .semibold))
                .foregroundStyle(indicator.isEmpty ? RailTokens.textTertiary : RailTokens.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.vertical, 7)
        .frame(width: width)
    }
}

/// `component.neutral-handle` (`KKJxW`).
struct NeutralHandle: View {
    var width: CGFloat = RailTokens.collapsedWidth

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(RailTokens.textTertiary)
            .frame(width: 4, height: 20)
            .frame(width: width, height: 44)
    }
}
