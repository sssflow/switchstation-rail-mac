// SwitchStationHook - bridge invoked by Claude Code / Codex lifecycle hooks (Tech Spec §17, EVT-03).
//
//   SwitchStationHook --provider claude|codex [--channel dev]   < hook JSON on stdin
//
// Contract:
// - reads only session_id / cwd / hook_event_name; prompt and response text are never copied;
// - Stop only: counts background_tasks entries with status "running" (no string is copied, ADR-009);
// - PermissionRequest / PostToolUse only: hashes agent_id + tool_name into a 16-hex input key
//   (no string is copied, ADR-006 Am. 3);
// - adds the provider's launch-directory variable when it has one (Claude: CLAUDE_PROJECT_DIR, stable across
//   `cd`) for project scope;
// - adds SWITCHSTATION_TERMINAL_ID (the Workspace column's UUID, set in its shell) when it parses as a UUID,
//   and SessionStart's `source` when it is startup / resume / clear / compact (AgentSession, ADR-054);
// - adds its parent pid chain (numbers only) so the app can find the host app (WIN-02);
// - forwards one compact packet to the app's Unix socket: the dev Rail's one with `--channel dev` (written by a
//   dev build's installer, ADR-075), else the installed (stable) Rail's one, as every hook before Batch 123;
// - prints nothing (Claude/Codex add SessionStart/UserPromptSubmit stdout to the model context), except the
//   provider's required no-op reply (Antigravity: `{}` - never a decision);
// - never relaunches the app, never touches the network, never executes payload values;
// - always exits 0, even when the app is not running or the payload is malformed.

import SwitchStationCore
import Foundation

func provider(from arguments: [String]) -> ProviderID? {
    guard let i = arguments.firstIndex(of: "--provider"), i + 1 < arguments.count else { return nil }
    return ProviderID(rawValue: arguments[i + 1])
}

/// `--channel dev` → dev; anything else (no mark, unknown value) → stable. Never from the environment: the
/// channel belongs to the hook entry that the Rail wrote, not to the agent's shell.
func channel(from arguments: [String]) -> SwitchStationChannel {
    guard let i = arguments.firstIndex(of: "--channel"), i + 1 < arguments.count else { return .stable }
    return arguments[i + 1] == SwitchStationChannel.dev.rawValue ? .dev : .stable
}

func readStdin(limit: Int) -> Data? {
    var data = Data()
    let input = FileHandle.standardInput
    while true {
        let chunk = input.readData(ofLength: 64 * 1024)
        if chunk.isEmpty { return data }
        data.append(chunk)
        if data.count > limit { return nil }  // still drained enough; payload is ignored
    }
}

if let provider = provider(from: CommandLine.arguments),
   let payload = readStdin(limit: HookPayloadNormalizer.maxPayloadBytes),
   let event = HookPayloadNormalizer.normalize(
       payload, provider: provider, now: Date(),
       projectDir: provider.adapter.projectDirEnvironmentKey.flatMap { ProcessInfo.processInfo.environment[$0] },
       terminalID: ProcessInfo.processInfo.environment["SWITCHSTATION_TERMINAL_ID"]),
   let packet = try? PacketCodec.encode(event.with(processAncestry: ProcessAncestry.chain(from: getppid()))) {
    _ = UnixSocketClient.send(packet, to: RuntimePaths.socketPath(for: channel(from: CommandLine.arguments)))
}
// Even for a payload we could not read: the provider must always get its valid no-op reply.
if let reply = provider(from: CommandLine.arguments)?.adapter.hookStdout {
    FileHandle.standardOutput.write(Data((reply + "\n").utf8))
}
exit(0)
