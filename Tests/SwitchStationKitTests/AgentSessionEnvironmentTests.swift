import Testing
@testable import SwitchStationKit

@Suite("Agent session environment")
struct AgentSessionEnvironmentTests {
    @Test func sessionMarkersGoUserConfigStays() {
        let env = AgentSessionEnvironment.cleaned([
            "PATH": "/usr/bin", "CLAUDECODE": "1", "CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDE_CODE_MESSAGING_TOKEN": "t",
            "CLAUDE_PID": "1", "CLAUDE_EFFORT": "medium", "CLAUDE_CONFIG_DIR": "/c", "CODEX_THREAD_ID": "x", "CODEX_HOME": "/h",
        ])
        #expect(env == ["PATH": "/usr/bin", "CLAUDE_CONFIG_DIR": "/c", "CODEX_HOME": "/h"])
    }
}
