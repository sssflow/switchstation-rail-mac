import Foundation

/// Session label derivation (PRD §14, Tech Spec §20, SES-04):
/// 1. Git repository root basename  2. cwd basename  3. captured window title  4. "<Provider> Session".
///
/// Git root is found by walking up from cwd looking for a `.git` entry (directory or worktree file);
/// no `git` process is spawned. Computed only when a session registers or its cwd/binding changes.
/// Prompt text is never an input.
public struct LabelDeriver: Sendable {
    public typealias Exists = @Sendable (String) -> Bool

    private let exists: Exists
    private let maxDepth: Int

    public init(maxDepth: Int = 64, exists: @escaping Exists = { FileManager.default.fileExists(atPath: $0) }) {
        self.exists = exists
        self.maxDepth = maxDepth
    }

    public func label(provider: AgentProvider, cwd: String?, windowTitle: String?) -> String {
        if let cwd, let root = gitRoot(for: cwd), let name = Self.basename(root) {
            return name
        }
        if let cwd, let name = Self.basename(cwd) {
            return name
        }
        if let title = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        return provider.fallbackLabel
    }

    public func gitRoot(for cwd: String) -> String? {
        guard cwd.hasPrefix("/") else { return nil }
        var dir = (cwd as NSString).standardizingPath
        for _ in 0..<maxDepth {
            if exists((dir as NSString).appendingPathComponent(".git")) { return dir }
            let parent = (dir as NSString).deletingLastPathComponent
            if parent == dir || parent.isEmpty { return nil }
            dir = parent
        }
        return nil
    }

    static func basename(_ path: String) -> String? {
        let name = ((path as NSString).standardizingPath as NSString).lastPathComponent
        return name.isEmpty || name == "/" ? nil : name
    }
}
