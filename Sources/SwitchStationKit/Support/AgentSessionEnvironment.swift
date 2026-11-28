import Foundation

/// Environment variables an agent session (Claude Code, Codex) sets for its own children. An app started from inside
/// such a session - or launched by an app that was - must not pass them on: `claude` in a terminal that carries them
/// believes it is a child session and stops saving its transcript (owner smoke 2026-10-29). User configuration such
/// as `CLAUDE_CONFIG_DIR` / `CODEX_HOME` is kept.
public enum AgentSessionEnvironment {
    public static func isSessionMarker(_ key: String) -> Bool {
        key == "CLAUDECODE" || key.hasPrefix("CLAUDE_CODE_") || key == "CLAUDE_PID" || key == "CLAUDE_EFFORT"
            || (key.hasPrefix("CODEX_") && key != "CODEX_HOME")
    }

    /// `environment` without the session markers.
    public static func cleaned(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        environment.filter { !isSessionMarker($0.key) }
    }
}
