import Foundation
import Testing
@testable import SwitchStationKit

/// Fake file system: `existing` paths exist, `links` maps a symlink path to its target.
private func fakePaths(existing: Set<String> = [], links: [String: String] = [:]) -> ProjectPath {
    ProjectPath(exists: { existing.contains($0) },
                realpath: { path in
                    for (link, target) in links where ProjectPath.contains(root: link, path: path) {
                        return target + path.dropFirst(link.count)
                    }
                    return path
                })
}

@Suite("Project registry (T-PRJ-01..04)")
struct ProjectRegistryTests {
    let paths = fakePaths(existing: ["/w/app/.git", "/w/app/wt/.git", "/w/site/.git"],
                          links: ["/link": "/w/app"])

    // MARK: T-PRJ-02 add / remove / identity

    @Test func addRegistersExistingFolderOnce() throws {
        var registry = ProjectRegistry()
        let app = try registry.add(root: "/w/app/", paths: paths)
        #expect(app.name == "app")
        #expect(app.rootPath == "/w/app")
        #expect(app.preferredHost == .askEveryTime)
        #expect(throws: ProjectRegistryError.alreadyRegistered(app.id)) {
            try registry.add(root: "/link", paths: paths)
        }
        #expect(throws: ProjectRegistryError.invalidRoot("rel/path")) { try registry.add(root: "rel/path", paths: paths) }
        #expect(registry.projects.count == 1)
    }

    @Test func createMakesFolderButRefusesExistingOne() throws {
        var registry = ProjectRegistry()
        var made: [String] = []
        let new = try registry.create(root: "/w/new/", name: "  New  ", paths: paths) { made.append($0) }
        #expect(made == ["/w/new"])
        #expect(new.name == "New")
        let existing = fakePaths(existing: ["/w/app"])
        #expect(throws: ProjectRegistryError.folderExists("/w/app")) {
            try registry.create(root: "/w/app", paths: existing) { made.append($0) }
        }
        #expect(made.count == 1)
    }

    @Test func removeOnlyForgetsTheProject() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spk-rm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("keep".utf8).write(to: dir.appendingPathComponent("file.txt"))

        var registry = ProjectRegistry()
        let project = try registry.add(root: dir.path)
        #expect(registry.remove(id: project.id) == project)
        #expect(registry.projects.isEmpty)
        #expect(registry.remove(id: project.id) == nil)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("file.txt").path))
    }

    @Test func updateEditsIdentityButKeepsIDAndRoot() throws {
        var registry = ProjectRegistry()
        let app = try registry.add(root: "/w/app", paths: paths)
        let updated = try registry.update(id: app.id) {
            $0.name = "Sidepulse App"
            $0.icon = "  "
            $0.accent = "#4F7CFF"
            $0.priority = .p1
            $0.preferredHost = .workspace
            $0.rootPath = "/elsewhere"
        }
        #expect(updated.id == app.id)
        #expect(updated.rootPath == "/w/app")
        #expect(updated.name == "Sidepulse App")
        #expect(updated.icon == nil)
        #expect(updated.priority == .p1)
        #expect(updated.preferredHost == .workspace)
        let blank = try registry.update(id: app.id) { $0.name = " " }
        #expect(blank.name == "Sidepulse App")
        let missing = UUID()
        #expect(throws: ProjectRegistryError.notFound(missing)) { try registry.update(id: missing) { _ in } }
    }

    @Test func moveUsesAnchor() throws {
        var registry = ProjectRegistry()
        let a = try registry.add(root: "/w/a", paths: paths)
        let b = try registry.add(root: "/w/b", paths: paths)
        let c = try registry.add(root: "/w/c", paths: paths)
        registry.move(id: c.id, before: a.id)
        #expect(registry.projects.map(\.id) == [c.id, a.id, b.id])
        registry.move(id: c.id, before: nil)
        #expect(registry.projects.map(\.id) == [a.id, b.id, c.id])
        registry.move(id: a.id, before: a.id)
        #expect(registry.projects.map(\.id) == [a.id, b.id, c.id])
    }

    // MARK: T-PRJ-02 resolve

    @Test func resolvePicksDeepestRegisteredRoot() throws {
        var registry = ProjectRegistry()
        let app = try registry.add(root: "/w/app", paths: paths)
        let worktree = try registry.add(root: "/w/app/wt", paths: paths)
        #expect(registry.resolve(cwd: "/w/app/src/ui", paths: paths) == app)
        #expect(registry.resolve(cwd: "/w/app/wt/src", paths: paths) == worktree)
        #expect(registry.resolve(cwd: "/link/src", paths: paths) == app)
        #expect(registry.resolve(cwd: "/w/apple", paths: paths) == nil)
        #expect(registry.resolve(cwd: "/w/site", paths: paths) == nil)
        #expect(registry.resolve(cwd: "relative", paths: paths) == nil)
    }

    @Test func suggestedRootIsGitRootElseCwd() {
        #expect(ProjectRegistry.suggestedRoot(forCwd: "/w/site/docs/", paths: paths) == "/w/site")
        #expect(ProjectRegistry.suggestedRoot(forCwd: "/w/app/wt/a", paths: paths) == "/w/app/wt")
        #expect(ProjectRegistry.suggestedRoot(forCwd: "/tmp/scratch", paths: paths) == "/tmp/scratch")
    }

    // MARK: ADR-019 §4 pin migration

    @Test func importPinsOnceKeepingOrderAndClashNames() throws {
        var registry = ProjectRegistry()
        let site = try registry.add(root: "/w/site", paths: paths)
        let added = registry.importPins(["/a/app", "/w/site", "/b/app", "relative", "/a/app"])
        #expect(added.map(\.rootPath) == ["/a/app", "/b/app"])
        #expect(added.map(\.name) == ["app (a)", "app (b)"])
        #expect(registry.projects.first == site)
        #expect(registry.pinsImported)

        registry.remove(id: added[0].id)
        #expect(registry.importPins(["/a/app"]).isEmpty)
        #expect(registry.project(root: "/a/app") == nil)
    }

    // MARK: U06 R-IPC-1 pins = registry

    @Test func syncPinsMirrorsRailOrderAndKeepsIdentity() throws {
        var registry = ProjectRegistry()
        let site = try registry.add(root: "/w/site", preferredHost: .workspace, paths: paths)
        _ = try registry.add(root: "/w/old", paths: paths)

        let first = registry.syncPins(["/a/app", "/w/site", "relative", "/a/app"])
        #expect(first)
        #expect(registry.projects.map(\.rootPath) == ["/a/app", "/w/site"])
        #expect(registry.projects[1] == site)
        #expect(registry.pinsImported)
        let same = registry.syncPins(["/a/app", "/w/site"])
        #expect(!same)

        let reordered = registry.syncPins(["/w/site", "/a/app"])
        #expect(reordered)
        #expect(registry.projects.map(\.rootPath) == ["/w/site", "/a/app"])
        let imported = registry.importPins(["/x/new"])
        #expect(imported.isEmpty)
    }

    // MARK: T-PRJ-01 / T-PRJ-04 model

    @Test func byPrioritySortsP1FirstThenUserOrder() throws {
        var registry = ProjectRegistry()
        let a = try registry.add(root: "/w/a", paths: paths)
        let b = try registry.add(root: "/w/b", paths: paths)
        let c = try registry.add(root: "/w/c", paths: paths)
        let d = try registry.add(root: "/w/d", paths: paths)
        try registry.update(id: c.id) { $0.priority = .p1 }
        try registry.update(id: b.id) { $0.priority = .p3 }
        try registry.update(id: d.id) { $0.priority = .p1 }
        #expect(registry.byPriority.map(\.id) == [c.id, d.id, b.id, a.id])
    }

    @Test func projectDecodesToleratingUnknownHostAndPriority() throws {
        let id = UUID()
        let json = #"{"id":"\#(id.uuidString)","name":"app","rootPath":"/w/app","preferredHost":"zed","priority":9}"#
        let project = try JSONDecoder().decode(SwitchStationProject.self, from: Data(json.utf8))
        #expect(project.preferredHost == .askEveryTime)
        #expect(project.priority == nil)
        #expect(project.harnessProfileID == nil)
        let round = try JSONDecoder().decode(SwitchStationProject.self, from: JSONEncoder().encode(project))
        #expect(round == project)
    }

    @Test func preferredHostSemantics() {
        #expect(PreferredHost.askEveryTime.asksOnOpen)
        #expect(!PreferredHost.workspace.isExternal)
        #expect(PreferredHost.allCases.filter(\.isExternal) == [.cursor, .vscode, .antigravity, .other])
        #expect(PreferredHost.vscode.displayName == "VS Code")
    }

    @Test func monogramMatchesRail() {
        #expect(ProjectMonogram.letters(for: "sde-studio") == "SS")
        #expect(ProjectMonogram.letters(for: "TradingWebsite") == "TW")
        #expect(ProjectMonogram.letters(for: "poker") == "PO")
        #expect(ProjectMonogram.letters(for: "app (BIC)") == "AB")
        #expect((1...8).contains(ProjectMonogram.colorIndex(for: "/w/app")))
        #expect(ProjectMonogram.colorIndex(for: "/w/app") == ProjectMonogram.colorIndex(for: "/w/app"))
    }

    // MARK: T-PRJ-03 runtime

    @Test func runtimeAggregatesSessionsAndWorkspaces() throws {
        var registry = ProjectRegistry()
        let app = try registry.add(root: "/w/app", paths: paths)
        let site = try registry.add(root: "/w/site", paths: paths)
        let idleProject = try registry.add(root: "/w/idle", paths: paths)
        let quiet = try registry.add(root: "/w/quiet", paths: paths)

        let workspace = WorkspaceSnapshot(projectID: app.id, workspaceID: UUID(), rootPath: "/w/app",
                                          terminals: [TerminalSnapshot(id: UUID(), name: "Shell", state: .running)])
        let empty = WorkspaceSnapshot(projectID: idleProject.id, workspaceID: UUID(), rootPath: "/w/idle", terminals: [])
        let stray = WorkspaceSnapshot(projectID: UUID(), workspaceID: UUID(), rootPath: "/x", terminals: [])
        let states = ProjectRuntime.states(
            registry: registry,
            sessions: [.init(cwd: "/w/site/docs", state: .working),
                       .init(cwd: "/w/site", state: .needsAttention),
                       .init(cwd: "/w/app/src", state: .idle),
                       .init(cwd: "/elsewhere", state: .needsAttention),
                       .init(cwd: nil, state: .needsAttention)],
            workspaces: [workspace, empty, stray], paths: paths)
        #expect(states == [app.id: .working, site.id: .needsAttention, idleProject.id: .idle, quiet.id: .notRunning])
    }

    // MARK: Store (technical.md TT6)

    private func tempStore() -> (ProjectRegistryStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("spk-store-\(UUID().uuidString)")
        return (ProjectRegistryStore(url: dir.appendingPathComponent("projects.json")), dir)
    }

    @Test func storeRoundTripsAndStartsEmpty() throws {
        let (store, dir) = tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try store.load() == ProjectRegistry())

        var registry = ProjectRegistry()
        try registry.add(root: "/w/app", preferredHost: .cursor, paths: paths)
        registry.importPins(["/w/site"])
        try store.save(registry)
        #expect(try store.load() == registry)
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func storeMovesCorruptFileAside() throws {
        let (store, dir) = tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{garbage".utf8).write(to: store.url)
        #expect(try store.load(now: Date(timeIntervalSince1970: 42)) == ProjectRegistry())
        #expect(!FileManager.default.fileExists(atPath: store.url.path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("projects.corrupt-42.json").path))
    }

    @Test func storeLeavesNewerFileUntouched() throws {
        let (store, dir) = tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let newer = Data(#"{"version":2,"registry":{"projects":[],"pinsImported":true}}"#.utf8)
        try newer.write(to: store.url)
        #expect(throws: ProjectRegistryStoreError.newerVersion(2)) { try store.load() }
        #expect(try Data(contentsOf: store.url) == newer)
    }
}

@Suite("Project Settings write path (ADR-021)")
struct ProjectSettingsRegistryTests {
    @Test func upsertKeepsWindowIdAndEdits() throws {
        var registry = ProjectRegistry()
        let tempID = UUID()
        let folder = SwitchStationProject(id: tempID, name: "demo", rootPath: "/p/demo", preferredHost: .workspace)
        let added = registry.upsert(folder)
        #expect(added.id == tempID)
        var edited = added
        edited.name = "Demo App"
        edited.iconChoice = .emoji("🚀", background: .palette(3))
        edited.monitorAgents = false
        edited.preferredHost = .cursor
        let updated = registry.upsert(edited)
        #expect(registry.projects.count == 1)
        #expect(updated.name == "Demo App" && updated.iconChoice == .emoji("🚀", background: .palette(3)))
        #expect(!updated.monitorAgents && updated.preferredHost == .cursor)
        // Same root under another id (a window opened before the folder was pinned) edits the existing one.
        let other = registry.upsert(SwitchStationProject(id: UUID(), name: "Again", rootPath: "/p/demo"))
        #expect(other.id == tempID && registry.projects.count == 1)
        // update(id:) keeps the fields it does not touch (iconChoice, monitorAgents).
        _ = try registry.update(id: tempID) { $0.iconChoice = .text("DA"); $0.monitorAgents = false }
        let renamed = try registry.update(id: tempID) { $0.name = "X" }
        #expect(renamed.iconChoice == .text("DA") && !renamed.monitorAgents)
    }

    @Test func olderFilesDecodeWithDefaults() throws {
        let json = #"{"id":"\#(UUID().uuidString)","name":"a","rootPath":"/a","preferredHost":"cursor"}"#
        let p = try JSONDecoder().decode(SwitchStationProject.self, from: Data(json.utf8))
        #expect(p.monitorAgents && p.iconChoice == nil)
        let round = try JSONDecoder().decode(SwitchStationProject.self, from: JSONEncoder().encode(
            SwitchStationProject(name: "b", rootPath: "/b", iconChoice: .symbol("terminal"), monitorAgents: false)))
        #expect(round.iconChoice == .symbol("terminal") && !round.monitorAgents)
    }
}
