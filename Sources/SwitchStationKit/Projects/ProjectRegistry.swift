import Foundation

public enum ProjectRegistryError: Error, Equatable, Sendable {
    /// Root is not an absolute path.
    case invalidRoot(String)
    /// Another project already owns this root.
    case alreadyRegistered(UUID)
    /// `create` refuses to adopt a folder that is already there - use `add` for existing folders.
    case folderExists(String)
    case notFound(UUID)
}

/// The list of projects Sidepulse knows about (T-PRJ-02, `product.md` T8). Pure value: the store persists it,
/// Core owns it (Terminal reads it). Removing a project never touches its files.
public struct ProjectRegistry: Codable, Equatable, Sendable {
    /// User order. Projects mode may re-sort by priority (`byPriority`).
    public private(set) var projects: [SwitchStationProject]
    /// Pins from Sidepulse for Mac were imported once (ADR-019 §4). Never imported again, so a project
    /// the user removed does not come back.
    public private(set) var pinsImported: Bool

    public init(projects: [SwitchStationProject] = [], pinsImported: Bool = false) {
        self.projects = projects
        self.pinsImported = pinsImported
    }

    public func project(id: UUID) -> SwitchStationProject? {
        projects.first { $0.id == id }
    }

    public func project(root: String) -> SwitchStationProject? {
        projects.first { $0.rootPath == root }
    }

    // MARK: Add / create / remove

    /// Registers an existing folder. `name` defaults to the folder name.
    @discardableResult
    public mutating func add(root: String, name: String? = nil, preferredHost: PreferredHost = .askEveryTime,
                             paths: ProjectPath = ProjectPath()) throws(ProjectRegistryError) -> SwitchStationProject {
        guard let real = paths.normalized(root) else { throw .invalidRoot(root) }
        if let existing = project(root: real) { throw .alreadyRegistered(existing.id) }
        let project = SwitchStationProject(name: Self.cleanName(name) ?? ProjectPath.basename(real), rootPath: real,
                                       preferredHost: preferredHost)
        projects.append(project)
        return project
    }

    /// New project, minimal V1 path (`product.md` T8): makes the folder, then registers it.
    @discardableResult
    public mutating func create(root: String, name: String? = nil, preferredHost: PreferredHost = .askEveryTime,
                                paths: ProjectPath = ProjectPath(),
                                makeDirectory: (String) throws -> Void = Self.makeDirectory) throws -> SwitchStationProject {
        guard root.hasPrefix("/") else { throw ProjectRegistryError.invalidRoot(root) }
        let standardized = (root as NSString).standardizingPath
        if paths.exists(standardized) { throw ProjectRegistryError.folderExists(standardized) }
        try makeDirectory(standardized)
        return try add(root: standardized, name: name, preferredHost: preferredHost, paths: paths)
    }

    /// Removes the project from Sidepulse only. Files on disk are never touched.
    @discardableResult
    public mutating func remove(id: UUID) -> SwitchStationProject? {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return nil }
        return projects.remove(at: index)
    }

    // MARK: Identity

    /// Edits identity (name, icon, accent, priority, host, profile refs). `id` and `rootPath` stay fixed:
    /// a different root is a different project.
    @discardableResult
    public mutating func update(id: UUID, _ change: (inout SwitchStationProject) -> Void) throws(ProjectRegistryError) -> SwitchStationProject {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { throw .notFound(id) }
        var edited = projects[index]
        change(&edited)
        var project = SwitchStationProject(id: id, name: Self.cleanName(edited.name) ?? projects[index].name,
                                           rootPath: projects[index].rootPath, icon: Self.cleanName(edited.icon),
                                           accent: edited.accent, priority: edited.priority,
                                           preferredHost: edited.preferredHost,
                                           workspaceProfileID: edited.workspaceProfileID,
                                           harnessProfileID: edited.harnessProfileID,
                                           iconChoice: edited.iconChoice, monitorAgents: edited.monitorAgents)
        // Not in the initializer: rebuilding dropped them, so Activate / Set Inactive never stuck (smoke 2026-11-26).
        project.inactive = edited.inactive
        project.activatedAt = edited.activatedAt
        projects[index] = project
        return project
    }

    /// Project Settings (ADR-021 §1–2): a known project (by id, else by root) takes the edited identity; an
    /// unknown one is added at the end with the id its window already uses, so the window and the Rail agree.
    @discardableResult
    public mutating func upsert(_ edited: SwitchStationProject) -> SwitchStationProject {
        let id = projects.first(where: { $0.id == edited.id })?.id ?? projects.first(where: { $0.rootPath == edited.rootPath })?.id
        if let id, let updated = try? update(id: id, { p in
            p.name = edited.name
            p.icon = edited.icon
            p.accent = edited.accent
            p.preferredHost = edited.preferredHost
            p.harnessProfileID = edited.harnessProfileID
            p.iconChoice = edited.iconChoice
            p.monitorAgents = edited.monitorAgents
            // Active / Inactive (Batch 58 Activate, ADR-070 Set Inactive) travel with the edit too; they were dropped
            // here, so neither change stuck (smoke 2026-11-26).
            p.inactive = edited.inactive
            p.activatedAt = edited.activatedAt
        }) { return updated }
        var added = SwitchStationProject(id: edited.id, name: Self.cleanName(edited.name) ?? ProjectPath.basename(edited.rootPath),
                                         rootPath: edited.rootPath, preferredHost: edited.preferredHost,
                                         harnessProfileID: edited.harnessProfileID, iconChoice: edited.iconChoice,
                                         monitorAgents: edited.monitorAgents)
        added.inactive = edited.inactive
        added.activatedAt = edited.activatedAt
        projects.append(added)
        return added
    }

    /// Reorders by anchor, like the Rail dock (`PinnedOrder.pin(_:before:)`): `nil` → end.
    public mutating func move(id: UUID, before anchor: UUID?) {
        guard let index = projects.firstIndex(where: { $0.id == id }), anchor != id else { return }
        let project = projects.remove(at: index)
        let target = anchor.flatMap { a in projects.firstIndex { $0.id == a } } ?? projects.endIndex
        projects.insert(project, at: target)
    }

    // MARK: Resolve

    /// Project owning `cwd`: the deepest registered root containing it (`product.md` T8 - registered root
    /// first). `nil` → not registered; callers fall back to cwd / git root grouping (`suggestedRoot`).
    public func resolve(cwd: String, paths: ProjectPath = ProjectPath()) -> SwitchStationProject? {
        guard let real = paths.normalized(cwd) else { return nil }
        return projects
            .filter { ProjectPath.contains(root: $0.rootPath, path: real) }
            .max { $0.rootPath.count < $1.rootPath.count }
    }

    /// Root to offer for "Add to Sidepulse" from a cwd: its git root, else the cwd itself.
    public static func suggestedRoot(forCwd cwd: String, paths: ProjectPath = ProjectPath()) -> String? {
        paths.gitRoot(for: cwd) ?? paths.normalized(cwd)
    }

    // MARK: Projects mode order

    /// Priority first (P1 → P3), then projects without priority; user order inside each group.
    public var byPriority: [SwitchStationProject] {
        projects.enumerated()
            .sorted { a, b in
                let pa = a.element.priority?.rawValue ?? Int.max, pb = b.element.priority?.rawValue ?? Int.max
                return pa != pb ? pa < pb : a.offset < b.offset
            }
            .map(\.element)
    }

    // MARK: Migration (ADR-019 §4)

    /// One-way import of Sidepulse for Mac pins (project keys = git-root realpaths, user order). Runs once;
    /// keys already registered are skipped. Names follow the Rail rule: basename, "base (parent)" on clashes.
    @discardableResult
    public mutating func importPins(_ keys: [String]) -> [SwitchStationProject] {
        guard !pinsImported else { return [] }
        pinsImported = true
        var seen = Set(projects.map(\.rootPath))
        let fresh = keys.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
        let names = Self.displayNames(for: projects.map(\.rootPath) + fresh)
        let added = fresh.map { SwitchStationProject(name: names[$0] ?? ProjectPath.basename($0), rootPath: $0) }
        projects += added
        return added
    }

    /// Rail pins are the registry (U06 R-IPC-1): makes the registered roots exactly `keys`, in that order.
    /// Unknown keys are added like `importPins` (name by the Rail rule); projects whose root is no longer
    /// pinned are removed (files untouched); kept projects keep their identity. Returns whether anything changed.
    @discardableResult
    public mutating func syncPins(_ keys: [String]) -> Bool {
        var seen = Set<String>()
        let wanted = keys.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
        let byRoot = Dictionary(projects.map { ($0.rootPath, $0) }, uniquingKeysWith: { a, _ in a })
        let names = Self.displayNames(for: wanted)
        let synced = wanted.map { byRoot[$0] ?? SwitchStationProject(name: names[$0] ?? ProjectPath.basename($0), rootPath: $0) }
        let changed = synced != projects || !pinsImported
        projects = synced
        pinsImported = true
        return changed
    }

    /// Same rule as Sidepulse for Mac `ProjectIdentity.displayNames` (PRJ-10).
    static func displayNames(for roots: [String]) -> [String: String] {
        let byBase = Dictionary(grouping: Set(roots)) { ProjectPath.basename($0) }
        var names: [String: String] = [:]
        for (base, group) in byBase {
            for root in group {
                let parent = ProjectPath.basename((root as NSString).deletingLastPathComponent)
                names[root] = group.count == 1 || parent == "/" ? base : "\(base) (\(parent))"
            }
        }
        return names
    }

    static func cleanName(_ name: String?) -> String? {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func makeDirectory(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
}
