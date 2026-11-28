import Foundation
import Testing
@testable import SwitchStationCore

/// EVT-01 normalization + EVT-02 packet validation + privacy (Tech Spec §13, §18, §28).
@Suite("Packet + hook payload")
struct PacketTests {
    let now = Fixture.t0

    // MARK: hook payload normalization

    // ADR-006 Am. 3
    @Test func inputKeyHashesToolAndSubagentOnly() throws {
        func key(_ json: String) throws -> String? {
            try #require(HookPayloadNormalizer.normalize(Data(json.utf8), provider: .claude, now: now)).inputKey
        }
        let ask = try key(#"{"hook_event_name":"PermissionRequest","session_id":"s","tool_name":"AskUserQuestion","tool_input":{"q":"secret"}}"#)
        let answered = try key(#"{"hook_event_name":"PostToolUse","session_id":"s","tool_name":"AskUserQuestion","tool_response":"x"}"#)
        let subagent = try key(#"{"hook_event_name":"PostToolUse","session_id":"s","tool_name":"AskUserQuestion","agent_id":"a9c7"}"#)
        let otherTool = try key(#"{"hook_event_name":"PostToolUse","session_id":"s","tool_name":"Bash"}"#)
        let stop = try key(#"{"hook_event_name":"Stop","session_id":"s","tool_name":"Bash"}"#)
        #expect(ask != nil && ask == answered)
        #expect(subagent != ask && otherTool != ask)
        #expect(stop == nil)
        #expect(PacketCodec.isInputKey(try #require(ask)))
        let event = try #require(HookPayloadNormalizer.normalize(
            Data(#"{"hook_event_name":"PermissionRequest","session_id":"s","tool_name":"Bash"}"#.utf8), provider: .claude, now: now))
        let packet = try PacketCodec.encode(event)
        #expect(!String(decoding: packet, as: UTF8.self).contains("Bash"))
        #expect(try PacketCodec.decode(packet).inputKey == event.inputKey)
        #expect(throws: PacketError.invalidField("ik")) {
            try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"toolCompleted","sessionId":"s","ts":1,"ik":"Bash"}"#.utf8))
        }
    }

    @Test(arguments: [
        ("SessionStart", AgentEventType.sessionStart),
        ("UserPromptSubmit", .promptSubmitted),
        ("Stop", .stop),
        ("SessionEnd", .sessionEnd),
        ("PermissionRequest", .inputRequested),
        ("PostToolUse", .toolCompleted),
    ])
    func mapsHookEventNames(name: String, expected: AgentEventType) throws {
        let payload = #"{"session_id":"abc","cwd":"/x","hook_event_name":"\#(name)"}"#
        let event = try #require(HookPayloadNormalizer.normalize(Data(payload.utf8), provider: .codex, now: now))
        #expect(event.eventType == expected)
        #expect(event.provider == .codex)
        #expect(event.sessionId == "abc")
        #expect(event.cwd == "/x")
    }

    @Test func realClaudeAndCodexPayloadsNormalizeIdentically() throws {
        // Key sets observed in the Batch 1 spike (spike-report F4).
        let claude = #"{"session_id":"s","cwd":"/p","hook_event_name":"UserPromptSubmit","permission_mode":"default","prompt":"hi","prompt_id":"x","transcript_path":"/t"}"#
        let codex = #"{"session_id":"s","cwd":"/p","hook_event_name":"UserPromptSubmit","model":"m","permission_mode":"default","prompt":"hi","transcript_path":"/t","turn_id":"1"}"#
        let a = try #require(HookPayloadNormalizer.normalize(Data(claude.utf8), provider: .claude, now: now))
        let b = try #require(HookPayloadNormalizer.normalize(Data(codex.utf8), provider: .codex, now: now))
        #expect(a.eventType == b.eventType && a.sessionId == b.sessionId && a.cwd == b.cwd)
    }

    @Test func discardsPromptAndResponseText() throws {
        let secret = "TOP-SECRET-\(UUID().uuidString)"
        for payload in [
            #"{"session_id":"s","cwd":"/p","hook_event_name":"UserPromptSubmit","prompt":"\#(secret)","prompt_text":"\#(secret)"}"#,
            #"{"session_id":"s","cwd":"/p","hook_event_name":"Stop","last_assistant_message":"\#(secret)","transcript_path":"/\#(secret)"}"#,
        ] {
            let event = try #require(HookPayloadNormalizer.normalize(Data(payload.utf8), provider: .claude, now: now))
            let wire = try PacketCodec.encode(event)
            #expect(!String(decoding: wire, as: UTF8.self).contains(secret))
        }
    }

    @Test(arguments: [
        "not json",
        "[]",
        #"{"cwd":"/x","hook_event_name":"Stop"}"#,
        #"{"session_id":"","hook_event_name":"Stop"}"#,
        #"{"session_id":"s","hook_event_name":"PreToolUse"}"#,
        #"{"session_id":42,"hook_event_name":"Stop"}"#,
        #"{"session_id":"a\nb","hook_event_name":"Stop"}"#,
    ])
    func rejectsUnusablePayloads(payload: String) {
        #expect(HookPayloadNormalizer.normalize(Data(payload.utf8), provider: .claude, now: now) == nil)
    }

    @Test func dropsOversizedCwdButKeepsEvent() throws {
        let long = "/" + String(repeating: "a", count: 5000)
        let payload = #"{"session_id":"s","cwd":"\#(long)","hook_event_name":"Stop"}"#
        let event = try #require(HookPayloadNormalizer.normalize(Data(payload.utf8), provider: .claude, now: now))
        #expect(event.cwd == nil)
    }

    // MARK: wire codec

    @Test func roundTrip() throws {
        let event = AgentEvent(provider: .claude, eventType: .promptSubmitted, sessionId: "abc123",
                               cwd: "/Users/me/code/project", timestamp: now, timestampMs: 1_791_162_000_123)
        let data = try PacketCodec.encode(event)
        #expect(data.last == 0x0A)
        #expect(try PacketCodec.decode(data) == event)
    }

    @Test func decodesSpecExamplePacket() throws {
        // Tech Spec §18 example (no tsMs).
        let line = #"{"v":1,"provider":"claude","event":"promptSubmitted","sessionId":"abc123","cwd":"/Users/me/code/project","ts":1791162000}"#
        let event = try PacketCodec.decode(Data(line.utf8))
        #expect(event.eventType == .promptSubmitted)
        #expect(event.timestampMs == nil)
    }

    @Test func rejectsInvalidPackets() {
        func decode(_ s: String) -> PacketError? {
            do { _ = try PacketCodec.decode(Data(s.utf8)); return nil } catch { return error as? PacketError }
        }
        #expect(decode("garbage") == .malformedJSON)
        #expect(decode(#"{"v":2,"provider":"claude","event":"stop","sessionId":"s","ts":1}"#) == .unsupportedVersion(2))
        #expect(decode(#"{"v":1,"provider":"gemini","event":"stop","sessionId":"s","ts":1}"#) == .unknownProvider)
        #expect(decode(#"{"v":1,"provider":"claude","event":"rm -rf","sessionId":"s","ts":1}"#) == .unknownEvent)
        #expect(decode(#"{"v":1,"provider":"claude","event":"stop","sessionId":"","ts":1}"#) == .missingSessionId)
        #expect(decode(#"{"v":1,"provider":"claude","event":"stop","ts":1}"#) == .malformedJSON)
        let longId = String(repeating: "x", count: 300)
        #expect(decode(#"{"v":1,"provider":"claude","event":"stop","sessionId":"\#(longId)","ts":1}"#) == .invalidField("sessionId"))
        let big = String(repeating: "x", count: 9000)
        #expect(decode(big) == .oversized(9000))
    }

    // MARK: host-app detection (WIN-02): parent pid chain

    @Test func ancestryChainNearestFirstStopsAtLaunchd() {
        let parents: [Int32: Int32] = [500: 400, 400: 300, 300: 1]
        #expect(ProcessAncestry.chain(from: 500, parent: { parents[$0] }) == [500, 400, 300])
    }

    @Test func ancestryChainSurvivesCyclesAndDepth() {
        #expect(ProcessAncestry.chain(from: 10, parent: { $0 == 10 ? 11 : 10 }) == [10, 11])
        let deep = ProcessAncestry.chain(from: 10_000, parent: { $0 - 1 })
        #expect(deep.count == ProcessAncestry.maxDepth)
    }

    @Test func hostIsNearestAcceptedAncestor() {
        #expect(ProcessAncestry.host(in: [900, 800, 700, 600], isHost: { $0 == 700 || $0 == 600 }) == 700)
        #expect(ProcessAncestry.host(in: [900], isHost: { _ in false }) == nil)
    }

    @Test func projectDirRoundTripsAndIsValidated() throws {
        let event = Fixture.event(.promptSubmitted, projectDir: "/ws")
        #expect(try PacketCodec.decode(PacketCodec.encode(event)).projectDir == "/ws")
        // Old hooks (no "pdir") still decode.
        let old = try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"stop","sessionId":"s","ts":1}"#.utf8))
        #expect(old.projectDir == nil)
        for bad in [#""relative/dir""#, #""/a\nb""#] {
            #expect(throws: PacketError.invalidField("pdir")) {
                try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"stop","sessionId":"s","ts":1,"pdir":\#(bad)}"#.utf8))
            }
        }
    }

    @Test func normalizerTakesProjectDirFromCallerAndDropsInvalid() throws {
        let payload = Data(#"{"session_id":"abc","cwd":"/ws/repo1","hook_event_name":"Stop","project_dir":"/evil"}"#.utf8)
        #expect(HookPayloadNormalizer.normalize(payload, provider: .claude, now: now)?.projectDir == nil)
        #expect(HookPayloadNormalizer.normalize(payload, provider: .claude, now: now, projectDir: "/ws")?.projectDir == "/ws")
        #expect(HookPayloadNormalizer.normalize(payload, provider: .claude, now: now, projectDir: "ws")?.projectDir == nil)
    }

    // MARK: ADR-009 background tasks (SPIKE-08)

    @Test func stopCountsOnlyRunningBackgroundTasks() throws {
        func stop(_ bt: String) -> AgentEvent? {
            HookPayloadNormalizer.normalize(Data(#"{"session_id":"s","cwd":"/x","hook_event_name":"Stop","background_tasks":\#(bt)}"#.utf8),
                                            provider: .claude, now: now)
        }
        #expect(stop(#"[{"type":"shell","status":"running","command":"npm run build"},{"status":"completed"}]"#)?.backgroundTasks == 1)
        #expect(stop("[]")?.backgroundTasks == 0)
        #expect(stop(#""oops""#)?.backgroundTasks == nil)
        let noField = HookPayloadNormalizer.normalize(Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8), provider: .codex, now: now)
        #expect(noField?.backgroundTasks == nil)
        let prompt = HookPayloadNormalizer.normalize(
            Data(#"{"session_id":"s","hook_event_name":"UserPromptSubmit","background_tasks":[{"status":"running"}]}"#.utf8),
            provider: .claude, now: now)
        #expect(prompt?.backgroundTasks == nil)
    }

    @Test func backgroundCountRoundTripsAndIsValidated() throws {
        #expect(try PacketCodec.decode(PacketCodec.encode(Fixture.event(.stop, bg: 2))).backgroundTasks == 2)
        #expect(throws: PacketError.invalidField("bg")) {
            try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"stop","sessionId":"s","ts":1,"bg":-1}"#.utf8))
        }
        #expect(throws: PacketError.invalidField("bg")) {
            try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"stop","sessionId":"s","ts":1,"bg":100}"#.utf8))
        }
    }

    @Test func realChainOfThisProcessHasParent() {
        let chain = ProcessAncestry.chain(from: getpid())
        #expect(chain.first == getpid())
        #expect(chain.count >= 2)
    }

    @Test func ancestryRoundTripsAndIsValidated() throws {
        let event = Fixture.event(.promptSubmitted).with(processAncestry: [4321, 1234])
        let decoded = try PacketCodec.decode(PacketCodec.encode(event))
        #expect(decoded.processAncestry == [4321, 1234])
        // Old hooks (no "anc") still decode.
        let old = try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"stop","sessionId":"s","ts":1}"#.utf8))
        #expect(old.processAncestry.isEmpty)
        #expect(throws: PacketError.invalidField("anc")) {
            try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"stop","sessionId":"s","ts":1,"anc":[0,1]}"#.utf8))
        }
        let tooMany = (0..<40).map { String($0 + 100) }.joined(separator: ",")
        #expect(throws: PacketError.invalidField("anc")) {
            try PacketCodec.decode(Data(#"{"v":1,"provider":"claude","event":"stop","sessionId":"s","ts":1,"anc":[\#(tooMany)]}"#.utf8))
        }
    }
}
