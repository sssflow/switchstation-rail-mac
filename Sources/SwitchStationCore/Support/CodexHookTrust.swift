import Foundation

/// Has Codex approved SwitchStation's hooks? (T-STB-06, U04 R8-2, U05 4k.) Codex runs a hook from
/// `hooks.json` only after the user trusts it with `/hooks`; it records each one in `~/.codex/config.toml` as
/// `[hooks.state."<hooks.json path>:<event_in_snake_case>:<group>:<handler>"]`. Read-only - nothing here
/// writes either file. A hook whose command changed after it was trusted is not detected (Codex compares a
/// hash we do not recompute).
public enum CodexHookTrust {
    /// The `hooks.state` keys SwitchStation's handlers of `channel` in `hooksRoot` need (ADR-075).
    public static func keys(hooksPath: String, hooksRoot: [String: Any], channel: SwitchStationChannel = .stable) -> [String] {
        var out: [String] = []
        for (event, groups) in (hooksRoot["hooks"] as? [String: Any]) ?? [:] {
            for (g, group) in ((groups as? [Any]) ?? []).enumerated() {
                for (h, handler) in (((group as? [String: Any])?["hooks"] as? [Any]) ?? []).enumerated() {
                    guard let command = (handler as? [String: Any])?["command"] as? String,
                          HookConfigEditor.isOwned(command, channel: channel) else { continue }
                    out.append("\(hooksPath):\(snakeCase(event)):\(g):\(h)")
                }
            }
        }
        return out.sorted()
    }

    /// Every `[hooks.state."…"]` table name in `config.toml`.
    public static func trustedKeys(configToml: String) -> Set<String> {
        var keys = Set<String>()
        let prefix = "[hooks.state.\""
        for line in configToml.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix(prefix), t.hasSuffix("\"]") else { continue }
            let key = t.dropFirst(prefix.count).dropLast(2)
            keys.insert(String(key).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\"))
        }
        return keys
    }

    /// How many of our hooks Codex has not approved yet.
    public static func untrustedCount(hooksPath: String, hooksRoot: [String: Any], configToml: String,
                                      channel: SwitchStationChannel = .stable) -> Int {
        let trusted = trustedKeys(configToml: configToml)
        return keys(hooksPath: hooksPath, hooksRoot: hooksRoot, channel: channel).filter { !trusted.contains($0) }.count
    }

    /// "UserPromptSubmit" → "user_prompt_submit".
    static func snakeCase(_ event: String) -> String {
        var out = ""
        for (i, c) in event.enumerated() {
            if c.isUppercase, i > 0 { out.append("_") }
            out.append(contentsOf: c.lowercased())
        }
        return out
    }
}
