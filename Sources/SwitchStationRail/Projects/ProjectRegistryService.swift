import Combine
import Foundation
import SwitchStationCore
import SwitchStationKit

/// Core owns the Project Registry (`projects.json`, ADR-019 §4); Rail pins are its projects (U06 R-IPC-1).
/// At launch the registry's order wins (pins imported once on first run); afterwards every pin change is
/// written back. A registry from a newer build is left untouched and pins keep working from preferences.
@MainActor
final class ProjectRegistryService {
    private let store: ProjectRegistryStore
    private let settings: ProjectSettings
    private var registry: ProjectRegistry
    private let writable: Bool
    private var pinObserver: AnyCancellable?
    private var iconObserver: AnyCancellable?
    /// A registered project changed or left (ADR-021) - Sidepulse Terminal is told so its windows follow.
    var onUpdate: (SwitchStationProject) -> Void = { _ in }
    var onRemove: (UUID) -> Void = { _ in }

    init(settings: ProjectSettings, store: ProjectRegistryStore = ProjectRegistryStore()) {
        self.settings = settings
        self.store = store
        do {
            registry = try store.load()
            writable = true
        } catch {
            registry = ProjectRegistry()
            writable = false
            AppLog.write("project registry read-only: \(AppLog.describe(error))")
        }
        if registry.pinsImported {
            settings.replacePinned(registry.projects.map(\.rootPath))
        } else {
            sync(settings.pinnedProjects)
        }
        mergeIcons()
        publishNames()
        pinObserver = settings.$pinnedProjects.dropFirst().removeDuplicates()
            .sink { [weak self] keys in self?.sync(keys) }
        // ADR-021 Am. 1: an icon picked on the Rail is the project's icon in Terminal too.
        iconObserver = settings.$iconOverrides.dropFirst().removeDuplicates()
            .sink { [weak self] overrides in self?.iconsChanged(overrides) }
    }

    var projects: [SwitchStationProject] { registry.projects }

    /// The Rail shows registry names (renamed in Project Settings).
    private func publishNames() {
        settings.setProjectNames(Dictionary(registry.projects.map { ($0.rootPath, $0.name) }, uniquingKeysWith: { a, _ in a }))
        settings.setInactiveRoots(Set(registry.projects.filter(\.inactive).map(\.rootPath)))
    }

    /// Rail "Set Inactive" (ADR-070 R-LIFE-4): the project leaves the Rail and stays in Hub, where Activate brings it
    /// back. Workspace hears the change like any other project edit.
    func setInactive(root: String) {
        guard writable, let project = registry.project(root: root), !project.inactive,
              let updated = try? registry.update(id: project.id, { $0.inactive = true }) else { return }
        save()
        onUpdate(updated)
    }

    func project(id: UUID) -> SwitchStationProject? { registry.project(id: id) }
    /// The registered project a working directory sits in (AgentSession project, ADR-054).
    func resolve(cwd: String) -> SwitchStationProject? { registry.resolve(cwd: cwd) }

    // MARK: Project Settings (ADR-021)

    /// Settings in Terminal edited a project, or registered a folder ("Add to Project Rail").
    func apply(_ edited: SwitchStationProject) {
        guard writable else { return }
        let project = registry.upsert(edited)
        if !settings.isPinned(project.rootPath) { settings.pin(project.rootPath) }  // sync keeps its identity
        if settings.iconOverrides[project.rootPath] != project.iconChoice {
            settings.setIconOverride(project.iconChoice, for: project.rootPath)
        }
        save()
        onUpdate(project)
    }

    /// "Show in Project Rail" off: unpin - folder and workspace untouched.
    func remove(id: UUID) {
        guard let project = registry.project(id: id) else { return }
        settings.unpin(project.rootPath)
    }

    /// At launch: the registry's icon wins for registered projects; an older Rail-only icon is copied in once.
    private func mergeIcons() {
        var changed = false
        for project in registry.projects {
            let rail = settings.iconOverrides[project.rootPath]
            if let choice = project.iconChoice, rail != choice {
                settings.setIconOverride(choice, for: project.rootPath)
            } else if project.iconChoice == nil, let rail {
                _ = try? registry.update(id: project.id) { $0.iconChoice = rail }
                changed = true
            }
        }
        if changed { save() }
    }

    private func iconsChanged(_ overrides: [String: ProjectIconOverride]) {
        var updated: [SwitchStationProject] = []
        for project in registry.projects where project.iconChoice != overrides[project.rootPath] {
            if let p = try? registry.update(id: project.id, { $0.iconChoice = overrides[project.rootPath] }) { updated.append(p) }
        }
        guard !updated.isEmpty else { return }
        save()
        updated.forEach(onUpdate)
    }

    func project(root: String) -> SwitchStationProject? {
        registry.project(root: root)
    }

    /// Default host for a pinned project; unpinned (unregistered) projects ask.
    func preferredHost(root: String) -> PreferredHost {
        registry.project(root: root)?.preferredHost ?? .askEveryTime
    }

    /// "Remember for this project" (U06 R-IPC-4). Only registered (pinned) projects can remember.
    func setPreferredHost(_ host: PreferredHost, root: String) {
        guard let project = registry.project(root: root) else { return }
        _ = try? registry.update(id: project.id) { $0.preferredHost = host }
        save()
    }

    private func sync(_ keys: [String]) {
        let before = registry.projects
        guard registry.syncPins(keys) else { return }
        save()
        for gone in before where !registry.projects.contains(where: { $0.id == gone.id }) { onRemove(gone.id) }
        for new in registry.projects where !before.contains(where: { $0.id == new.id }) { onUpdate(new) }
    }

    private func save() {
        publishNames()
        guard writable else { return }
        do { try store.save(registry) } catch { AppLog.write("project registry save failed: \(AppLog.describe(error))") }
    }
}
