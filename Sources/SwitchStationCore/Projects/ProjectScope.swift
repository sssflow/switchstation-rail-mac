import Foundation

/// Pin-as-scope (ADR-007, PRJ-13): a pinned project claims every session whose key lies inside it;
/// with nested pins the deepest one wins. Pure path logic, no file system access.
public enum ProjectScope {
    /// - `workspaceRoots`: roots of open SwitchStation Workspace windows. One that sits inside the pin claiming the key
    ///   (deeper than it) wins instead: a folder opened as its own project gets its own row (ADR-044 Am. 2, amends
    ///   ADR-007). Roots outside every pin change nothing.
    public static func effectiveKey(_ key: String?, pinned: some Sequence<String>, workspaceRoots: some Sequence<String> = [String]()) -> String? {
        guard let key else { return nil }
        guard let pin = pinned.filter({ contains($0, key) }).max(by: { $0.count < $1.count }) else { return key }
        let nested = workspaceRoots.filter { $0 != pin && contains(pin, $0) && contains($0, key) }
        return nested.max { $0.count < $1.count } ?? pin
    }

    /// `true` when `key` is `scope` itself or a path below it (`/a/rep` does not contain `/a/repo1`).
    static func contains(_ scope: String, _ key: String) -> Bool {
        if key == scope { return true }
        let prefix = scope.hasSuffix("/") ? scope : scope + "/"
        return key.hasPrefix(prefix)
    }
}
