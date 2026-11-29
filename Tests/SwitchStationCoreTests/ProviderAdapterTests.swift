import Foundation
import Testing
import SwitchStationKit
@testable import SwitchStationCore

/// A provider that is neither Claude nor Codex, with its own hook names, session key and config file. It lives
/// only in this test target: shared code (normalizer, packet, reducer, feed, hook config, host rules) must take
/// it without a change - the provider #3 gate (T.AF.1, ADR-077).
private struct AcmeAdapter: ProviderAdapter {
    let id = ProviderID(known: "acme")
    let displayName = "Acme"
    let integrationName = "Acme Agent"
    let capabilities = ProviderCapabilities(hooksShareDaemon: false, agentProcessNames: ["acme"])
    let profile = CapabilityProfile.reliable(except: [.waitingForYou: (.unavailable, "Acme has no permission hook.")])
    let hookConfig = HookConfigSpec(relativePath: ".acme/agent.json",
                                    events: ["Begin", "BeforeAgent", "AfterAgent", "ToolPermission", "AfterTool", "End"])
    let hookEvents: [String: AgentEventType] = [
        "Begin": .sessionStart, "BeforeAgent": .promptSubmitted, "AfterAgent": .stop,
        "ToolPermission": .inputRequested, "AfterTool": .toolCompleted, "End": .sessionEnd,
    ]
    let sessionIDKey = "conversation_id"
}

/// Gemini CLI adapter, registered here only (Batch 133: listed in the Rail after the real-CLI spike).
private let gemini: ProviderID = {
    ProviderRegistry.registerForTesting(GeminiAdapter())
    return ProviderID(rawValue: "gemini")!
}()

private let acme: ProviderID = {
    ProviderRegistry.registerForTesting(AcmeAdapter())
    return ProviderID(rawValue: "acme")!
}()

private func payload(_ event: String, provider: ProviderID, sid: String = "s-1", tool: String? = "Bash") -> Data {
    var object: [String: Any] = [provider.adapter.sessionIDKey: sid, "cwd": "/tmp/acme-project", provider.adapter.eventNameKey: event,
                                 "prompt": "PROMPT-MUST-NOT-LEAK", "tool_input": ["command": "FAKE-COMMAND-MUST-NOT-LEAK"]]
    if let tool { object["tool_name"] = tool }
    return try! JSONSerialization.data(withJSONObject: object)
}

/// Provider hook name for a normalized type (each adapter maps one name per type).
private func hookName(_ type: AgentEventType, _ provider: ProviderID) -> String {
    provider.adapter.hookEvents.first { $0.value == type }!.key
}

private func temporaryHome() throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("ar-adapter-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home
}

@Suite("ProviderAdapter")
struct ProviderAdapterTests {
    static let all: [ProviderID] = ProviderID.allCases + [acme, gemini]

    // MARK: Contract for every adapter (T.AF.1)

    @Test(arguments: all)
    func everyInstalledEventNormalizes(_ provider: ProviderID) throws {
        let events = provider.adapter.hookConfig.events
        #expect(Set(events) == Set(provider.adapter.hookEvents.keys))
        for name in events {
            let e = try #require(HookPayloadNormalizer.normalize(payload(name, provider: provider), provider: provider, now: Fixture.t0))
            #expect(e.provider == provider)
            #expect(e.eventType == provider.adapter.hookEvents[name])
            #expect(e.sessionId == "s-1")
            let packet = try PacketCodec.encode(e)
            let text = String(decoding: packet, as: UTF8.self)
            #expect(!text.contains("MUST-NOT-LEAK"))
            #expect(try PacketCodec.decode(packet) == e)
        }
    }

    @Test(arguments: all)
    func malformedOrUnknownIsDropped(_ provider: ProviderID) {
        #expect(HookPayloadNormalizer.normalize(Data("{".utf8), provider: provider, now: Fixture.t0) == nil)
        #expect(HookPayloadNormalizer.normalize(payload("NotAHook", provider: provider), provider: provider, now: Fixture.t0) == nil)
        #expect(HookPayloadNormalizer.normalize(payload(hookName(.stop, provider), provider: provider, sid: ""),
                                                provider: provider, now: Fixture.t0) == nil)
    }

    @Test(arguments: all)
    func lifecycleThroughReducer(_ provider: ProviderID) throws {
        let reducer = SessionReducer(labelDeriver: Fixture.noGit)
        var sessions: [String: AgentSession] = [:]
        let id = AgentSession.makeID(provider: provider, sourceSessionId: "s-1")
        let offered = Set(provider.adapter.hookEvents.values)
        func send(_ type: AgentEventType) throws -> SessionReducer.Outcome {
            let e = try #require(HookPayloadNormalizer.normalize(payload(hookName(type, provider), provider: provider),
                                                                  provider: provider, now: Fixture.t0))
            return reducer.apply(e, binding: nil, to: &sessions, now: Fixture.t0)
        }
        #expect(try send(.sessionStart) == .created)
        #expect(sessions[id]?.state == .idle)
        _ = try send(.promptSubmitted)
        #expect(sessions[id]?.state == .working)
        // A Partial adapter without an approval hook never drives the reducer into Waiting (T.AF.2).
        if offered.contains(.inputRequested) {
            _ = try send(.inputRequested)
            #expect(sessions[id]?.state == .needsInput)
            _ = try send(.toolCompleted)
            #expect(sessions[id]?.state == .working)
        } else {
            #expect(provider.adapter.profile[.waitingForYou] == .unavailable)
        }
        _ = try send(.stop)
        #expect(sessions[id]?.state == .needsFeedback)
        #expect(try send(.stop) == .unchanged)
        #expect(sessions[id]?.label == "acme-project" || sessions[id]?.label == provider.fallbackLabel)
        if offered.contains(.sessionEnd) {
            #expect(try send(.sessionEnd) == .removed)
            #expect(sessions.isEmpty)
        }
    }

    @Test(arguments: all)
    func installRepairUninstallInTemporaryHome(_ provider: ProviderID) throws {
        let home = try temporaryHome()
        let exe = "/Applications/SwitchStation Rail.app/Contents/MacOS/SwitchStationHook"
        let manager = HookIntegrationManager(provider: provider, home: home, hookExecutable: exe)
        #expect(manager.configURL.path == home.appendingPathComponent(provider.adapter.hookConfig.relativePath).path)
        #expect(manager.status() == .notInstalled)
        _ = try manager.install()
        #expect(manager.status() == .installed)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: manager.configURL)) as? [String: Any])
        switch provider.adapter.hookConfig.format {
        case .grouped:
            let hooks = try #require(root["hooks"] as? [String: Any])
            #expect(Set(hooks.keys) == Set(provider.adapter.hookConfig.events))
        case .named:
            let entry = try #require(root[NamedHookConfigEditor.entryName(.stable)] as? [String: Any])
            #expect(Set(entry.keys) == Set(provider.adapter.hookConfig.events))
        }
        // Repair after the app moved: one handler per event again, at the new path.
        let moved = HookIntegrationManager(provider: provider, home: home, hookExecutable: "/Other/SwitchStationHook")
        #expect(moved.status() == .needsRepair)
        _ = try moved.install()
        #expect(moved.status() == .installed)
        _ = try moved.uninstall()
        #expect(moved.status() == .notInstalled)
    }

    // MARK: Claude / Codex keep today's behavior

    @Test func hookCommandsAreUnchanged() {
        let exe = "/Applications/SwitchStation Rail.app/Contents/MacOS/SwitchStationHook"
        #expect(HookConfigEditor.command(executable: exe, provider: .claude)
                == "'/Applications/SwitchStation Rail.app/Contents/MacOS/SwitchStationHook' --provider claude")
        #expect(HookConfigEditor.command(executable: exe, provider: .codex, channel: .dev)
                == "'/Applications/SwitchStation Rail.app/Contents/MacOS/SwitchStationHook' --provider codex --channel dev")
    }

    /// Gemini CLI: its own hook names, launch-dir variable and config file, no shared daemon (Batch 133).
    @Test func geminiAdapterShape() {
        let a = gemini.adapter
        #expect(a.hookConfig.relativePath == ".gemini/settings.json")
        #expect(a.projectDirEnvironmentKey == "GEMINI_PROJECT_DIR")
        #expect(a.eventType(hookEventName: "BeforeAgent") == .promptSubmitted)
        #expect(a.eventType(hookEventName: "AfterAgent") == .stop)
        #expect(a.eventType(hookEventName: "Notification") == .inputRequested)
        #expect(a.eventType(hookEventName: "UserPromptSubmit") == nil)  // Claude's name means nothing here
        #expect(!a.capabilities.hooksShareDaemon)
        #expect(gemini.supportLevel == .full)
        #expect(AgentSessionFeed.provider(gemini) == .other)
        #expect(!ProviderRegistry.all.contains { $0.id == gemini })      // not listed before the real-CLI spike
    }

    // MARK: Antigravity (provider #3, Batch 133; payload shape from the 2026-11-28 spike)

    @Test func antigravityPayloadFromSpike() throws {
        func payload(_ event: String, _ extra: [String: Any] = [:]) -> Data {
            var o: [String: Any] = ["hookEventName": event, "conversationId": "agy-conversation-test-1",
                                    "cwd": "/tmp/agy-project", "workspacePaths": ["/tmp/agy-project"],
                                    "lastUserInput": "PROMPT-MUST-NOT-LEAK", "transcriptPath": "/tmp/t.jsonl",
                                    "modelName": "m", "artifactDirectoryPath": "/tmp/a"]
            o.merge(extra) { $1 }
            return try! JSONSerialization.data(withJSONObject: o)
        }
        let p = ProviderID.antigravity
        let start = try #require(HookPayloadNormalizer.normalize(payload("SessionStart"), provider: p, now: Fixture.t0))
        #expect(start.eventType == .sessionStart)
        #expect(start.sessionId == "agy-conversation-test-1")
        #expect(start.cwd == "/tmp/agy-project")
        #expect(HookPayloadNormalizer.normalize(payload("PreInvocation", ["invocationNum": 1]), provider: p, now: Fixture.t0)?.eventType == .promptSubmitted)
        #expect(HookPayloadNormalizer.normalize(payload("Stop", ["fullyIdle": true, "terminationReason": "NO_TOOL_CALL"]), provider: p, now: Fixture.t0)?.eventType == .stop)
        #expect(HookPayloadNormalizer.normalize(payload("PostInvocation"), provider: p, now: Fixture.t0) == nil)  // not installed
        #expect(HookPayloadNormalizer.normalize(payload("PreToolUse"), provider: p, now: Fixture.t0) == nil)      // never installed
        let packet = String(decoding: try PacketCodec.encode(start), as: UTF8.self)
        #expect(!packet.contains("MUST-NOT-LEAK"))
        #expect(p.adapter.hookStdout == "{}")
        #expect(ProviderID.claude.adapter.hookStdout == nil && ProviderID.codex.adapter.hookStdout == nil)
        #expect(p.supportLevel == .partial)
        #expect(p.capabilities.hooksShareDaemon)
        #expect(!p.adapter.hookConfig.events.contains("PreToolUse"))
    }

    /// Antigravity `hooks.json`: one named entry per channel; everything else (the user's own hooks) is untouched.
    @Test func antigravityNamedConfigEditing() throws {
        let home = try temporaryHome()
        let url = home.appendingPathComponent(".gemini/config/hooks.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mine = #"{"my-linter-hook":{"PostToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"./lint.sh"}]}]}}"#
        try mine.write(to: url, atomically: true, encoding: .utf8)
        let stable = HookIntegrationManager(provider: .antigravity, home: home, hookExecutable: "/A/SwitchStationHook")
        let dev = HookIntegrationManager(provider: .antigravity, home: home, hookExecutable: "/D/SwitchStationHook", channel: .dev)
        #expect(stable.configURL == url)
        #expect(stable.status() == .notInstalled)
        _ = try stable.install()
        _ = try dev.install()
        var root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(root["my-linter-hook"] != nil)
        let entry = try #require(root["switchstation-rail"] as? [String: Any])
        let stop = try #require(entry["Stop"] as? [[String: Any]])
        #expect(stop.first?["command"] as? String == "'/A/SwitchStationHook' --provider antigravity")
        #expect(stop.first?["type"] as? String == "command")
        #expect(root["switchstation-rail-dev"] != nil)
        #expect(stable.status() == .installed && dev.status() == .installed)
        // Moved app → Needs repair → Repair rewrites only our entry.
        let moved = HookIntegrationManager(provider: .antigravity, home: home, hookExecutable: "/B/SwitchStationHook")
        #expect(moved.status() == .needsRepair)
        _ = try moved.install()
        #expect(moved.status() == .installed)
        _ = try moved.uninstall()
        root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(root["switchstation-rail"] == nil)
        #expect(root["switchstation-rail-dev"] != nil)
        #expect(root["my-linter-hook"] != nil)
    }

    @Test func builtInProvidersAndPaths() {
        #expect(ProviderID.allCases == [.claude, .codex, .antigravity])
        #expect(ProviderID(rawValue: "acme") == acme)
        #expect(ProviderID(rawValue: "aider") == nil)
        #expect(ProviderID.claude.adapter.hookConfig.relativePath == ".claude/settings.json")
        #expect(ProviderID.codex.adapter.hookConfig.relativePath == ".codex/hooks.json")
        #expect(ProviderID.claude.integrationName == "Claude Code")
        #expect(ProviderID.codex.displayName == "Codex")
        #expect(ProviderID.claude.adapter.projectDirEnvironmentKey == "CLAUDE_PROJECT_DIR")
        #expect(ProviderID.codex.adapter.projectDirEnvironmentKey == nil)
        #expect(ProviderID.codex.adapter.hookApprovalStep != nil)
        #expect(ProviderID.claude.adapter.hookApprovalStep == nil)
    }

    @Test func unknownProviderPacketIsRejected() throws {
        let raw = Data(#"{"v":1,"provider":"aider","event":"stop","sessionId":"abc","ts":1791162000}"#.utf8)
        #expect(throws: PacketError.unknownProvider) { try PacketCodec.decode(raw) }
    }

    // MARK: Host binding reads capabilities, not provider names (ADR-079)

    @Test func hostRulesFollowCapabilities() {
        let agent = AgentProcess.Info(pid: 42, name: "x", hasTerminal: false)
        #expect(AgentProcess.isHeadless(provider: .claude, chain: [42], hostPID: nil, agent: agent))
        #expect(AgentProcess.isHeadless(provider: acme, chain: [42], hostPID: nil, agent: agent))
        #expect(!AgentProcess.isHeadless(provider: .codex, chain: [42], hostPID: nil, agent: agent))

        let column = UUID()
        func hinted(_ p: ProviderID) -> AgentEvent {
            AgentEvent(provider: p, eventType: .promptSubmitted, sessionId: "s", cwd: nil, projectDir: nil,
                       backgroundTasks: nil, timestamp: Fixture.t0, timestampMs: nil, processAncestry: [],
                       inputKey: nil, startSource: nil, terminalID: column)
        }
        #expect(AgentSessionFeed.trustedTerminal(hinted(.claude), openColumns: [column]) == column)
        #expect(AgentSessionFeed.trustedTerminal(hinted(acme), openColumns: [column]) == column)
        #expect(AgentSessionFeed.trustedTerminal(hinted(.codex), openColumns: [column]) == nil)
    }

    // MARK: Support levels (ADR-078, U04 R9, T.AF.2)

    @Test func supportLevelsFollowTheProfile() {
        #expect(ProviderID.claude.supportLevel == .full)
        #expect(ProviderID.codex.supportLevel == .full)
        #expect(ProviderID.codex.adapter.profile[.backgroundTasks] == .unavailable)
        #expect(ProviderID.codex.adapter.profile[.workspaceColumn] == .partial)
        #expect(acme.supportLevel == .partial)
        #expect(CapabilityProfile.reliable(except: [.done: (.unavailable, "x")]).level == .basic)
        // Every cell that is not reliable carries a note (U04 R9-4); reliable cells carry none.
        for p in Self.all {
            for item in CapabilityProfile.Item.allCases {
                #expect((p.adapter.profile[item] != .reliable) == (p.adapter.profile.notes[item] != nil), "\(p) \(item)")
            }
        }
    }

    /// The public SUPPORT.md carries exactly the table the Integrations window shows.
    @Test func supportMarkdownMatchesAdapters() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [repo.appendingPathComponent("oss/templates/SUPPORT.md"), repo.appendingPathComponent("SUPPORT.md")]
        let url = try #require(candidates.first { FileManager.default.fileExists(atPath: $0.path) })
        let text = try String(contentsOf: url, encoding: .utf8)
        // The section starts with the generated table, followed by a blank line.
        let start = try #require(text.range(of: "## What Rail can see\n\n"))
        #expect(text[start.upperBound...].hasPrefix(ProviderRegistry.supportTable() + "\n\n"))
        for name in ProviderRegistry.planned { #expect(text.contains("| \(name) | planned |")) }
    }

    /// The kit names only Claude and Codex: any other provider travels as `other`, so an older Workspace decodes it.
    @Test func kitProviderForOthersIsOther() {
        #expect(AgentSessionFeed.provider(.claude) == .claude)
        #expect(AgentSessionFeed.provider(.codex) == .codex)
        #expect(AgentSessionFeed.provider(acme) == .other)
    }
}
