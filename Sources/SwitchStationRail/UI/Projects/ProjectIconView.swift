import SwitchStationCore
import SwiftUI

/// Project tile at any size (`component.project-icon` › Tile; header 18, popover 24, dock 28,
/// picker preview 48). Monogram on `$mono-N`, emoji on `$surface-hover`, image scale-to-fill (U09 R4).
struct ProjectIconView: View {
    let source: ProjectIconSource
    let size: CGFloat
    @EnvironmentObject private var icons: ProjectIconStore

    private var radius: CGFloat { (size * 0.25).rounded() }

    var body: some View {
        Group {
            switch source {
            case .monogram(let letters, let colorIndex):
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tileFill(colorIndex))
                    .overlay(
                        Text(letters)
                            .font(.system(size: max(7, (size * 0.38).rounded()), weight: .bold))
                            .tracking(0.2)
                            .foregroundStyle(colorIndex == 0 ? RailTokens.textPrimary : .white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)  // user text (ICON-03) can be wider than a monogram
                            .padding(.horizontal, 2)
                    )
            case .emoji(let emoji, let colorIndex):
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tileFill(colorIndex))
                    .overlay(Text(emoji).font(.system(size: size * 0.62)))
            case .symbol(let name, let colorIndex):
                // U09 R8-5: white glyph on a color, primary glyph on the neutral tile.
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tileFill(colorIndex))
                    .overlay(
                        Image(systemName: name)
                            .font(.system(size: (size * 0.55).rounded(), weight: .medium))
                            .foregroundStyle(colorIndex == 0 ? RailTokens.textPrimary : .white)
                    )
            case .image(let path):
                if let image = icons.image(at: path) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(RailTokens.surfaceHover)
                }
            }
        }
        .frame(width: size, height: size)
    }

    private func tileFill(_ colorIndex: Int) -> Color {
        colorIndex == 0 ? RailTokens.surfaceHover : RailTokens.monoColor(colorIndex)
    }
}
