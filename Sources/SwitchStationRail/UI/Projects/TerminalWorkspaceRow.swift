import SwitchStationCore
import SwiftUI

/// "Sidepulse Terminal · N terminals · M running" (U07 `qzaQZ`, U08 `K4C61`). Click → its window (T-IPC-04).
/// Counts only - never terminal names or output.
struct TerminalWorkspaceRow: View {
    let presence: TerminalPresence
    /// U07: 24 pt glyph, highlighted; U08: 18 pt glyph.
    var large = false
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: large ? 10 : 8) {
                Image(systemName: "apple.terminal")
                    .font(.system(size: large ? 12 : 10, weight: .medium))
                    .foregroundStyle(RailTokens.textPrimary)
                    .frame(width: large ? 24 : 18, height: large ? 24 : 18)
                    .background(RoundedRectangle(cornerRadius: large ? 6 : 5).fill(RailTokens.surfaceBg))
                    .overlay(RoundedRectangle(cornerRadius: large ? 6 : 5).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
                VStack(alignment: .leading, spacing: large ? 2 : 1) {
                    Text("SwitchStation Workspace")
                        .font(RailTokens.font(RailTokens.fsBody, .semibold))
                        .foregroundStyle(RailTokens.textPrimary)
                    Text(presence.summary)
                        .font(RailTokens.font(RailTokens.fsMeta))
                        .foregroundStyle(RailTokens.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(RailTokens.textTertiary)
            }
            .padding(EdgeInsets(top: large ? 8 : 6, leading: large ? 10 : 8, bottom: large ? 8 : 6, trailing: large ? 10 : 8))
            .background(RoundedRectangle(cornerRadius: RailTokens.radiusRow)
                .fill(hovered || large ? RailTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Open SwitchStation Workspace")
    }
}
