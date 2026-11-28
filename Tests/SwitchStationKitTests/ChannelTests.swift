import Foundation
import Testing
@testable import SwitchStationKit

/// ADR-075 / `technical.md` TT21.5: a dev build never shares data, sockets, preferences, log or Keychain entries
/// with the installed (stable) apps.
@Suite("Dev / stable channel (Batch 123)")
struct ChannelTests {
    @Test func devIsTheDefault() {
        #expect(SwitchStationChannel.resolve(environment: [:], infoDictionary: nil) == .dev)
        #expect(SwitchStationChannel.resolve(environment: [:], infoDictionary: ["CFBundleIdentifier": "x"]) == .dev)
        // Unknown values never turn a build stable.
        #expect(SwitchStationChannel.resolve(environment: ["SWITCHSTATION_CHANNEL": "production"],
                                             infoDictionary: ["SwitchStationChannel": "release"]) == .dev)
    }

    @Test func stableComesFromTheBundleFlagOrTheEnvironment() {
        #expect(SwitchStationChannel.resolve(environment: [:], infoDictionary: ["SwitchStationChannel": "stable"]) == .stable)
        #expect(SwitchStationChannel.resolve(environment: ["SWITCHSTATION_CHANNEL": "stable"], infoDictionary: nil) == .stable)
        // The environment wins: a release bundle can be started on the dev namespace on purpose.
        #expect(SwitchStationChannel.resolve(environment: ["SWITCHSTATION_CHANNEL": "dev"],
                                             infoDictionary: ["SwitchStationChannel": "stable"]) == .dev)
    }

    @Test func testsRunOnTheDevChannel() {
        // `swift test` has no bundle flag: nothing a test touches by default is the installed apps' data.
        if ProcessInfo.processInfo.environment["SWITCHSTATION_CHANNEL"] == nil {
            #expect(SwitchStationChannel.current == .dev)
            #expect(SwitchStationPaths.supportDirectory.lastPathComponent == "SwitchStationDev")
        }
    }

    @Test func stableKeepsTheFoldersItAlwaysHad() {
        #expect(SwitchStationPaths.supportDirectory(for: .stable).lastPathComponent == "SwitchStation")
        #expect(SwitchStationPaths.logDirectory(for: .stable).path.hasSuffix("/Library/Logs/SwitchStation"))
        #expect(IPCPaths.core(for: .stable).hasSuffix("/Application Support/SwitchStation/ipc/core.sock"))
        #expect(SwitchStationChannel.stable.keychainService("com.sssflow.switchstation.commerce") == "com.sssflow.switchstation.commerce")
        #expect(SwitchStationChannel.stable.defaultsSuiteName(app: "rail") == nil)
        #expect(SwitchStationChannel.stable.aboutLine == nil)
    }

    @Test func devPathsNeverEqualStablePaths() {
        let s = SwitchStationChannel.stable, d = SwitchStationChannel.dev
        #expect(SwitchStationPaths.supportDirectory(for: d).lastPathComponent == "SwitchStationDev")
        #expect(SwitchStationPaths.supportDirectory(for: d) != SwitchStationPaths.supportDirectory(for: s))
        #expect(SwitchStationPaths.logDirectory(for: d).path.hasSuffix("/Library/Logs/SwitchStationDev"))
        #expect(SwitchStationPaths.logDirectory(for: d) != SwitchStationPaths.logDirectory(for: s))
        #expect(IPCPaths.core(for: d) != IPCPaths.core(for: s))
        #expect(IPCPaths.terminal(for: d) != IPCPaths.terminal(for: s))
        #expect(IPCPaths.core(for: d).contains("/SwitchStationDev/ipc/"))
        for base in ["com.sssflow.switchstation.commerce", "com.sssflow.switchstation.installation",
                     "com.sssflow.switchstation.remote", "com.sssflow.switchstation.owner-key"] {
            #expect(d.keychainService(base) == base + ".dev")
        }
        #expect(d.defaultsSuiteName(app: "rail") == "com.sssflow.switchstation.rail.dev")
        #expect(d.defaultsSuiteName(app: "workspace") == "com.sssflow.switchstation.workspace.dev")
        #expect(d.aboutLine == "Development build · data in SwitchStationDev")
    }

    @Test func devHandsItsChannelToTheAppItLaunches() {
        #expect(SwitchStationChannel.dev.launchEnvironment(["A": "1"]) == ["A": "1", "SWITCHSTATION_CHANNEL": "dev"])
        #expect(SwitchStationChannel.stable.launchEnvironment(["A": "1"]) == ["A": "1"])
    }

    @Test func socketOwnerLockHasOneHolder() throws {
        let dir = "/tmp/sol-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let first = try #require(SocketOwnerLock.acquire(socketPath: dir + "/s.sock"))
        #expect(SocketOwnerLock.acquire(socketPath: dir + "/s.sock") == nil)
        first.release()
        #expect(SocketOwnerLock.acquire(socketPath: dir + "/s.sock") != nil)
    }

    @Test func aRefusedListenerLeavesTheLiveSocketAlone() throws {
        let path = "/tmp/sol-\(UUID().uuidString.prefix(8))/s.sock"
        defer { try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let first = IPCListener<TerminalToCore>(path: path) { _ in }
        try first.start()
        defer { first.stop() }
        let second = IPCListener<TerminalToCore>(path: path) { _ in }
        #expect(throws: IPCSocketError.alreadyRunning) { try second.start() }
        second.stop()  // as a quitting second instance does
        #expect(IPCSender.isListening(at: path))
    }

    @Test func aDeadSocketIsReplaced() throws {
        let path = "/tmp/sol-\(UUID().uuidString.prefix(8))/s.sock"
        defer { try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let first = IPCListener<TerminalToCore>(path: path) { _ in }
        try first.start()
        first.stop()
        // A stale file nobody listens on (unclean exit): the next owner takes over.
        FileManager.default.createFile(atPath: path, contents: Data())
        let next = IPCListener<TerminalToCore>(path: path) { _ in }
        try next.start()
        defer { next.stop() }
        #expect(IPCSender.isListening(at: path))
    }
}
