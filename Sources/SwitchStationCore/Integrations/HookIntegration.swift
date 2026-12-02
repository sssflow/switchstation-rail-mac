import Foundation

/// Integration status per provider (INT-CLAUDE-07, INT-CODEX-07, U04). Always derived from the
/// config file on disk, never cached (Tech Spec §24).
public enum IntegrationStatus: String, Equatable, Sendable {
    case notInstalled
    case installed
    case needsRepair
    case configInvalid
}

/// R-APP-043 (`.pen` A1): the Rail shows Set up while no agent integration is in place. One that needs repair still
/// counts: it is installed and has its own warning in Integrations.
public enum IntegrationSetup {
    public static func needsSetup(_ statuses: [IntegrationStatus]) -> Bool {
        !statuses.contains { $0 == .installed || $0 == .needsRepair }
    }
}

public enum IntegrationError: Error, Equatable, Sendable {
    /// The config exists but is not a JSON object we understand - nothing is written (Tech §29).
    case configInvalid(path: String)
    /// Backup or write failed; the original file is unchanged.
    case writeFailed(path: String, reason: String)
}

/// Pure edits on a parsed hook config (`{"hooks": {"<Event>": [{"matcher"?, "hooks": [{type, command}]}]}}`),
/// the shape shared by Claude `settings.json` and Codex `hooks.json` (Tech §15–16, §19).
public enum HookConfigEditor {
    /// The 4 MVP lifecycle events + `PermissionRequest` / `PostToolUse` for NEEDS_INPUT (ADR-006, SPIKE-06).
    /// No matcher: every tool can ask for permission. An older 4-event install reads as Needs repair.
    public static let events = ["SessionStart", "UserPromptSubmit", "Stop", "SessionEnd",
                                "PermissionRequest", "PostToolUse"]
    static let executableName = "SwitchStationHook"
    /// Pre-rebrand executable (ADR-014): still ours, so Install / Repair replaces it and Uninstall removes it.
    static let legacyExecutableNames = ["SidepulseHook", "AttentionRailHook"]

    /// Channel mark of a dev hook (ADR-075): `--channel dev`. A command without it is stable, which is what every
    /// hook installed before Batch 123 is, so the installed apps' entries keep their exact command.
    static let channelFlag = "--channel"

    /// `'<path>' --provider <p>` (stable) · `'<path>' --provider <p> --channel dev` (dev), single-quoted for the
    /// shell that runs hook commands.
    public static func command(executable: String, provider: ProviderID, channel: SwitchStationChannel = .stable) -> String {
        let base = "'\(executable.replacingOccurrences(of: "'", with: "'\\''"))' --provider \(provider.rawValue)"
        return channel == .stable ? base : base + " \(channelFlag) \(channel.rawValue)"
    }

    /// The channel of a SwitchStation handler (`SwitchStationHook`, or legacy `AttentionRailHook` / `SidepulseHook`,
    /// with `--provider`, wherever the app lives), nil for anything else. Read from the arguments after the
    /// executable: `--channel dev` → dev, no mark → stable. Third-party handlers and unknown channels never match.
    public static func channel(ofCommand command: String) -> SwitchStationChannel? {
        guard command.contains("--provider") else { return nil }
        // End of the executable path: the last `/<hook name>` followed by a quote or a space.
        let ends = ([executableName] + legacyExecutableNames).flatMap { name in
            ["'", " ", "\""].compactMap { command.range(of: "/\(name)\($0)", options: .backwards)?.upperBound }
        }
        guard let end = ends.max() else { return nil }
        let words = command[end...].split(separator: " ")
        guard let i = words.firstIndex(of: Substring(channelFlag)), i + 1 < words.count else { return .stable }
        return SwitchStationChannel(rawValue: String(words[i + 1]))  // an unknown channel is nobody's to edit
    }

    /// A handler is ours when it is a SwitchStation handler of `channel` (ADR-075: a dev build never sees,
    /// replaces or removes the stable hook, and the other way round). Any path, so a moved or renamed app
    /// shows up as "Needs repair" and is cleaned up.
    public static func isOwned(_ command: String, channel: SwitchStationChannel) -> Bool {
        Self.channel(ofCommand: command) == channel
    }

    /// Stable handler (the installed Rail's), as before Batch 123.
    public static func isOwned(_ command: String) -> Bool { isOwned(command, channel: .stable) }

    /// `nil` when the structure is not something we can safely edit.
    static func validate(_ root: Any) -> [String: Any]? {
        guard let dict = root as? [String: Any] else { return nil }
        guard let hooks = dict["hooks"] else { return dict }
        guard let events = hooks as? [String: Any] else { return nil }
        for (_, groups) in events where !(groups is [Any]) { return nil }
        return dict
    }

    public static func status(of root: [String: Any], expectedCommand: String,
                              channel: SwitchStationChannel = .stable, events: [String] = events) -> IntegrationStatus {
        var owned = 0
        var exactPerEvent: [String: Int] = [:]
        for (event, groups) in (root["hooks"] as? [String: Any]) ?? [:] {
            for group in (groups as? [Any]) ?? [] {
                for handler in ((group as? [String: Any])?["hooks"] as? [Any]) ?? [] {
                    guard let command = (handler as? [String: Any])?["command"] as? String,
                          isOwned(command, channel: channel) else { continue }
                    owned += 1
                    if command == expectedCommand { exactPerEvent[event, default: 0] += 1 }
                }
            }
        }
        if owned == 0 { return .notInstalled }
        let complete = events.allSatisfy { exactPerEvent[$0] == 1 } && owned == events.count
        return complete ? .installed : .needsRepair
    }

    /// Removes every SwitchStation handler of `channel` (current or legacy name) (any path), dropping groups /
    /// events we emptied. Everything else (other settings, other events, matchers, third-party handlers, the
    /// other channel's handlers) is untouched.
    public static func removingOwned(from root: [String: Any], channel: SwitchStationChannel = .stable) -> [String: Any] {
        guard var hooks = root["hooks"] as? [String: Any] else { return root }
        for (event, value) in hooks {
            guard let groups = value as? [Any] else { continue }
            var changed = false
            var kept: [Any] = []
            for group in groups {
                guard var dict = group as? [String: Any], let handlers = dict["hooks"] as? [Any] else {
                    kept.append(group); continue
                }
                let remaining = handlers.filter { h in
                    !(((h as? [String: Any])?["command"] as? String).map { isOwned($0, channel: channel) } ?? false)
                }
                if remaining.count == handlers.count { kept.append(group); continue }
                changed = true
                if !remaining.isEmpty {
                    dict["hooks"] = remaining
                    kept.append(dict)
                }
            }
            if changed { hooks[event] = kept.isEmpty ? nil : kept }
        }
        var result = root
        let hadHandlers = (root["hooks"] as? [String: Any])?.isEmpty == false
        // We emptied the whole "hooks" object → drop it; an originally empty object stays as it was.
        result["hooks"] = hooks.isEmpty && hadHandlers ? nil : hooks
        return result
    }

    /// Install / Repair: exactly one handler of `channel` per target event (idempotent).
    public static func installing(_ command: String, into root: [String: Any],
                                  channel: SwitchStationChannel = .stable, events: [String] = events) -> [String: Any] {
        var result = removingOwned(from: root, channel: channel)
        var hooks = (result["hooks"] as? [String: Any]) ?? [:]
        for event in events {
            var groups = (hooks[event] as? [Any]) ?? []
            groups.append(["hooks": [["type": "command", "command": command]]])
            hooks[event] = groups
        }
        result["hooks"] = hooks
        return result
    }
}

/// Reads and edits one provider's user-level hook config (Tech §19, `HookIntegrationManager`).
/// Every write is preceded by a backup and is atomic; invalid JSON is never touched.
public struct HookIntegrationManager: Sendable {
    public let provider: ProviderID
    public let configURL: URL
    public let hookExecutable: String
    /// ADR-075: the app's channel; only this channel's handlers are read, installed and removed.
    public let channel: SwitchStationChannel
    private let now: @Sendable () -> Date

    public init(provider: ProviderID, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                hookExecutable: String, channel: SwitchStationChannel = .stable,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.provider = provider
        self.configURL = Self.configURL(for: provider, home: home)
        self.hookExecutable = hookExecutable
        self.channel = channel
        self.now = now
    }

    /// The adapter's config file: `~/.claude/settings.json` (Tech §15) · `~/.codex/hooks.json` (Tech §16).
    public static func configURL(for provider: ProviderID, home: URL) -> URL {
        home.appendingPathComponent(provider.adapter.hookConfig.relativePath)
    }

    var events: [String] { provider.adapter.hookConfig.events }
    var format: HookConfigSpec.Format { provider.adapter.hookConfig.format }

    private func status(of root: [String: Any]) -> IntegrationStatus {
        switch format {
        case .grouped: HookConfigEditor.status(of: root, expectedCommand: expectedCommand, channel: channel, events: events)
        case .named(let tools): NamedHookConfigEditor.status(of: root, expectedCommand: expectedCommand, channel: channel,
                                                             events: events, toolEvents: tools)
        }
    }

    private func installing(into root: [String: Any]) -> [String: Any] {
        switch format {
        case .grouped: HookConfigEditor.installing(expectedCommand, into: root, channel: channel, events: events)
        case .named(let tools): NamedHookConfigEditor.installing(expectedCommand, into: root, channel: channel,
                                                                 events: events, toolEvents: tools)
        }
    }

    private func removing(from root: [String: Any]) -> [String: Any] {
        switch format {
        case .grouped: HookConfigEditor.removingOwned(from: root, channel: channel)
        case .named: NamedHookConfigEditor.removingOwned(from: root, channel: channel)
        }
    }

    public var expectedCommand: String { HookConfigEditor.command(executable: hookExecutable, provider: provider, channel: channel) }

    public func status() -> IntegrationStatus {
        switch readConfig() {
        case .missing: .notInstalled
        case .invalid: .configInvalid
        case .valid(let root): status(of: root)
        }
    }

    /// Install or Repair. Returns the backup path (nil when there was no file to back up).
    @discardableResult
    public func install() throws(IntegrationError) -> URL? {
        let root: [String: Any]
        switch readConfig() {
        case .invalid: throw .configInvalid(path: configURL.path)
        case .missing: root = [:]
        case .valid(let r): root = r
        }
        return try write(installing(into: root), backup: true)
    }

    /// Removes only this channel's SwitchStation handlers. Returns the backup path.
    @discardableResult
    public func uninstall() throws(IntegrationError) -> URL? {
        switch readConfig() {
        case .invalid: throw .configInvalid(path: configURL.path)
        case .missing: return nil
        case .valid(let root):
            guard status(of: root) != .notInstalled else { return nil }
            return try write(removing(from: root), backup: true)
        }
    }

    static let backupTag = ".switchstation.backup."
    /// Backups written before the renames (ADR-014, RB-10); still found by "Reveal Last Backup".
    static let legacyBackupTags = [".sidepulse.backup.", ".attentionrail.backup."]

    /// Most recent `<config>.switchstation.backup.<timestamp>` next to the config, falling back to the
    /// newest older `.sidepulse.backup.` / `.attentionrail.backup.` one.
    public func lastBackup() -> URL? {
        let dir = configURL.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for tag in [Self.backupTag] + Self.legacyBackupTags {
            let prefix = configURL.lastPathComponent + tag
            if let name = names.filter({ $0.hasPrefix(prefix) }).sorted().last { return dir.appendingPathComponent(name) }
        }
        return nil
    }

    // MARK: file access

    enum Config {
        case missing
        case invalid
        case valid([String: Any])
    }

    func readConfig() -> Config {
        guard FileManager.default.fileExists(atPath: configURL.path) else { return .missing }
        guard let data = try? Data(contentsOf: configURL) else { return .invalid }
        if String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .valid([:])
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data),
              let root = HookConfigEditor.validate(parsed) else { return .invalid }
        return .valid(root)
    }

    private func write(_ root: [String: Any], backup: Bool) throws(IntegrationError) -> URL? {
        let fm = FileManager.default
        let path = configURL.path
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } catch {
            throw .writeFailed(path: path, reason: "Could not encode the configuration.")
        }
        // A config kept elsewhere through a symlink (a dotfiles folder) is edited where it really lives: the link
        // stays a link, and the backup holds the content instead of being a second link to the same file. The
        // atomic write makes a new file, so the original permissions are put back on it.
        let target = configURL.resolvingSymlinksInPath()
        var backupURL: URL?
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let permissions = (try? fm.attributesOfItem(atPath: target.path))?[.posixPermissions] as? NSNumber
            if backup, fm.fileExists(atPath: target.path) {
                let url = nextBackupURL()
                try fm.copyItem(at: target, to: url)
                backupURL = url
            }
            try (data + Data("\n".utf8)).write(to: target, options: .atomic)
            if let permissions { try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path) }
        } catch {
            throw .writeFailed(path: path, reason: Self.reason(error))
        }
        return backupURL
    }

    private func nextBackupURL() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = configURL.path + Self.backupTag + formatter.string(from: now())
        var candidate = base
        var n = 2
        while FileManager.default.fileExists(atPath: candidate) {
            candidate = "\(base)-\(n)"
            n += 1
        }
        return URL(fileURLWithPath: candidate)
    }

    /// One line, no stack trace (U04 R5).
    static func reason(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain,
           [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(ns.code) {
            return "Permission denied."
        }
        if let posix = ns.userInfo[NSUnderlyingErrorKey] as? NSError, posix.domain == NSPOSIXErrorDomain {
            if posix.code == Int(EACCES) || posix.code == Int(EPERM) { return "Permission denied." }
            if posix.code == Int(EROFS) { return "The disk is read-only." }
            if posix.code == Int(ENOSPC) { return "The disk is full." }
        }
        return "The file could not be written."
    }
}

/// Pure edits on a named hook config (`{"<hook name>": {"<Event>": [{type, command}]}}`, Antigravity
/// `hooks.json`). SwitchStation owns exactly one entry per channel, by name; every other entry is left untouched.
public enum NamedHookConfigEditor {
    /// ADR-075: the dev build's entry never replaces or removes the installed Rail's.
    public static func entryName(_ channel: SwitchStationChannel) -> String {
        channel == .stable ? "switchstation-rail" : "switchstation-rail-\(channel.rawValue)"
    }

    static let timeout = 10

    static func handler(_ command: String) -> [String: Any] {
        ["type": "command", "command": command, "timeout": timeout]
    }

    static func entry(_ command: String, events: [String], toolEvents: Set<String>) -> [String: Any] {
        var entry: [String: Any] = [:]
        for event in events {
            entry[event] = toolEvents.contains(event)
                ? [["matcher": "*", "hooks": [handler(command)]]]
                : [handler(command)]
        }
        return entry
    }

    /// Commands of every handler in our entry, per event.
    static func commands(in value: Any?) -> [String: [String]] {
        guard let entry = value as? [String: Any] else { return [:] }
        var out: [String: [String]] = [:]
        for (event, handlers) in entry {
            for item in (handlers as? [Any]) ?? [] {
                guard let dict = item as? [String: Any] else { continue }
                let nested = (dict["hooks"] as? [Any])?.compactMap { ($0 as? [String: Any])?["command"] as? String } ?? []
                let commands = nested + ((dict["command"] as? String).map { [$0] } ?? [])
                out[event, default: []].append(contentsOf: commands)
            }
        }
        return out
    }

    public static func status(of root: [String: Any], expectedCommand: String, channel: SwitchStationChannel,
                              events: [String], toolEvents: Set<String>) -> IntegrationStatus {
        guard let value = root[entryName(channel)] else { return .notInstalled }
        let found = commands(in: value)
        let complete = Set(found.keys) == Set(events) && found.values.allSatisfy { $0 == [expectedCommand] }
        let enabled = ((value as? [String: Any])?["enabled"] as? Bool) ?? true
        return complete && enabled ? .installed : .needsRepair
    }

    /// Install / Repair: our entry, exactly the current events and command.
    public static func installing(_ command: String, into root: [String: Any], channel: SwitchStationChannel,
                                  events: [String], toolEvents: Set<String>) -> [String: Any] {
        var result = root
        result[entryName(channel)] = entry(command, events: events, toolEvents: toolEvents)
        return result
    }

    public static func removingOwned(from root: [String: Any], channel: SwitchStationChannel) -> [String: Any] {
        var result = root
        result[entryName(channel)] = nil
        return result
    }
}
