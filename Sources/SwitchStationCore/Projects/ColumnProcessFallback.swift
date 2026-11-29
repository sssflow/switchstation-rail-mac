import Foundation

/// Providers that run hooks under a shared daemon (Codex 0.164+ `codex app-server`, `ProviderCapabilities
/// .hooksShareDaemon`) never have a column's shell in the hook ancestry (ADR-020 Am. 1, ADR-079). When `anc` binds
/// nothing, the session goes to a column of its project that runs the agent's process - only when one column
/// stands out, never a guess.
public enum ColumnProcessFallback {

    /// A column that runs the agent right now, with the root of its workspace (both paths through `realpath`).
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
        /// No column of the session's project runs the agent.
        case none
        /// Several do: left unbound.
        case ambiguous(Int)
    }

    /// In order: `previous` (the column this session was bound to this way) while it still runs the agent; the only
    /// column of the project running it; the focused column, when the session's event just arrived (the user
    /// pressed Return there); the only one not already holding another session of the same provider. Otherwise unbound.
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
