import Foundation

/// Free keeps a few projects active (Batch 58, ADR-026 §6, `.pen` 55b `Sy9sB` / `Kez7f`). A known project is never
/// deleted for a limit: over the cap it is "inactive" - listed, searchable, readable - and the user activates it by
/// setting another one inactive. Order: projects the user set inactive go last; then the most recent of
/// "activated at" and last use. The first `cap` are active.
public enum ActiveProjects {
    public static func resolve(_ projects: [SwitchStationProject], cap: Int?, lastUsed: (UUID) -> Date?) -> Set<UUID> {
        guard let cap else { return Set(projects.map(\.id)) }
        let ranked = projects.sorted { a, b in
            if a.inactive != b.inactive { return !a.inactive }
            let ra = recency(a, lastUsed), rb = recency(b, lastUsed)
            return ra != rb ? ra > rb : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return Set(ranked.prefix(max(0, cap)).map(\.id))
    }

    /// The active projects, most recent first (the choices of "Set … inactive").
    public static func activeList(_ projects: [SwitchStationProject], cap: Int?, lastUsed: (UUID) -> Date?) -> [SwitchStationProject] {
        let active = resolve(projects, cap: cap, lastUsed: lastUsed)
        return projects.filter { active.contains($0.id) }.sorted { recency($0, lastUsed) > recency($1, lastUsed) }
    }

    /// "Activate X" choosing Y to set inactive: the changed projects to save (Y may be nil while under the cap).
    public static func activate(_ project: SwitchStationProject, settingInactive other: SwitchStationProject?,
                                now: Date) -> [SwitchStationProject] {
        var on = project
        on.inactive = false
        on.activatedAt = now
        guard var off = other, off.id != project.id else { return [on] }
        off.inactive = true
        return [on, off]
    }

    static func recency(_ p: SwitchStationProject, _ lastUsed: (UUID) -> Date?) -> Date {
        max(p.activatedAt ?? .distantPast, lastUsed(p.id) ?? .distantPast)
    }
}
