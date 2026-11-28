import Foundation
import Testing
@testable import SwitchStationCore

@Suite("Codex hook trust (T-STB-06)")
struct CodexHookTrustTests {
    let path = "/Users/me/.codex/hooks.json"
    let ours = "'/Applications/Sidepulse.app/Contents/MacOS/SwitchStationHook' --provider codex"

    var root: [String: Any] {
        ["hooks": [
            "SessionStart": [["hooks": [["type": "command", "command": ours]]]],
            "UserPromptSubmit": [["hooks": [["type": "command", "command": "other-tool"], ["type": "command", "command": ours]]]],
        ]]
    }

    @Test func keysFollowCodexNaming() {
        #expect(CodexHookTrust.keys(hooksPath: path, hooksRoot: root) == [
            "/Users/me/.codex/hooks.json:session_start:0:0",
            "/Users/me/.codex/hooks.json:user_prompt_submit:0:1",
        ])
        #expect(CodexHookTrust.snakeCase("PermissionRequest") == "permission_request")
        #expect(CodexHookTrust.snakeCase("PostToolUse") == "post_tool_use")
    }

    @Test func untrustedUntilConfigListsThem() {
        let none = "model = \"gpt\"\n[hooks.state]\n"
        #expect(CodexHookTrust.untrustedCount(hooksPath: path, hooksRoot: root, configToml: none) == 2)
        let one = none + "\n[hooks.state.\"/Users/me/.codex/hooks.json:session_start:0:0\"]\ntrusted_hash = \"sha256:ab\"\n"
        #expect(CodexHookTrust.untrustedCount(hooksPath: path, hooksRoot: root, configToml: one) == 1)
        let both = one + "[hooks.state.\"/Users/me/.codex/hooks.json:user_prompt_submit:0:1\"]\ntrusted_hash = \"sha256:cd\"\n"
        #expect(CodexHookTrust.untrustedCount(hooksPath: path, hooksRoot: root, configToml: both) == 0)
    }
}
