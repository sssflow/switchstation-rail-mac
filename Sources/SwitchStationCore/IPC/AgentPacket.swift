import Foundation

/// Wire format between SwitchStationHook and the app (Tech Spec §18): one JSON object per line.
///
///     {"v":1,"provider":"claude","event":"promptSubmitted","sessionId":"abc","cwd":"/x","ts":1791162000,"tsMs":1791162000123}
///
/// `tsMs` is an optional v1 extension (millisecond ordering, see SessionReducer).
/// `anc` is an optional v1 extension: the hook's parent pids, nearest first (host-app detection).
/// `pdir` is an optional v1 extension: the agent's launch directory (project scope, ADR-007).
/// `bg` is an optional v1 extension: background tasks still running at `Stop` (ADR-009).
/// `ik` is an optional v1 extension: 16-hex input key for `inputRequested` / `toolCompleted` (ADR-006 Am. 3).
/// `src` is an optional v1 extension: `sessionStart` source, one of `AgentEvent.startSources` (ADR-054).
/// `tid` is an optional v1 extension: the Workspace column UUID from `SWITCHSTATION_TERMINAL_ID` (ADR-054).
public struct AgentPacket: Codable, Equatable, Sendable {
    public var v: Int
    public var provider: String
    public var event: String
    public var sessionId: String
    public var cwd: String?
    public var ts: Int64
    public var tsMs: Int64?
    public var anc: [Int32]?
    public var pdir: String?
    public var bg: Int?
    public var ik: String?
    public var src: String?
    public var tid: String?
}

public enum PacketError: Error, Equatable, Sendable {
    case oversized(Int)
    case malformedJSON
    case unsupportedVersion(Int)
    case unknownProvider
    case unknownEvent
    case missingSessionId
    case invalidField(String)
}

public enum PacketCodec {
    public static let version = 1
    public static let maxPacketBytes = 8 * 1024
    public static let maxSessionIdLength = 256
    public static let maxCwdLength = 4096
    public static let maxBackgroundTasks = 99

    public static func encode(_ event: AgentEvent) throws -> Data {
        let packet = AgentPacket(
            v: version,
            provider: event.provider.rawValue,
            event: event.eventType.rawValue,
            sessionId: event.sessionId,
            cwd: event.cwd,
            ts: Int64(event.timestamp.timeIntervalSince1970),
            tsMs: event.timestampMs,
            anc: event.processAncestry.isEmpty ? nil : Array(event.processAncestry.prefix(ProcessAncestry.maxDepth)),
            pdir: event.projectDir,
            bg: event.backgroundTasks,
            ik: event.inputKey,
            src: event.startSource,
            tid: event.terminalID?.uuidString
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(packet)
        data.append(0x0A)
        guard data.count <= maxPacketBytes else { throw PacketError.oversized(data.count) }
        return data
    }

    /// Validates an untrusted packet (Tech Spec §28): size, version, enums, required fields, lengths.
    public static func decode(_ raw: Data) throws -> AgentEvent {
        guard raw.count <= maxPacketBytes else { throw PacketError.oversized(raw.count) }
        var line = raw
        while let last = line.last, last == 0x0A || last == 0x0D { line.removeLast() }
        let packet: AgentPacket
        do { packet = try JSONDecoder().decode(AgentPacket.self, from: line) }
        catch { throw PacketError.malformedJSON }

        guard packet.v == version else { throw PacketError.unsupportedVersion(packet.v) }
        guard let provider = ProviderID(rawValue: packet.provider) else { throw PacketError.unknownProvider }
        guard let type = AgentEventType(rawValue: packet.event) else { throw PacketError.unknownEvent }
        guard !packet.sessionId.isEmpty else { throw PacketError.missingSessionId }
        guard isSafeIdentifier(packet.sessionId) else { throw PacketError.invalidField("sessionId") }
        if let cwd = packet.cwd {
            guard cwd.utf8.count <= maxCwdLength, !cwd.contains(where: \.isNewline) else {
                throw PacketError.invalidField("cwd")
            }
        }
        if let pdir = packet.pdir, !isValidProjectDir(pdir) { throw PacketError.invalidField("pdir") }
        if let bg = packet.bg, !(0...maxBackgroundTasks).contains(bg) { throw PacketError.invalidField("bg") }
        if let ik = packet.ik, !isInputKey(ik) { throw PacketError.invalidField("ik") }
        if let src = packet.src, !AgentEvent.startSources.contains(src) { throw PacketError.invalidField("src") }
        var terminalID: UUID?
        if let tid = packet.tid {
            guard let id = UUID(uuidString: tid) else { throw PacketError.invalidField("tid") }
            terminalID = id
        }
        let ancestry = packet.anc ?? []
        guard ancestry.count <= ProcessAncestry.maxDepth, ancestry.allSatisfy({ $0 > 1 }) else {
            throw PacketError.invalidField("anc")
        }
        return AgentEvent(provider: provider, eventType: type, sessionId: packet.sessionId,
                          cwd: packet.cwd, projectDir: packet.pdir, backgroundTasks: packet.bg, timestamp: Date(timeIntervalSince1970: TimeInterval(packet.ts)),
                          timestampMs: packet.tsMs, processAncestry: ancestry, inputKey: packet.ik,
                          startSource: packet.src, terminalID: terminalID)
    }

    /// Exactly 16 lowercase hex digits (`HookPayloadNormalizer.inputKey`).
    public static func isInputKey(_ s: String) -> Bool {
        s.utf8.count == 16 && s.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    /// Absolute path, bounded like `cwd`, single line.
    public static func isValidProjectDir(_ s: String) -> Bool {
        s.hasPrefix("/") && s.utf8.count <= maxCwdLength && !s.contains(where: \.isNewline)
    }

    static func isSafeIdentifier(_ s: String) -> Bool {
        s.utf8.count <= maxSessionIdLength && s.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }
}

/// Maps a raw Claude Code / Codex hook stdin payload into a normalized event.
/// Reads only `session_id`, `cwd`, `hook_event_name` (and `source` on SessionStart, kept only when it is one of
/// the four known words); everything else (prompt, prompt_text,
/// last_assistant_message, transcript_path, tool input…) is discarded without being copied.
/// `projectDir` comes from the bridge's environment (`CLAUDE_PROJECT_DIR`), not from the payload.
/// For `Stop`, `background_tasks` is only *counted* (entries with `status == "running"`, ADR-009);
/// no string from it is copied. For `PermissionRequest` / `PostToolUse`, `tool_name` and `agent_id`
/// (present only on a subagent's events) are only *hashed* into `inputKey` (ADR-006 Am. 3).

public enum HookPayloadNormalizer {
    public static let maxPayloadBytes = 16 * 1024 * 1024

    public static func normalize(_ payload: Data, provider: ProviderID, now: Date,
                                 projectDir: String? = nil, terminalID: String? = nil) -> AgentEvent? {
        guard payload.count <= maxPayloadBytes,
              let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let name = object[provider.adapter.eventNameKey] as? String,
              let type = provider.adapter.eventType(hookEventName: name),
              let sessionId = object[provider.adapter.sessionIDKey] as? String,
              !sessionId.isEmpty, PacketCodec.isSafeIdentifier(sessionId)
        else { return nil }
        var cwd = object["cwd"] as? String
        if let c = cwd, c.utf8.count > PacketCodec.maxCwdLength || c.contains(where: \.isNewline) { cwd = nil }
        let projectDir = projectDir.flatMap { PacketCodec.isValidProjectDir($0) ? $0 : nil }
        return AgentEvent(provider: provider, eventType: type, sessionId: sessionId, cwd: cwd,
                          projectDir: projectDir,
                          backgroundTasks: type == .stop ? runningBackgroundTasks(object["background_tasks"]) : nil,
                          timestamp: now, timestampMs: Int64((now.timeIntervalSince1970 * 1000).rounded()),
                          inputKey: inputKey(object, type: type),
                          startSource: type == .sessionStart ? object["source"] as? String : nil,
                          terminalID: terminalID.flatMap(UUID.init(uuidString:)))
    }

    /// FNV-1a 64 of `agent_id` (empty for the main agent) + separator + `tool_name`, as 16 hex digits.
    /// One-way and only compared for equality; no name leaves the hook.
    static func inputKey(_ object: [String: Any], type: AgentEventType) -> String? {
        guard type == .inputRequested || type == .toolCompleted,
              let tool = object["tool_name"] as? String, !tool.isEmpty else { return nil }
        let origin = object["agent_id"] as? String ?? ""
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in (origin + "\u{1F}" + tool).utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01B3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    /// Number of `{"status": "running"}` entries; `nil` when the field is absent or not an array.
    static func runningBackgroundTasks(_ value: Any?) -> Int? {
        guard let tasks = value as? [Any] else { return nil }
        let running = tasks.lazy.filter { ($0 as? [String: Any])?["status"] as? String == "running" }.count
        return min(running, PacketCodec.maxBackgroundTasks)
    }
}
