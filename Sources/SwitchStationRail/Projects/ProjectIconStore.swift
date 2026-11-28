import AppKit
import SwitchStationCore
import Combine
import UniformTypeIdentifiers

/// Resolves and caches project icons (PRJ-07/08, U09). Logo detection runs off the main thread, is
/// read-only and limited to fixed paths; results are cached per project key for the app's lifetime.
@MainActor
final class ProjectIconStore: ObservableObject {
    private let settings: ProjectSettings
    private let finder = ProjectLogoFinder()
    /// key → detected logo path (`nil` = none found). Missing key = not looked up yet.
    @Published private var detected: [String: String?] = [:]
    private var inFlight: Set<String> = []
    private var images: [String: NSImage] = [:]

    static var iconsDirectory: URL { ProjectIconFiles.directory }

    init(settings: ProjectSettings) {
        self.settings = settings
    }

    func source(for project: Project) -> ProjectIconSource {
        if let key = project.key, detected[key] == nil { detect(key) }
        return ProjectIconResolution.resolve(
            key: project.key, name: project.name,
            override: project.key.flatMap { settings.iconOverrides[$0] },
            overrideImagePath: { file in
                let path = Self.iconsDirectory.appendingPathComponent(file).path
                return FileManager.default.fileExists(atPath: path) ? path : nil
            },
            detectedLogo: project.key.flatMap { detected[$0] ?? nil })
    }

    /// What "Automatic" would show (detected logo or monogram), ignoring any override.
    func automaticSource(for project: Project) -> ProjectIconSource {
        ProjectIconResolution.resolve(key: project.key, name: project.name, override: nil,
                                      overrideImagePath: { _ in nil },
                                      detectedLogo: project.key.flatMap { detected[$0] ?? nil })
    }

    /// Whether automatic detection found a logo (for the picker's "Automatic" subtitle).
    func hasDetectedLogo(_ key: String) -> Bool { (detected[key] ?? nil) != nil }

    func image(at path: String) -> NSImage? {
        if let cached = images[path] { return cached }
        guard let image = NSImage(contentsOfFile: path), image.isValid else { return nil }
        images[path] = image
        return image
    }

    // MARK: overrides (PRJ-08)

    /// Emoji / symbol / automatic-with-background choice (ICON-01). Drops any copied image.
    func choose(_ glyph: ProjectIconGlyph, background: IconBackground?, for key: String) {
        removeCustomImage(for: key)
        if glyph == .automatic, background == nil {
            settings.setIconOverride(nil, for: key)
        } else {
            settings.setIconOverride(ProjectIconOverride(glyph: glyph, background: background), for: key)
        }
    }

    /// Copies the picked file into Application Support so the original can move or disappear.
    func chooseImage(_ url: URL, for key: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.iconsDirectory, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
        let name = "\(SessionTag.short(key)).\(ext)"
        let dest = Self.iconsDirectory.appendingPathComponent(name)
        removeCustomImage(for: key)
        try fm.copyItem(at: url, to: dest)
        images[dest.path] = nil
        settings.setIconOverride(.image(fileName: name), for: key)
    }

    func resetToAutomatic(_ key: String) {
        removeCustomImage(for: key)
        settings.setIconOverride(nil, for: key)
    }

    private func removeCustomImage(for key: String) {
        guard let file = settings.iconOverrides[key]?.imageFileName else { return }
        let url = Self.iconsDirectory.appendingPathComponent(file)
        images[url.path] = nil
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: detection (PRJ-07)

    private func detect(_ key: String) {
        guard !inFlight.contains(key) else { return }
        inFlight.insert(key)
        let finder = finder
        Task.detached(priority: .utility) {
            let found = finder.find(in: key)
            await MainActor.run {
                self.inFlight.remove(key)
                // A logo that cannot be decoded (e.g. a broken SVG) falls back to the monogram.
                if let found, NSImage(contentsOfFile: found)?.isValid != true {
                    self.detected[key] = .some(nil)
                } else {
                    self.detected[key] = .some(found)
                }
            }
        }
    }

}
