import Foundation

/// Path rules shared by Core and Terminal so both resolve a cwd to the same project (ADR-004, ADR-019 §4).
/// File-system access is injected so tests run on plain strings.
public struct ProjectPath: Sendable {
    public typealias Exists = @Sendable (String) -> Bool
    public typealias Realpath = @Sendable (String) -> String

    static let maxDepth = 64

    private let fileExists: Exists
    private let realpath: Realpath

    public init(exists: @escaping Exists = { FileManager.default.fileExists(atPath: $0) },
                realpath: @escaping Realpath = { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }) {
        self.fileExists = exists
        self.realpath = realpath
    }

    public func exists(_ path: String) -> Bool { fileExists(path) }

    /// Absolute, standardized, symlinks resolved. `nil` for relative or empty paths.
    public func normalized(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let real = realpath((path as NSString).standardizingPath)
        return real.count > 1 && real.hasSuffix("/") ? String(real.dropLast()) : real
    }

    /// Nearest ancestor (or the path itself) holding `.git` - a worktree's `.git` file counts.
    public func gitRoot(for path: String) -> String? {
        guard var dir = normalized(path) else { return nil }
        for _ in 0..<Self.maxDepth {
            if exists((dir as NSString).appendingPathComponent(".git")) { return dir }
            let parent = (dir as NSString).deletingLastPathComponent
            if parent == dir || parent.isEmpty { return nil }
            dir = parent
        }
        return nil
    }

    /// `path` is `root` or inside it, by whole components (`/a/app` does not contain `/a/apple`).
    public static func contains(root: String, path: String) -> Bool {
        root == "/" || path == root || path.hasPrefix(root + "/")
    }

    public static func basename(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? path : name
    }
}
