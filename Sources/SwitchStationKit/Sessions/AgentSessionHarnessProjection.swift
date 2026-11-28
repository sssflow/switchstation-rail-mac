import Foundation

/// Optional Harness projection: reads `<sessionsDir>/<provider_session_id>.json` (base.schema.session-record)
/// keyed by the provider id. No Harness, no record, or an unreadable record → nil; the registry never
/// depends on it (Project Setup without Harness, RMT-001).
public enum HarnessProjectionReader {
    public static func read(sessionsDir: URL, providerSessionID: String) -> HarnessProjection? {
        guard providerSessionID.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else { return nil }
        let file = sessionsDir.appendingPathComponent("\(providerSessionID).json")
        guard let data = try? Data(contentsOf: file),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["session_id"] as? String == providerSessionID else { return nil }
        return HarnessProjection(lane: obj["lane"] as? String, user: obj["user"] as? String,
                                 ended: ((obj["ended"] as? String)?.isEmpty == false))
    }

    /// The project's Harness sessions folder from `.harness/harness.json`: `sessions_dir` (relative, no `..`), or
    /// `.sessions` when the key is absent - the same default as `session.py`. nil = no Harness (Project Setup only):
    /// every Harness capability stays off. An unsafe `sessions_dir` also counts as none.
    public static func sessionsDir(projectRoot: URL) -> URL? {
        let config = projectRoot.appendingPathComponent(".harness/harness.json")
        guard let data = try? Data(contentsOf: config),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let rel = obj["sessions_dir"] == nil ? ".sessions" : (obj["sessions_dir"] as? String ?? "")
        guard !rel.isEmpty, !rel.hasPrefix("/"), !rel.split(separator: "/").contains("..") else { return nil }
        return projectRoot.appendingPathComponent(rel, isDirectory: true)
    }

    /// Lineage-aware: the current provider id first, then earlier ones (Harness keys by provider id).
    public static func read(sessionsDir: URL, record: AgentSessionRecord) -> HarnessProjection? {
        let ids = [record.providerSessionID].compactMap { $0 } + record.previousProviderSessionIDs.reversed()
        for id in ids { if let p = read(sessionsDir: sessionsDir, providerSessionID: id) { return p } }
        return nil
    }
}
