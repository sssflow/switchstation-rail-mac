import Foundation

/// Codex 0.164+ runs its hooks under a shared `codex app-server` daemon, so a Codex session's hook ancestry
/// never passes through a column's shell (ADR-020 Am. 1). When `anc` binds nothing, the session goes to a
/// column of its project that runs `codex` - only when one column stands out, never a guess.
public enum CodexColumnFallback {
    public static let processName = "codex"

    /// A column that runs `codex` right now, with the root of its workspace (both paths through `realpath`).
    public struct Candidate: Hashable, Sendable {
        public let ref: TerminalRef
        public let root: String

        public init(ref: TerminalRef, root: String) {
            self.ref = ref
            self.root = root
        }
    }

    public enum Outcome: Equatable, Sendable {
        case bound(TerminalRef)
        /// No column of the session's project runs Codex.
        case none
        /// Several do: left unbound.
        case ambiguous(Int)
    }

    /// In order: `previous` (the column this session was bound to this way) while it still runs Codex; the only
    /// column of the project running Codex; the focused column, when the session's event just arrived (the user
    /// pressed Return there); the only one not already holding another Codex session. Otherwise unbound.
    public static func resolve(cwd: String?, previous: TerminalRef?, running: [Candidate],
                               focused: Set<TerminalRef> = [], occupied: Set<TerminalRef> = []) -> Outcome {
        if let previous, running.contains(where: { $0.ref == previous }) { return .bound(previous) }
        guard let cwd else { return .none }
        let matches = running.filter { contains(root: $0.root, path: cwd) }.map(\.ref)
        if matches.isEmpty { return .none }
        if matches.count == 1 { return .bound(matches[0]) }
        let inFocus = matches.filter(focused.contains)
        if inFocus.count == 1 { return .bound(inFocus[0]) }
        let free = matches.filter { !occupied.contains($0) }
        if free.count == 1 { return .bound(free[0]) }
        return .ambiguous(matches.count)
    }

    /// `path` is `root` or inside it ("/a/b" is not inside "/a/bc").
    public static func contains(root: String, path: String) -> Bool {
        let base = root.count > 1 && root.hasSuffix("/") ? String(root.dropLast()) : root
        return path == base || path.hasPrefix(base == "/" ? "/" : base + "/")
    }
}
