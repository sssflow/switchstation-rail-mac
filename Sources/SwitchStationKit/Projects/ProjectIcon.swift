import Foundation

/// Tile background chosen in the picker (ICON-01, U09 R8-4): neutral `$surface-hover` or `$mono-1…8`.
public enum IconBackground: Hashable, Sendable, Codable {
    case neutral
    case palette(Int)

    /// 0 = neutral, 1…8 = `mono-N` - the form `ProjectIconSource` carries.
    public var colorIndex: Int {
        switch self {
        case .neutral: 0
        case .palette(let i): min(max(i, 1), 8)
        }
    }

    public init(colorIndex: Int) {
        self = colorIndex <= 0 ? .neutral : .palette(min(colorIndex, 8))
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if raw.hasPrefix("mono-"), let i = Int(raw.dropFirst(5)) { self = .palette(i) } else { self = .neutral }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(colorIndex == 0 ? "neutral" : "mono-\(colorIndex)")
    }
}

/// What the tile shows (ICON-01).
public enum ProjectIconGlyph: Hashable, Sendable {
    /// Detected logo or monogram (the background then only recolors the monogram).
    case automatic
    case emoji(String)
    /// SF Symbol name (local, ships with macOS - U09 R8-3).
    case symbol(String)
    /// Up to 2 user-typed characters, drawn like a monogram (ICON-03, U09 R9).
    case text(String)
    /// File name inside `Application Support/Sidepulse/icons/`.
    case image(fileName: String)
}

/// User's icon choice for a project (PRJ-08, ICON-01). Shared by the Rail and Sidepulse Terminal; stored in the
/// Project Registry (`SwitchStationProject.iconChoice`, ADR-021 Am. 1) and, for unregistered projects, in the Mac's
/// preferences.
/// Decodes the v1.0.0 format (`{"emoji":{"_0":…}}` / `{"image":{"fileName":…}}`) unchanged (U09 R8-6).
public struct ProjectIconOverride: Codable, Hashable, Sendable {
    public var glyph: ProjectIconGlyph
    public var background: IconBackground?

    public init(glyph: ProjectIconGlyph, background: IconBackground? = nil) {
        self.glyph = glyph
        self.background = background
    }

    public static func emoji(_ emoji: String, background: IconBackground? = nil) -> Self {
        Self(glyph: .emoji(emoji), background: background)
    }

    public static func symbol(_ name: String, background: IconBackground? = nil) -> Self {
        Self(glyph: .symbol(name), background: background)
    }

    public static func text(_ text: String, background: IconBackground? = nil) -> Self {
        Self(glyph: .text(ProjectMonogram.sanitizedText(text)), background: background)
    }

    public static func image(fileName: String) -> Self { Self(glyph: .image(fileName: fileName)) }

    public var imageFileName: String? {
        if case .image(let file) = glyph { return file }
        return nil
    }

    private enum Key: String, CodingKey { case kind, value, background, emoji, image }
    private enum LegacyKey: String, CodingKey { case _0, fileName }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        if c.contains(.emoji) {
            let legacy = try c.nestedContainer(keyedBy: LegacyKey.self, forKey: .emoji)
            self.init(glyph: .emoji(try legacy.decode(String.self, forKey: ._0)))
            return
        }
        if c.contains(.image) {
            let legacy = try c.nestedContainer(keyedBy: LegacyKey.self, forKey: .image)
            self.init(glyph: .image(fileName: try legacy.decode(String.self, forKey: .fileName)))
            return
        }
        let value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        let glyph: ProjectIconGlyph = switch try c.decode(String.self, forKey: .kind) {
        case "emoji": .emoji(value)
        case "symbol": .symbol(value)
        case "text": .text(ProjectMonogram.sanitizedText(value))
        case "image": .image(fileName: value)
        default: .automatic
        }
        self.init(glyph: glyph, background: try c.decodeIfPresent(IconBackground.self, forKey: .background))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch glyph {
        case .automatic: try c.encode("automatic", forKey: .kind)
        case .emoji(let e): try c.encode("emoji", forKey: .kind); try c.encode(e, forKey: .value)
        case .symbol(let n): try c.encode("symbol", forKey: .kind); try c.encode(n, forKey: .value)
        case .text(let t): try c.encode("text", forKey: .kind); try c.encode(t, forKey: .value)
        case .image(let f): try c.encode("image", forKey: .kind); try c.encode(f, forKey: .value)
        }
        try c.encodeIfPresent(background, forKey: .background)
    }
}

/// Resolved icon (U09 §3): user choice → detected logo → monogram. `colorIndex` 0 = neutral tile,
/// 1…8 = `mono-N`.
public enum ProjectIconSource: Equatable, Sendable {
    case emoji(String, colorIndex: Int = 0)
    case symbol(String, colorIndex: Int)
    case image(path: String)
    case monogram(letters: String, colorIndex: Int)
}

/// Logo detection (PRJ-07, U09 R2): fixed relative paths only, no recursive scan, files ≤ 1 MB.
public struct ProjectLogoFinder: Sendable {
    public typealias FileSize = @Sendable (String) -> Int?
    public typealias ListDirectory = @Sendable (String) -> [String]

    public static let maxBytes = 1_048_576
    static let imageExtensions = ["svg", "png", "ico", "icns", "jpg", "jpeg", "webp"]

    /// Direct candidates in priority order (`.pen` frame `kRDjz`).
    static let fixedCandidates: [String] = {
        var paths: [String] = []
        for dir in ["", "public/", "static/", "app/", "src/app/"] {
            for ext in ["svg", "png", "ico"] { paths.append("\(dir)favicon.\(ext)") }
            paths.append("\(dir)icon.svg")
            paths.append("\(dir)icon.png")
            for ext in ["svg", "png"] { paths.append("\(dir)logo.\(ext)") }
        }
        for name in ["icon", "logo"] {
            for ext in ["svg", "png", "jpg", "jpeg", "webp", "icns"] { paths.append("assets/\(name).\(ext)") }
        }
        return paths
    }()

    private let fileSize: FileSize
    private let listDirectory: ListDirectory

    public init(fileSize: @escaping FileSize = { path in
                    (try? FileManager.default.attributesOfItem(atPath: path))
                        .flatMap { $0[.type] as? FileAttributeType == .typeRegular ? ($0[.size] as? Int) : nil }
                },
                listDirectory: @escaping ListDirectory = { path in
                    (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
                }) {
        self.fileSize = fileSize
        self.listDirectory = listDirectory
    }

    /// Absolute path of the first usable logo, or `nil` (→ monogram).
    public func find(in root: String) -> String? {
        for rel in Self.fixedCandidates {
            let path = (root as NSString).appendingPathComponent(rel)
            if usable(path) { return path }
        }
        return xcodeAppIcon(in: root) ?? androidLauncher(in: root)
    }

    private func usable(_ path: String) -> Bool {
        guard let size = fileSize(path) else { return false }
        return size > 0 && size <= Self.maxBytes
    }

    /// `*.xcassets/AppIcon.appiconset/*.png` one or two levels below the root (largest file wins).
    private func xcodeAppIcon(in root: String) -> String? {
        var assetDirs: [String] = []
        for entry in listDirectory(root) {
            let path = (root as NSString).appendingPathComponent(entry)
            if entry.hasSuffix(".xcassets") { assetDirs.append(path); continue }
            if entry.hasPrefix(".") { continue }
            for child in listDirectory(path) where child.hasSuffix(".xcassets") {
                assetDirs.append((path as NSString).appendingPathComponent(child))
            }
        }
        for dir in assetDirs.sorted() {
            let set = (dir as NSString).appendingPathComponent("AppIcon.appiconset")
            if let best = largestImage(in: set, extensions: ["png"]) { return best }
        }
        return nil
    }

    /// `[app/src/main/]res/mipmap-*/ic_launcher.png` (highest density wins).
    private func androidLauncher(in root: String) -> String? {
        for base in ["res", "app/src/main/res", "android/app/src/main/res"] {
            let res = (root as NSString).appendingPathComponent(base)
            let densities = ["xxxhdpi", "xxhdpi", "xhdpi", "hdpi", "mdpi"]
            let dirs = Set(listDirectory(res))
            for d in densities where dirs.contains("mipmap-\(d)") {
                let path = (res as NSString).appendingPathComponent("mipmap-\(d)/ic_launcher.png")
                if usable(path) { return path }
            }
        }
        return nil
    }

    private func largestImage(in dir: String, extensions: [String]) -> String? {
        listDirectory(dir)
            .filter { extensions.contains(($0 as NSString).pathExtension.lowercased()) }
            .map { (dir as NSString).appendingPathComponent($0) }
            .compactMap { path in fileSize(path).flatMap { $0 <= Self.maxBytes ? (path, $0) : nil } }
            .max { $0.1 < $1.1 }?.0
    }
}

/// U09 R1 precedence (+ ICON-01 backgrounds: emoji default neutral, symbol default the project's
/// monogram color, an automatic choice with a background recolors the monogram).
public enum ProjectIconResolution {
    public static func resolve(key: String?, name: String, override: ProjectIconOverride?,
                               overrideImagePath: (String) -> String?, detectedLogo: String?) -> ProjectIconSource {
        let projectColor = ProjectMonogram.colorIndex(for: key ?? name)
        switch override?.glyph {
        case .emoji(let e)?: return .emoji(e, colorIndex: override?.background?.colorIndex ?? 0)
        case .symbol(let n)?: return .symbol(n, colorIndex: override?.background?.colorIndex ?? projectColor)
        case .text(let t)? where !ProjectMonogram.sanitizedText(t).isEmpty:
            return .monogram(letters: ProjectMonogram.sanitizedText(t),
                             colorIndex: override?.background?.colorIndex ?? projectColor)
        case .text?: break
        case .image(let file)?:
            if let path = overrideImagePath(file) { return .image(path: path) }
        case .automatic?, nil: break
        }
        if let detectedLogo { return .image(path: detectedLogo) }
        return .monogram(letters: ProjectMonogram.letters(for: name),
                         colorIndex: override?.background?.colorIndex ?? projectColor)
    }
}
