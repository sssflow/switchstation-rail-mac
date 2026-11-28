import AppKit
import SwitchStationKit
import SwiftUI

/// Project tile at any size (`component.project-icon` › Tile, U09 R4/R8-5): monogram on `$mono-N`, emoji on
/// `$surface-hover`, SF Symbol white on a colour, image scale-to-fill. Same drawing on the Rail and in
/// Sidepulse Terminal.
public struct ProjectIconTile: View {
    let source: ProjectIconSource
    let size: CGFloat
    let image: (String) -> NSImage?

    public init(source: ProjectIconSource, size: CGFloat, image: @escaping (String) -> NSImage? = ProjectIconTile.loadImage) {
        self.source = source
        self.size = size
        self.image = image
    }

    nonisolated public static func loadImage(_ path: String) -> NSImage? {
        guard let image = NSImage(contentsOfFile: path), image.isValid else { return nil }
        return image
    }

    private var radius: CGFloat { (size * 0.25).rounded() }

    public var body: some View {
        Group {
            switch source {
            case .monogram(let letters, let colorIndex):
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill(colorIndex))
                    .overlay(
                        Text(letters)
                            .font(.system(size: max(7, (size * 0.38).rounded()), weight: .bold))
                            .tracking(0.2)
                            .foregroundStyle(colorIndex == 0 ? KitTokens.textPrimary : .white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 2)
                    )
            case .emoji(let emoji, let colorIndex):
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill(colorIndex))
                    .overlay(Text(emoji).font(.system(size: size * 0.62)))
            case .symbol(let name, let colorIndex):
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill(colorIndex))
                    .overlay(
                        Image(systemName: name)
                            .font(.system(size: (size * 0.55).rounded(), weight: .medium))
                            .foregroundStyle(colorIndex == 0 ? KitTokens.textPrimary : .white)
                    )
            case .image(let path):
                if let nsImage = image(path) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(KitTokens.surfaceHover)
                }
            }
        }
        .frame(width: size, height: size)
    }

    private func fill(_ colorIndex: Int) -> Color {
        colorIndex == 0 ? KitTokens.surfaceHover : KitTokens.monoColor(colorIndex)
    }
}
