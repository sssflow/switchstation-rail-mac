import Foundation

public enum ProjectRegistryStoreError: Error, Equatable, Sendable {
    /// Written by a newer Sidepulse. Left untouched; do not save over it.
    case newerVersion(Int)
}

/// Local JSON persistence for the registry (`technical.md` TT6): one file, no database, no cloud.
/// A corrupt file is moved aside and the registry starts empty - it must always be resettable.
public struct ProjectRegistryStore: Sendable {
    public static let fileVersion = 1

    public let url: URL

    public init(url: URL = ProjectRegistryStore.defaultURL) {
        self.url = url
    }

    /// `~/Library/Application Support/SwitchStation/projects.json` - shared by Rail and Workspace.
    public static var defaultURL: URL {
        SwitchStationPaths.supportDirectory.appendingPathComponent("projects.json")
    }

    private struct File: Codable {
        var version: Int
        var registry: ProjectRegistry
    }

    private struct Header: Decodable {
        var version: Int
    }

    /// Missing file → empty registry. Corrupt → moved to `projects.corrupt-<ts>.json`, empty registry.
    public func load(now: Date = Date()) throws -> ProjectRegistry {
        guard let data = try? Data(contentsOf: url) else { return ProjectRegistry() }
        if let header = try? JSONDecoder().decode(Header.self, from: data), header.version > Self.fileVersion {
            throw ProjectRegistryStoreError.newerVersion(header.version)
        }
        if let file = try? JSONDecoder().decode(File.self, from: data), file.version == Self.fileVersion {
            return file.registry
        }
        moveAside(now: now)
        return ProjectRegistry()
    }

    /// Atomic write, owner-only permissions.
    public func save(_ registry: ProjectRegistry) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(File(version: Self.fileVersion, registry: registry)).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func moveAside(now: Date) {
        let stamp = Int(now.timeIntervalSince1970)
        let base = url.deletingPathExtension().lastPathComponent
        let target = url.deletingLastPathComponent().appendingPathComponent("\(base).corrupt-\(stamp).json")
        try? FileManager.default.moveItem(at: url, to: target)
    }
}
