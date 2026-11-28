import Foundation

/// Project identity (ADR-004, PRJ-01): the realpath of the git root found by walking up from `cwd`
/// (a worktree's `.git` file makes it its own project). Outside a repo the key is the cwd realpath.
/// No cwd → `nil`, i.e. the "Other" group. Window titles, editor names and session ids are never keys.
public struct ProjectIdentity: Sendable {
    public typealias Realpath = @Sendable (String) -> String

    private let roots: LabelDeriver
    private let realpath: Realpath

    public init(exists: @escaping LabelDeriver.Exists = { FileManager.default.fileExists(atPath: $0) },
                realpath: @escaping Realpath = { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }) {
        self.roots = LabelDeriver(exists: exists)
        self.realpath = realpath
    }

    public func key(forCwd cwd: String?) -> String? {
        guard let cwd, cwd.hasPrefix("/") else { return nil }
        let real = realpath((cwd as NSString).standardizingPath)
        return roots.gitRoot(for: real) ?? real
    }

    /// Display names: basename, or "basename (parent)" when two keys share a basename (PRJ-10).
    public static func displayNames(for keys: some Sequence<String>) -> [String: String] {
        let unique = Set(keys)
        let byBase = Dictionary(grouping: unique) { basename($0) }
        var names: [String: String] = [:]
        for (base, group) in byBase {
            if group.count == 1 {
                names[group[0]] = base
            } else {
                for key in group {
                    let parent = basename((key as NSString).deletingLastPathComponent)
                    names[key] = parent.isEmpty || parent == "/" ? key : "\(base) (\(parent))"
                }
            }
        }
        return names
    }

    /// `~/…` form for popover headers (U07 R4).
    public static func abbreviatedPath(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty, path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    static func basename(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }
}
