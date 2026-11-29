import Foundation
import Testing
@testable import SwitchStationCore

/// INT-CLAUDE-01..07, INT-CODEX-01..07 on temporary home directories - the real `~/.claude` and
/// `~/.codex` are never touched.
@Suite("HookIntegration")
struct HookIntegrationTests {
    let home: URL
    let exe = "/Applications/Sidepulse.app/Contents/MacOS/SwitchStationHook"
    static let legacyExe = "/Applications/Attention Rail.app/Contents/MacOS/AttentionRailHook"

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("ar-int-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    private func manager(_ provider: ProviderID = .claude, exe: String? = nil, at seconds: TimeInterval = 0) -> HookIntegrationManager {
        HookIntegrationManager(provider: provider, home: home, hookExecutable: exe ?? self.exe,
                               now: { Fixture.t0.addingTimeInterval(seconds) })
    }

    private func write(_ text: String, _ provider: ProviderID = .claude) throws {
        let url = HookIntegrationManager.configURL(for: provider, home: home)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ provider: ProviderID = .claude) throws -> [String: Any] {
        let data = try Data(contentsOf: HookIntegrationManager.configURL(for: provider, home: home))
        return try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    private func commands(_ root: [String: Any], _ event: String) -> [String] {
        ((root["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? [])
            .flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }
            .compactMap { $0["command"] as? String }
    }

    static let thirdParty = """
    {
      "model": "opus",
      "permissions": {"allow": ["Bash(ls:*)"]},
      "hooks": {
        "Stop": [{"hooks": [{"type": "command", "command": "afplay /System/Library/Sounds/Glass.aiff"}]}],
        "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "/usr/local/bin/guard"}]}],
        "SessionStart": [{"matcher": "startup", "hooks": [{"type": "command", "command": "echo hi"}]}]
      }
    }
    """

    // MARK: status (AC-1, H1/I1)

    @Test func statusForFourFixtures() throws {
        #expect(manager().status() == .notInstalled)                       // missing file
        try write(#"{"model": "opus"}"#)
        #expect(manager().status() == .notInstalled)                       // valid, no hooks
        try manager().install()
        #expect(manager().status() == .installed)                          // our hooks
        try write("{ not json")
        #expect(manager().status() == .configInvalid)                      // broken JSON
    }

    @Test func wrongShapeIsInvalid() throws {
        try write(#"["array"]"#)
        #expect(manager().status() == .configInvalid)
        try write(#"{"hooks": {"Stop": "oops"}}"#)
        #expect(manager().status() == .configInvalid)
        try write("   \n")
        #expect(manager().status() == .notInstalled)
    }

    // MARK: install / merge / idempotency (INT-*-02/03/05)

    @Test func installMergesAndPreservesEverything() throws {
        try write(Self.thirdParty)
        try manager().install()
        let root = try read()
        #expect(root["model"] as? String == "opus")
        #expect((root["permissions"] as? [String: Any])?["allow"] as? [String] == ["Bash(ls:*)"])
        #expect(commands(root, "Stop") == ["afplay /System/Library/Sounds/Glass.aiff", manager().expectedCommand])
        #expect(commands(root, "PreToolUse") == ["/usr/local/bin/guard"])
        let start = (root["hooks"] as! [String: Any])["SessionStart"] as! [[String: Any]]
        #expect(start.first?["matcher"] as? String == "startup")
        for event in HookConfigEditor.events {
            #expect(commands(root, event).filter(HookConfigEditor.isOwned).count == 1)
        }
    }

    @Test func installTwiceIsIdempotent() throws {
        try write(Self.thirdParty)
        try manager().install()
        let first = try Data(contentsOf: manager().configURL)
        try manager(at: 5).install()
        #expect(try Data(contentsOf: manager().configURL) == first)
        #expect(manager().status() == .installed)
    }

    @Test func commandQuotesPathWithSpaces() {
        #expect(HookConfigEditor.command(executable: Self.legacyExe, provider: .claude)
                == "'/Applications/Attention Rail.app/Contents/MacOS/AttentionRailHook' --provider claude")
        #expect(manager().expectedCommand == "'/Applications/Sidepulse.app/Contents/MacOS/SwitchStationHook' --provider claude")
        #expect(HookConfigEditor.command(executable: "/a/it's/SwitchStationHook", provider: .codex)
                == #"'/a/it'\''s/SwitchStationHook' --provider codex"#)
    }

    @Test func ownershipMatchesOnlyOurHandler() {
        #expect(HookConfigEditor.isOwned("'/x/Attention Rail.app/Contents/MacOS/AttentionRailHook' --provider claude"))
        // RB-10: hooks installed by Sidepulse.app are still ours, so Repair replaces them.
        #expect(HookConfigEditor.isOwned("'/Applications/Sidepulse.app/Contents/MacOS/SidepulseHook' --provider codex"))
        #expect(HookConfigEditor.isOwned("/opt/AttentionRailHook --provider codex"))
        #expect(!HookConfigEditor.isOwned("/opt/AttentionRailHookHelper --provider codex"))
        #expect(!HookConfigEditor.isOwned("echo AttentionRailHook"))
        #expect(HookConfigEditor.isOwned("'/Applications/Sidepulse.app/Contents/MacOS/SwitchStationHook' --provider claude"))
        #expect(HookConfigEditor.isOwned("/opt/SwitchStationHook --provider codex"))
        #expect(!HookConfigEditor.isOwned("/opt/SwitchStationHookHelper --provider codex"))
        #expect(!HookConfigEditor.isOwned("echo SwitchStationHook"))
        #expect(!HookConfigEditor.isOwned("/usr/local/bin/guard --provider x"))
    }

    // MARK: needs repair (moved app, partial, duplicates)

    @Test func movedAppNeedsRepairAndRepairCleansOldPath() throws {
        try manager(exe: "/Users/me/dist/Sidepulse.app/Contents/MacOS/SwitchStationHook").install()
        #expect(manager().status() == .needsRepair)
        try manager().install()
        #expect(manager().status() == .installed)
        let all = HookConfigEditor.events.flatMap { (try? commands(read(), $0)) ?? [] }
        #expect(all.allSatisfy { !$0.contains("/Users/me/dist") })
    }

    @Test func missingEventOrDuplicateNeedsRepair() throws {
        let cmd = manager().expectedCommand
        let three = HookConfigEditor.events.dropLast().map { "\"\($0)\": [{\"hooks\": [{\"type\": \"command\", \"command\": \"\(cmd.replacingOccurrences(of: "\"", with: "\\\""))\"}]}]" }
        try write("{\"hooks\": {\(three.joined(separator: ","))}}")
        #expect(manager().status() == .needsRepair)
        try manager().install()
        var root = try read()
        var hooks = root["hooks"] as! [String: Any]
        var stop = hooks["Stop"] as! [Any]
        stop.append(["hooks": [["type": "command", "command": cmd]]])
        hooks["Stop"] = stop
        root["hooks"] = hooks
        try write(String(decoding: JSONSerialization.data(withJSONObject: root), as: UTF8.self))
        #expect(manager().status() == .needsRepair)
    }

    /// ADR-006: a v1.0.0 install (4 lifecycle events) needs repair; Repair adds PermissionRequest +
    /// PostToolUse once and keeps the old ones single.
    @Test func v1InstallWithFourEventsNeedsRepairThenGetsSix() throws {
        let cmd = manager().expectedCommand.replacingOccurrences(of: "\"", with: "\\\"")
        let v1 = ["SessionStart", "UserPromptSubmit", "Stop", "SessionEnd"]
            .map { "\"\($0)\": [{\"hooks\": [{\"type\": \"command\", \"command\": \"\(cmd)\"}]}]" }
        try write("{\"hooks\": {\(v1.joined(separator: ","))}}")
        #expect(manager().status() == .needsRepair)
        try manager().install()
        #expect(manager().status() == .installed)
        let root = try read()
        #expect(HookConfigEditor.events.count == 6)
        for event in HookConfigEditor.events {
            #expect(try commands(root, event).filter(HookConfigEditor.isOwned).count == 1)
        }
    }

    /// REL-04: an older install (old path, unquoted, duplicated, sharing a group with a third-party
    /// handler) is repaired to exactly one handler per event; third-party handlers survive.
    @Test(arguments: ProviderID.groupedHookProviders)
    func repairOverOlderTestHooksLeavesNoDuplicates(provider: ProviderID) throws {
        let old = "/tmp/old-build/AttentionRailHook --provider \(provider.rawValue)"
        let groups = HookConfigEditor.events.map { event in
            """
            "\(event)": [
              {"hooks": [{"type": "command", "command": "\(old)", "timeout": 5},
                         {"type": "command", "command": "echo keep-\(event)"}]},
              {"hooks": [{"type": "command", "command": "\(old)"}]}
            ]
            """
        }
        try write("{\"hooks\": {\(groups.joined(separator: ","))}}", provider)
        #expect(manager(provider).status() == .needsRepair)

        try manager(provider).install()
        #expect(manager(provider).status() == .installed)
        let root = try read(provider)
        for event in HookConfigEditor.events {
            let all = commands(root, event)
            #expect(all.filter(HookConfigEditor.isOwned) == [manager(provider).expectedCommand])
            #expect(all.contains("echo keep-\(event)"))
            #expect(!all.contains(old))
        }
    }

    // MARK: rebrand (BRAND-13, ADR-014)

    /// A pre-rebrand install (`Attention Rail.app/…/AttentionRailHook`) reads as Needs repair; Repair
    /// swaps it for exactly one `SwitchStationHook` per event; third-party handlers survive.
    @Test(arguments: ProviderID.groupedHookProviders)
    func legacyAttentionRailInstallIsReplacedThenRemoved(provider: ProviderID) throws {
        try write(Self.thirdParty, provider)
        try manager(provider, exe: Self.legacyExe).install()
        #expect(manager(provider).status() == .needsRepair)

        try manager(provider).install()
        #expect(manager(provider).status() == .installed)
        let root = try read(provider)
        for event in HookConfigEditor.events {
            #expect(commands(root, event).filter(HookConfigEditor.isOwned) == [manager(provider).expectedCommand])
        }
        #expect(!String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self).contains("AttentionRailHook"))
        #expect(commands(root, "Stop").contains("afplay /System/Library/Sounds/Glass.aiff"))
    }

    /// Both names side by side (old app re-added its hooks) → Uninstall removes every one of them.
    @Test func uninstallRemovesCurrentAndLegacyHandlers() throws {
        let legacy = HookConfigEditor.command(executable: Self.legacyExe, provider: .claude)
        let current = manager().expectedCommand
        let esc = { (c: String) in c.replacingOccurrences(of: "\"", with: "\\\"") }
        let groups = HookConfigEditor.events.map { event in
            "\"\(event)\": [{\"hooks\": [{\"type\": \"command\", \"command\": \"\(esc(legacy))\"}, {\"type\": \"command\", \"command\": \"\(esc(current))\"}, {\"type\": \"command\", \"command\": \"echo keep\"}]}]"
        }
        try write("{\"hooks\": {\(groups.joined(separator: ","))}}")
        #expect(manager().status() == .needsRepair)
        try manager().uninstall()
        #expect(manager().status() == .notInstalled)
        let root = try read()
        for event in HookConfigEditor.events { #expect(commands(root, event) == ["echo keep"]) }
    }

    @Test func lastBackupFallsBackToLegacyName() throws {
        let dir = manager().configURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let legacy = dir.appendingPathComponent("settings.json.attentionrail.backup.20261001-120000")
        try Data("{}".utf8).write(to: legacy)
        #expect(manager().lastBackup()?.lastPathComponent == legacy.lastPathComponent)
        try write(Self.thirdParty)
        let fresh = try #require(try manager().install())
        #expect(manager().lastBackup() == fresh)
    }

    // MARK: backup (INT-*-04, AC-2)

    @Test func backupBeforeEveryWrite() throws {
        try write(Self.thirdParty)
        let original = try Data(contentsOf: manager().configURL)
        let backup = try #require(try manager().install())
        #expect(backup.lastPathComponent.hasPrefix("settings.json.switchstation.backup."))
        #expect(try Data(contentsOf: backup) == original)
        let second = try #require(try manager().uninstall())
        #expect(second != backup)  // same second → suffixed, never overwritten
        #expect(manager().lastBackup() != nil)
    }

    @Test func noBackupWhenFileDidNotExist() throws {
        #expect(try manager(.codex).install() == nil)
        #expect(manager(.codex).status() == .installed)  // ~/.codex created
    }

    // MARK: invalid / write failure (AC-3, AC-4)

    @Test func invalidConfigIsNeverWritten() throws {
        try write("{ broken", .codex)
        let before = try Data(contentsOf: manager(.codex).configURL)
        #expect(throws: IntegrationError.configInvalid(path: manager(.codex).configURL.path)) { try manager(.codex).install() }
        #expect(throws: IntegrationError.self) { try manager(.codex).uninstall() }
        #expect(try Data(contentsOf: manager(.codex).configURL) == before)
        #expect(manager(.codex).lastBackup() == nil)
    }

    @Test func readOnlyDirectoryFailsWithoutChanges() throws {
        try write(Self.thirdParty)
        let dir = manager().configURL.deletingLastPathComponent()
        let before = try Data(contentsOf: manager().configURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        do {
            try manager().install()
            Issue.record("expected a write failure")
        } catch {
            guard case .writeFailed(_, let reason) = error else { Issue.record("wrong error \(error)"); return }
            #expect(reason == "Permission denied.")
        }
        #expect(try Data(contentsOf: manager().configURL) == before)
    }

    // MARK: uninstall (INT-*-06, AC-5)

    @Test func uninstallRemovesOnlyOurs() throws {
        try write(Self.thirdParty)
        try manager().install()
        try manager().uninstall()
        let root = try read()
        #expect(commands(root, "Stop") == ["afplay /System/Library/Sounds/Glass.aiff"])
        #expect(commands(root, "SessionStart") == ["echo hi"])
        #expect(commands(root, "UserPromptSubmit").isEmpty)
        #expect((root["hooks"] as? [String: Any])?["UserPromptSubmit"] == nil)
        #expect(root["model"] as? String == "opus")
        #expect(manager().status() == .notInstalled)
    }

    @Test func uninstallOfOnlyOurHooksDropsEmptyHooksObject() throws {
        try write(#"{"model": "opus"}"#)
        try manager().install()
        try manager().uninstall()
        let root = try read()
        #expect(root["hooks"] == nil)
        #expect(root["model"] as? String == "opus")
    }

    @Test func uninstallWhenNotInstalledWritesNothing() throws {
        try write(Self.thirdParty)
        #expect(try manager().uninstall() == nil)
        #expect(manager().lastBackup() == nil)
    }

    // MARK: symlinked config, permissions (Batch 125 security review)

    @Test func symlinkedConfigIsEditedInPlaceAndBackupHoldsTheContent() throws {
        let fm = FileManager.default
        let dotfiles = home.appendingPathComponent("dotfiles", isDirectory: true)
        try fm.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let real = dotfiles.appendingPathComponent("claude-settings.json")
        try Self.thirdParty.write(to: real, atomically: true, encoding: .utf8)
        let link = HookIntegrationManager.configURL(for: .claude, home: home)
        try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: real)

        let backup = try #require(try manager().install())
        // The link is still a link to the same file, and that file now has our hooks.
        #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == real.path)
        #expect(manager().status() == .installed)
        let edited = try JSONSerialization.jsonObject(with: Data(contentsOf: real)) as! [String: Any]
        #expect(commands(edited, "UserPromptSubmit").count == 1)
        // The backup is a regular file with the original text, not a link that now shows the edited file.
        let attrs = try fm.attributesOfItem(atPath: backup.path)
        #expect(attrs[.type] as? FileAttributeType == .typeRegular)
        #expect(try String(contentsOf: backup, encoding: .utf8) == Self.thirdParty)
    }

    @Test func installKeepsTheConfigPermissions() throws {
        try write(Self.thirdParty)
        let url = HookIntegrationManager.configURL(for: .claude, home: home)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try manager().install()
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }
}
