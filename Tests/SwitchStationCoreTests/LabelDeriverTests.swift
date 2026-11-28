import Foundation
import Testing
@testable import SwitchStationCore

/// SES-04 - label derivation order.
@Suite("LabelDeriver")
struct LabelDeriverTests {
    @Test func gitRootBasenameWins() {
        let d = LabelDeriver(exists: { $0 == "/Users/me/code/sde-studio/.git" })
        #expect(d.label(provider: .claude, cwd: "/Users/me/code/sde-studio/packages/web", windowTitle: "x") == "sde-studio")
    }

    @Test func cwdBasenameWithoutGit() {
        #expect(Fixture.noGit.label(provider: .claude, cwd: "/tmp/demo-project", windowTitle: "x") == "demo-project")
    }

    @Test func windowTitleWhenNoCwd() {
        #expect(Fixture.noGit.label(provider: .codex, cwd: nil, windowTitle: "  main.swift — app  ") == "main.swift — app")
    }

    @Test func providerFallback() {
        #expect(Fixture.noGit.label(provider: .claude, cwd: nil, windowTitle: nil) == "Claude Session")
        #expect(Fixture.noGit.label(provider: .codex, cwd: "/", windowTitle: "") == "Codex Session")
    }

    @Test func trailingSlashAndRelativeCwd() {
        #expect(Fixture.noGit.label(provider: .claude, cwd: "/a/b/proj/", windowTitle: nil) == "proj")
        #expect(Fixture.noGit.gitRoot(for: "relative/path") == nil)
    }

    @Test func realFilesystemGitRoot() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ar-label-\(UUID().uuidString)")
        let nested = base.appendingPathComponent("repo-name/src/deep")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("repo-name/.git"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(LabelDeriver().label(provider: .claude, cwd: nested.path, windowTitle: nil) == "repo-name")
    }
}
