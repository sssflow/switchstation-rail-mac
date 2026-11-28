import Foundation
import Testing
@testable import SwitchStationCore

/// EVT-02 socket transport (integration) + FOUND-03 preferences.
@Suite("Socket", .serialized)
struct SocketTests {
    /// sun_path is limited to 104 bytes, so use a short /tmp path.
    func tempSocketPath() -> String { "/tmp/ar-test-\(getpid())-\(UInt32.random(in: 0...UInt32.max)).sock" }

    final class Inbox: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Data] = []
        private var rejects: [String] = []
        func add(_ d: Data) { lock.lock(); items.append(d); lock.unlock() }
        func reject(_ r: String) { lock.lock(); rejects.append(r); lock.unlock() }
        var packets: [Data] { lock.lock(); defer { lock.unlock() }; return items }
        var rejected: [String] { lock.lock(); defer { lock.unlock() }; return rejects }
    }

    func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func roundTripThroughSocket() async throws {
        let path = tempSocketPath()
        let inbox = Inbox()
        let server = UnixSocketServer(path: path, onPacket: inbox.add, onReject: inbox.reject)
        try server.start()
        defer { server.stop() }

        var mode = stat()
        #expect(stat(path, &mode) == 0)
        #expect(mode.st_mode & 0o777 == 0o600)

        let event = AgentEvent(provider: .codex, eventType: .stop, sessionId: "abc", cwd: "/p",
                               timestamp: Fixture.t0, timestampMs: 1)
        let sent = UnixSocketClient.send(try PacketCodec.encode(event), to: path)
        #expect((try? sent.get()) != nil)
        await waitUntil { !inbox.packets.isEmpty }
        let received = try #require(inbox.packets.first)
        #expect(try PacketCodec.decode(received) == event)
    }

    @Test func oversizedPacketRejected() async throws {
        let path = tempSocketPath()
        let inbox = Inbox()
        let server = UnixSocketServer(path: path, onPacket: inbox.add, onReject: inbox.reject)
        try server.start()
        defer { server.stop() }
        _ = UnixSocketClient.send(Data(repeating: 0x61, count: 20_000), to: path)
        await waitUntil { !inbox.rejected.isEmpty }
        #expect(inbox.packets.isEmpty)
        #expect(inbox.rejected == ["oversized packet"])
    }

    @Test func clientFailsFastWhenNoServer() {
        let start = Date()
        let result = UnixSocketClient.send(Data("x\n".utf8), to: tempSocketPath())
        #expect((try? result.get()) == nil)
        #expect(Date().timeIntervalSince(start) < 0.5)
    }

    @Test func secondInstanceDoesNotStealSocket() throws {
        let path = tempSocketPath()
        let first = UnixSocketServer(path: path, onPacket: { _ in })
        try first.start()
        defer { first.stop() }
        let second = UnixSocketServer(path: path, onPacket: { _ in })
        #expect(throws: SocketError.alreadyRunning) { try second.start() }
    }

    @Test func staleSocketFileIsReplacedAndRemovedOnStop() throws {
        let path = tempSocketPath()
        FileManager.default.createFile(atPath: path, contents: Data())  // leftover from a crash
        let server = UnixSocketServer(path: path, onPacket: { _ in })
        try server.start()
        #expect(UnixSocketClient.isListening(at: path))
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: path))
    }
}

@Suite("AppPreferences")
struct PreferencesTests {
    func freshDefaults() -> UserDefaults {
        let name = "ar-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func defaults() {
        let p = AppPreferences(defaults: freshDefaults())
        #expect(p.railVisible)
        #expect(p.lastRailDisplayState == .collapsed)
        #expect(p.launchDisplayState == .collapsed)
    }

    @Test func persistsAcrossInstances() {
        let d = freshDefaults()
        let p = AppPreferences(defaults: d)
        p.lastRailDisplayState = .expanded
        p.railVisible = false
        let reloaded = AppPreferences(defaults: d)
        #expect(reloaded.lastRailDisplayState == .expanded)
        #expect(reloaded.launchDisplayState == .hidden)
        reloaded.railVisible = true
        #expect(reloaded.launchDisplayState == .expanded)
    }

    @Test func hiddenIsNotStoredAsLastState() {
        let p = AppPreferences(defaults: freshDefaults())
        p.lastRailDisplayState = .expanded
        p.lastRailDisplayState = .hidden
        #expect(p.lastRailDisplayState == .expanded)
    }
}
