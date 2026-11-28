import AppKit
import SwitchStationKit
import SwiftUI
import UniformTypeIdentifiers

/// What the picker returns; the host (Rail or Terminal) stores it.
public enum IconPickerResult: Equatable, Sendable {
    /// Automatic / emoji / symbol / text, with an optional background (`nil` = default for that glyph).
    case glyph(ProjectIconGlyph, IconBackground?)
    case image(URL)
    case unchanged
}

extension ProjectIconPicker {
    public static let allowedImageTypes: [UTType] = [.png, .jpeg, .svg, .icns, .ico, .webP, .tiff, .heic]
}

/// U09 · "Change Icon…" (PRJ-08, ICON-02, ICON-03): Automatic · Emoji · Symbols · Text · Image + Background.
/// Shown by the Rail and by Project Settings in Sidepulse Terminal (ADR-021 Am. 1) - pen `k4jbuK` `hagho`
/// `TDUlh`, U16 `Snpe3`. The host stores the result.
public struct ProjectIconPicker: View {
    let name: String
    /// Shown under the name (abbreviated root).
    let subtitle: String?
    /// Key of the project's own colour (`ProjectMonogram.colorIndex(for:)`).
    let colorKey: String
    let initial: ProjectIconOverride?
    let hasDetectedLogo: Bool
    /// What Automatic shows (detected logo or monogram) and what the project shows now.
    let automatic: ProjectIconSource
    let current: ProjectIconSource
    let image: (String) -> NSImage?
    let done: (IconPickerResult) -> Void
    let cancel: () -> Void

    private enum Tab: String, CaseIterable {
        case automatic = "Automatic", emoji = "Emoji", symbols = "Symbols", text = "Text", image = "Image"
    }

    @State private var tab: Tab
    @State private var emoji: String
    @State private var symbol: String
    @State private var text: String
    @State private var background: IconBackground?
    @State private var imageURL: URL?
    @State private var emojiGroup = IconCatalog.emoji[0].name
    @State private var symbolGroup = IconCatalog.symbols[0].name
    @State private var search = ""

    /// SF Symbols that exist on this macOS (U09 R8-3).
    private static let availableSymbols: Set<String> = Set(IconCatalog.symbols.flatMap(\.items)
        .filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })

    public init(name: String, subtitle: String?, colorKey: String, initial: ProjectIconOverride?, hasDetectedLogo: Bool,
                automatic: ProjectIconSource, current: ProjectIconSource,
                image: @escaping (String) -> NSImage? = ProjectIconTile.loadImage,
                done: @escaping (IconPickerResult) -> Void, cancel: @escaping () -> Void) {
        self.name = name
        self.subtitle = subtitle
        self.colorKey = colorKey
        self.initial = initial
        self.hasDetectedLogo = hasDetectedLogo
        self.automatic = automatic
        self.current = current
        self.image = image
        self.done = done
        self.cancel = cancel
        var tab = Tab.automatic, emoji = IconCatalog.emoji[0].items[0], symbol = "terminal"
        var text = ProjectMonogram.letters(for: name)
        switch initial?.glyph {
        case .text(let t)?: tab = .text; text = t
        case .emoji(let e)?: tab = .emoji; emoji = e
        case .symbol(let n)?: tab = .symbols; symbol = n
        case .image?: tab = .image
        case .automatic?, nil: break
        }
        _tab = State(initialValue: tab)
        _emoji = State(initialValue: emoji)
        _symbol = State(initialValue: symbol)
        _text = State(initialValue: text)
        _background = State(initialValue: initial?.background)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ProjectIconTile(source: previewSource, size: 48, image: image)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Icon for \(name)")
                        .font(KitTokens.font(KitTokens.fsBody, .bold))
                        .foregroundStyle(KitTokens.textPrimary)
                    if let subtitle {
                        Text(subtitle)
                            .font(KitTokens.font(KitTokens.fsMeta))
                            .foregroundStyle(KitTokens.textTertiary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            tabs
            content
            if tab != .image { backgroundRow }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Done") { done(choice) }
                    .keyboardShortcut(.defaultAction)
                    .disabled((tab == .image && imageURL == nil && initial?.imageFileName == nil)
                              || (tab == .text && ProjectMonogram.sanitizedText(text).isEmpty))
            }
        }
        .padding(16)
        .frame(width: 400)
        .background(KitTokens.surfaceBg)
    }

    // MARK: tabs (U09 R8-1)

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases, id: \.self) { t in
                let on = tab == t
                Text(t.rawValue)
                    .font(KitTokens.font(KitTokens.fsMeta, on ? .semibold : .regular))
                    .foregroundStyle(on ? KitTokens.textPrimary : KitTokens.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(on ? KitTokens.surfaceBg : .clear)
                        .shadow(color: on ? .black.opacity(0.1) : .clear, radius: 1, y: 1))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        tab = t
                        if t == .image, imageURL == nil { pickImage() }
                    }
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(KitTokens.surfaceHover))
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .automatic:
            Text(hasDetectedLogo ? "Using the logo found in the project." : "No logo found in the project - using monogram.")
                .font(KitTokens.font(KitTokens.fsMeta))
                .foregroundStyle(KitTokens.textSecondary)
        case .emoji:
            chips(IconCatalog.emoji.map(\.name), selected: $emojiGroup)
            grid(IconCatalog.emoji.first { $0.name == emojiGroup }?.items ?? [], selected: emoji) { emoji = $0 } cell: { e in
                Text(e).font(.system(size: 17))
            }
        case .symbols:
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(KitTokens.textTertiary)
                TextField("Search symbols", text: $search)
                    .textFieldStyle(.plain)
                    .font(KitTokens.font(KitTokens.fsMeta))
            }
            .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
            .background(RoundedRectangle(cornerRadius: 6).fill(KitTokens.surfaceHover))
            if search.isEmpty { chips(IconCatalog.symbols.map(\.name), selected: $symbolGroup) }
            grid(symbolItems, selected: symbol) { symbol = $0 } cell: { name in
                Image(systemName: name).font(.system(size: 15)).foregroundStyle(KitTokens.textPrimary)
            }
        case .text:
            // ICON-03 (U09 R9): at most 2 characters, drawn like a monogram.
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(KitTokens.font(KitTokens.fsBody))
                .padding(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
                .background(RoundedRectangle(cornerRadius: 6).fill(KitTokens.surfaceHover))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(KitTokens.stateWorking, lineWidth: 1.5))
                .onChange(of: text) { _, new in
                    if new.count > ProjectMonogram.maxTextLength { text = String(new.prefix(ProjectMonogram.maxTextLength)) }
                }
                .accessibilityLabel("Icon text")
            Text("Up to 2 characters - letters, numbers or symbols.")
                .font(KitTokens.font(KitTokens.fsMeta))
                .foregroundStyle(KitTokens.textTertiary)
        case .image:
            HStack {
                Text(imageURL?.lastPathComponent ?? (initial?.imageFileName != nil ? "Current custom image"
                                                     : "PNG, JPG, SVG or ICNS - copied into SwitchStation"))
                    .font(KitTokens.font(KitTokens.fsMeta))
                    .foregroundStyle(KitTokens.textSecondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose…", action: pickImage)
            }
        }
    }

    private var symbolItems: [String] {
        let all = IconCatalog.symbols.flatMap(\.items)
        let items = search.isEmpty ? (IconCatalog.symbols.first { $0.name == symbolGroup }?.items ?? [])
                                   : all.filter { $0.localizedCaseInsensitiveContains(search.replacingOccurrences(of: " ", with: ".")) }
        var seen = Set<String>()
        return items.filter { Self.availableSymbols.contains($0) && seen.insert($0).inserted }
    }

    private func chips(_ names: [String], selected: Binding<String>) -> some View {
        HStack(spacing: 4) {
            ForEach(names, id: \.self) { name in
                let on = selected.wrappedValue == name
                Text(name)
                    .font(KitTokens.font(KitTokens.fsCaption, .semibold))
                    .foregroundStyle(on ? KitTokens.textInverse : KitTokens.textSecondary)
                    .padding(EdgeInsets(top: 2, leading: 7, bottom: 2, trailing: 7))
                    .background(Capsule().fill(on ? KitTokens.textPrimary : .clear))
                    .overlay(Capsule().stroke(on ? .clear : KitTokens.surfaceBorder, lineWidth: 1))
                    .contentShape(Capsule())
                    .onTapGesture { selected.wrappedValue = name }
            }
        }
    }

    private func grid<Cell: View>(_ items: [String], selected: String, pick: @escaping (String) -> Void,
                                  @ViewBuilder cell: @escaping (String) -> Cell) -> some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 4), count: 9), spacing: 4) {
                ForEach(items, id: \.self) { item in
                    let on = item == selected
                    cell(item)
                        .frame(width: 36, height: 30)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? KitTokens.surfaceRaised : .clear))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(on ? KitTokens.stateWorking : .clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                        .onTapGesture { pick(item) }
                        .help(item)
                        .accessibilityLabel(item)
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
        .frame(height: 150)
    }

    // MARK: background (U09 R8-4)

    private var backgroundRow: some View {
        HStack(spacing: 8) {
            Text("Background")
                .font(KitTokens.font(KitTokens.fsMeta, .semibold))
                .foregroundStyle(KitTokens.textSecondary)
            HStack(spacing: 6) {
                ForEach(0...8, id: \.self) { index in
                    let on = effectiveBackground.colorIndex == index
                    Circle()
                        .fill(index == 0 ? KitTokens.surfaceHover : KitTokens.monoColor(index))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(on ? KitTokens.stateWorking : KitTokens.surfaceBorder,
                                                       lineWidth: on ? 2 : 1))
                        .contentShape(Circle())
                        .onTapGesture { background = IconBackground(colorIndex: index) }
                        .accessibilityLabel(index == 0 ? "Neutral" : "Color \(index)")
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
    }

    /// The background the preview uses when none was picked (R8-4 defaults).
    private var effectiveBackground: IconBackground {
        if let background { return background }
        switch tab {
        case .emoji: return .neutral
        default: return IconBackground(colorIndex: ProjectMonogram.colorIndex(for: colorKey))
        }
    }

    // MARK: result

    private var choice: IconPickerResult {
        switch tab {
        case .automatic:
            return initial == nil && background == nil ? .unchanged : .glyph(.automatic, background)
        case .emoji: return .glyph(.emoji(emoji), background)
        case .symbols: return .glyph(.symbol(symbol), background)
        case .text: return .glyph(.text(ProjectMonogram.sanitizedText(text)), background)
        case .image: return imageURL.map(IconPickerResult.image) ?? .unchanged
        }
    }

    private var previewSource: ProjectIconSource {
        let index = effectiveBackground.colorIndex
        switch tab {
        case .emoji: return .emoji(emoji, colorIndex: index)
        case .symbols: return .symbol(symbol, colorIndex: index)
        case .text:
            let letters = ProjectMonogram.sanitizedText(text)
            return .monogram(letters: letters.isEmpty ? "?" : letters, colorIndex: index)
        case .image:
            if let imageURL { return .image(path: imageURL.path) }
            return current
        case .automatic:
            let auto = automatic
            if case .monogram(let letters, _) = auto, background != nil { return .monogram(letters: letters, colorIndex: index) }
            return auto
        }
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ProjectIconPicker.allowedImageTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { imageURL = url }
    }
}
