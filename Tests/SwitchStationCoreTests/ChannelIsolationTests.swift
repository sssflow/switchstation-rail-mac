import Foundation
import Testing
@testable import SwitchStationCore

/// Batch 123 / ADR-075 / `acceptance.md` T.AE "Cách ly dev": a dev build never binds the stable socket, never
/// replaces or removes the stable hook, and keeps its data, preferences, log and Keychain apart. Temporary homes
/// and /tmp sockets only; the real `~/.claude`, `~/.codex` and Application Support are never touched.
@Suite("Dev / stable isolation (Batch 123)", .serialized)
struct ChannelIsolationTests {
    let home: URL
    let stableExe = "/Applications/SwitchStation Rail.app/Contents/MacOS/SwitchStationHook"
    let devExe = "/Users/dev/switchstation-rail/.build/debug/SwitchStationHook"

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("ss-chan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    private func manager(_ channel: SwitchStationChannel, _ provider: AgentProvider = .claude) -> HookIntegrationManager {
        HookIntegrationManager(provider: provider, home: home, hookExecutable: channel == .stable ? stableExe : devExe,
                               channel: channel, now: { Fixture.t0 })
    }

    private func commands(_ provider: AgentProvider = .claude) throws -> [String] {
        let data = try Data(contentsOf: HookIntegrationManager.configURL(for: provider, home: home))
        let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return HookConfigEditor.events.flatMap { event in
            ((root["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? [])
                .flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }
                .compactMap { $0["command"] as? String }
        }
    }

    // MARK: paths (data, socket, log, defaults, keychain)

    @Test func devAndStableNeverShareAPath() {
        #expect(RuntimePaths.socketPath(for: .stable).hasSuffix("/Application Support/SwitchStation/runtime.sock"))
        #expect(RuntimePaths.socketPath(for: .dev).hasSuffix("/Application Support/SwitchStationDev/runtime.sock"))
        #expect(RuntimePaths.socketPath(for: .dev) != RuntimePaths.socketPath(for: .stable))
        #expect(IPCPaths.core(for: .dev) != IPCPaths.core(for: .stable))
        #expect(IPCPaths.terminal(for: .dev) != IPCPaths.terminal(for: .stable))
        #expect(SwitchStationPaths.supportDirectory(for: .dev) != SwitchStationPaths.supportDirectory(for: .stable))
        #expect(SwitchStationPaths.logDirectory(for: .dev) != SwitchStationPaths.logDirectory(for: .stable))
        #expect(SwitchStationChannel.dev.defaultsSuiteName(app: "rail") == "com.sssflow.switchstation.rail.dev")
        #expect(SwitchStationChannel.stable.defaultsSuiteName(app: "rail") == nil)  // the bundle's own domain
        #expect(SwitchStationChannel.dev.keychainService("com.sssflow.switchstation.commerce") != "com.sssflow.switchstation.commerce")
    }

    @Test func thisTestProcessIsDev() {
        // `swift test` carries no stable flag, so defaults resolve to the dev namespace.
        guard ProcessInfo.processInfo.environment[SwitchStationChannel.environmentKey] == nil else { return }
        #expect(RuntimePaths.socketPath == RuntimePaths.socketPath(for: .dev))
        #expect(AgentSessionStore.defaultURL().path.contains("/SwitchStationDev/"))
        #expect(ProjectRegistryStore.defaultURL.path.contains("/SwitchStationDev/"))
    }

    // MARK: hook identity

    @Test func commandsCarryTheirChannel() {
        #expect(HookConfigEditor.command(executable: stableExe, provider: .claude) == "'\(stableExe)' --provider claude")
        #expect(HookConfigEditor.command(executable: devExe, provider: .codex, channel: .dev)
                == "'\(devExe)' --provider codex --channel dev")
        #expect(HookConfigEditor.channel(ofCommand: "'\(stableExe)' --provider claude") == .stable)
        #expect(HookConfigEditor.channel(ofCommand: "'\(devExe)' --provider claude --channel dev") == .dev)
        #expect(HookConfigEditor.channel(ofCommand: "/opt/SwitchStationHook --provider codex --channel dev") == .dev)
        // Hooks from before the renames are stable (they were installed by the shipped app).
        #expect(HookConfigEditor.channel(ofCommand: "'/Applications/Sidepulse.app/Contents/MacOS/SidepulseHook' --provider codex") == .stable)
        // A path that merely contains the words is not a channel mark.
        #expect(HookConfigEditor.channel(ofCommand: "'/x/--channel dev/SwitchStationHook' --provider claude") == .stable)
        #expect(HookConfigEditor.channel(ofCommand: "'\(devExe)' --provider claude --channel beta") == nil)
        #expect(HookConfigEditor.channel(ofCommand: "echo SwitchStationHook --channel dev") == nil)
        #expect(!HookConfigEditor.isOwned("'\(devExe)' --provider claude --channel dev"))
        #expect(HookConfigEditor.isOwned("'\(devExe)' --provider claude --channel dev", channel: .dev))
        #expect(!HookConfigEditor.isOwned("'\(stableExe)' --provider claude", channel: .dev))
    }

    @Test(arguments: AgentProvider.allCases)
    func devInstallLeavesTheStableHookAlone(_ provider: AgentProvider) throws {
        try manager(.stable, provider).install()
        let stableOnly = try commands(provider)
        try manager(.dev, provider).install()
        let both = try commands(provider)
        #expect(both.filter { stableOnly.contains($0) }.count == HookConfigEditor.events.count)  // stable kept, unchanged
        #expect(both.filter { $0.hasSuffix("--channel dev") }.count == HookConfigEditor.events.count)
        #expect(manager(.stable, provider).status() == .installed)
        #expect(manager(.dev, provider).status() == .installed)
        // Repair of either side is idempotent and keeps the other.
        try manager(.dev, provider).install()
        try manager(.stable, provider).install()
        #expect(try commands(provider).count == 2 * HookConfigEditor.events.count)
    }

    @Test func eachUninstallRemovesOnlyItsOwnChannel() throws {
        try manager(.stable).install()
        try manager(.dev).install()
        try manager(.dev).uninstall()
        #expect(manager(.stable).status() == .installed)
        #expect(manager(.dev).status() == .notInstalled)
        #expect(try commands().allSatisfy { !$0.contains("--channel") })
        try manager(.dev).install()
        try manager(.stable).uninstall()
        #expect(manager(.stable).status() == .notInstalled)
        #expect(manager(.dev).status() == .installed)
        #expect(try commands().allSatisfy { $0.hasSuffix("--channel dev") })
    }

    @Test func devUninstallWithOnlyStableInstalledWritesNothing() throws {
        try manager(.stable).install()
        let before = try Data(contentsOf: manager(.stable).configURL)
        #expect(try manager(.dev).uninstall() == nil)  // no backup, no write
        #expect(try Data(contentsOf: manager(.stable).configURL) == before)
        #expect(manager(.dev).status() == .notInstalled)
    }

    @Test func codexTrustCountsOnlyItsChannel() throws {
        try manager(.stable, .codex).install()
        try manager(.dev, .codex).install()
        let data = try Data(contentsOf: manager(.stable, .codex).configURL)
        let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let path = manager(.stable, .codex).configURL.path
        let stableKeys = CodexHookTrust.keys(hooksPath: path, hooksRoot: root)
        let devKeys = CodexHookTrust.keys(hooksPath: path, hooksRoot: root, channel: .dev)
        #expect(stableKeys.count == HookConfigEditor.events.count)
        #expect(devKeys.count == HookConfigEditor.events.count)
        #expect(Set(stableKeys).isDisjoint(with: devKeys))
    }

    // MARK: one socket owner

    @Test func aRefusedSecondRailLeavesTheLiveSocket() throws {
        let path = "/tmp/ss-own-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock"
        defer { unlink(path + ".lock") }
        let first = UnixSocketServer(path: path, onPacket: { _ in })
        try first.start()
        defer { first.stop() }
        let second = UnixSocketServer(path: path, onPacket: { _ in })
        #expect(throws: SocketError.alreadyRunning) { try second.start() }
        second.stop()  // the quitting instance's applicationWillTerminate
        #expect(UnixSocketClient.isListening(at: path))
    }

    @Test func aHeldLockRefusesEvenWithoutASocket() throws {
        // Two instances starting together: whoever holds the lock binds, the other stops before unlinking.
        let path = "/tmp/ss-own-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock"
        defer { unlink(path + ".lock") }
        let lock = try #require(SocketOwnerLock.acquire(socketPath: path))
        let server = UnixSocketServer(path: path, onPacket: { _ in })
        #expect(throws: SocketError.alreadyRunning) { try server.start() }
        lock.release()
        try server.start()
        #expect(UnixSocketClient.isListening(at: path))
        server.stop()
    }

    @Test func devAndStableSocketsListenSideBySide() throws {
        // Same layout as the two channels (`<base>/SwitchStation/runtime.sock`, `<base>/SwitchStationDev/runtime.sock`).
        let base = "/tmp/ss-ch-\(UInt32.random(in: 0...UInt32.max))"
        defer { try? FileManager.default.removeItem(atPath: base) }
        let stable = UnixSocketServer(path: base + "/SwitchStation/runtime.sock", onPacket: { _ in })
        let dev = UnixSocketServer(path: base + "/SwitchStationDev/runtime.sock", onPacket: { _ in })
        try stable.start()
        try dev.start()
        #expect(UnixSocketClient.isListening(at: base + "/SwitchStation/runtime.sock"))
        #expect(UnixSocketClient.isListening(at: base + "/SwitchStationDev/runtime.sock"))
        dev.stop()
        #expect(UnixSocketClient.isListening(at: base + "/SwitchStation/runtime.sock"))
        stable.stop()
    }
}
