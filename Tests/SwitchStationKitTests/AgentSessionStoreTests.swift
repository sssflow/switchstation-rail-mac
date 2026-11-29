import Foundation
import Testing
@testable import SwitchStationKit

private func storeURL() -> URL { asTempDir().appendingPathComponent("agent-sessions.json") }

private func sample() -> (AgentSessionRegistry, SwitchStationSessionID, UUID) {
    var r = AgentSessionRegistry()
    let col = UUID()
    let id = r.start("c-1", terminal: col, pid: 1)
    r.start("c-2", source: .clear, terminal: col, pid: 1, 5)
    r.apply(.bindMission(id, MissionBinding(missionID: "M-001", role: .worker, taskID: "T-2")))
    r.apply(.resumeIntent(terminalID: UUID(), provider: .codex, providerSessionID: "x-1", at: asAt(6)))
    return (r, id, col)
}

@Suite struct StoreDurability {
    @Test func roundTripKeepsEverythingDurable() throws {
        let url = storeURL()
        let (r, id, col) = sample()
        try AgentSessionStore.Writer.acquire(url).save(r)
        let (back, outcome) = try AgentSessionStore.read(url)
        #expect(outcome == .loaded)
        #expect(back.records == r.records)
        #expect(back.resumeIntents == r.resumeIntents)
        #expect(back.session(provider: .claude, providerSessionID: "c-1")?.id == id)
        #expect(back.openSession(inTerminal: col)?.id == id)
        // Transient state is not persisted.
        #expect(back.runtime.isEmpty)
    }

    /// A provider this build does not know (a newer Rail adapter, ADR-077) reads as `other`; the registry and
    /// its ids survive instead of the file being treated as corrupt.
    @Test func unknownProviderReadsAsOther() throws {
        let url = storeURL()
        let (r, id, _) = sample()
        try AgentSessionStore.Writer.acquire(url).save(r)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("\"claude\""))
        try text.replacingOccurrences(of: "\"claude\"", with: "\"gemini\"").write(to: url, atomically: true, encoding: .utf8)
        let (back, outcome) = try AgentSessionStore.read(url)
        #expect(outcome == .loaded)
        #expect(back.records.count == r.records.count)
        #expect(back.records[id]?.provider == .other)
        let wire = try JSONDecoder().decode([AgentSessionProvider].self, from: Data(#"["codex","gemini"]"#.utf8))
        #expect(wire == [.codex, .other])
    }

    @Test func filePermissionsAndPrivacy() throws {
        let url = storeURL()
        let w = try AgentSessionStore.Writer.acquire(url)
        try w.save(sample().0)
        try w.save(sample().0)
        for u in [url, w.backupURL] {
            let perms = try FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? Int
            #expect(perms == 0o600)
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("/Users/"))
        #expect(!text.contains(NSHomeDirectory()))
        let keys = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(Set(keys.keys) == ["version", "sessions", "resumeIntents"])
    }

    @Test func freshWhenMissing() throws {
        let (r, outcome) = try AgentSessionStore.read(storeURL())
        #expect(outcome == .fresh)
        #expect(r.records.isEmpty)
    }

    @Test func corruptMainRecoversFromBackup() throws {
        let url = storeURL()
        let w = try AgentSessionStore.Writer.acquire(url)
        let (r, id, _) = sample()
        try w.save(r)
        try w.save(r)                           // second save moves the first to .bak
        try Data("{\"version\":1,\"sess".utf8).write(to: url)   // torn / corrupt main file
        #expect(try AgentSessionStore.read(url).1 == .recoveredFromBackup)
        let (back, outcome) = try w.load()
        #expect(outcome == .recoveredFromBackup)
        #expect(back.session(id) != nil)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(leftovers.contains { $0.contains(".corrupt-") })
        try w.save(back)
        #expect(try AgentSessionStore.read(url).1 == .loaded)
    }

    @Test func bothCorruptQuarantinesAndStartsEmpty() throws {
        let url = storeURL()
        let w = try AgentSessionStore.Writer.acquire(url)
        try w.save(sample().0)
        try w.save(sample().0)
        try Data("garbage".utf8).write(to: url)
        try Data("garbage".utf8).write(to: w.backupURL)
        let (back, outcome) = try w.load()
        #expect(outcome == .corrupt)
        #expect(back.records.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(names.filter { $0.contains(".corrupt-") }.count == 2)
        try w.save(back)
        #expect(try AgentSessionStore.read(url).1 == .loaded)
    }

    @Test func crashBetweenRenamesFallsBackToBackup() throws {
        let url = storeURL()
        let w = try AgentSessionStore.Writer.acquire(url)
        let (r, id, _) = sample()
        try w.save(r)
        // Simulate a crash after "main → .bak" and before "tmp → main".
        #expect(rename(url.path, w.backupURL.path) == 0)
        let (back, outcome) = try AgentSessionStore.read(url)
        #expect(outcome == .recoveredFromBackup)
        #expect(back.session(id) != nil)
    }

    @Test func leftoverTempFromCrashIsIgnored() throws {
        let url = storeURL()
        let w = try AgentSessionStore.Writer.acquire(url)
        let (r, id, _) = sample()
        try w.save(r)
        try Data("half-written".utf8).write(to: url.appendingPathExtension("tmp"))
        let (back, outcome) = try w.load()
        #expect(outcome == .loaded)
        #expect(back.session(id) != nil)
        try w.save(back)                         // replaces the stale temp
        #expect(try AgentSessionStore.read(url).1 == .loaded)
    }

    @Test func newerSchemaIsNeverOverwritten() throws {
        let url = storeURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let future = Data(#"{"version":2,"sessions":[],"resumeIntents":{},"x":1}"#.utf8)
        try future.write(to: url)
        let w = try AgentSessionStore.Writer.acquire(url)
        #expect(throws: AgentSessionStore.StoreError.unsupportedVersion(2)) { try AgentSessionStore.read(url) }
        #expect(throws: AgentSessionStore.StoreError.unsupportedVersion(2)) { try w.load() }
        #expect(throws: AgentSessionStore.StoreError.unsupportedVersion(2)) { try w.save(AgentSessionRegistry()) }
        #expect(try Data(contentsOf: url) == future)
    }

    @Test func singleWriterLease() throws {
        let url = storeURL()
        let a = try AgentSessionStore.Writer.acquire(url)
        #expect(throws: AgentSessionStore.StoreError.ownedByAnotherProcess) { try AgentSessionStore.Writer.acquire(url) }
        try a.save(sample().0)
        #expect(try AgentSessionStore.read(url).1 == .loaded)   // readers never need the lease
        a.release()
        _ = try AgentSessionStore.Writer.acquire(url)
    }

    @Test func ownerKeepsTransientStateAcrossSaves() throws {
        // The owner keeps the registry in memory: the pid rule and attention survive saves (review F4).
        let w = try AgentSessionStore.Writer.acquire(storeURL())
        var r = AgentSessionRegistry()
        let col = UUID()
        let id = r.start("c-1", terminal: col, pid: 100)
        try w.save(r)
        r.apply(.attention(provider: .claude, providerSessionID: "c-1", .needsFeedback))
        try w.save(r)
        #expect(r.start("c-2", source: .unknown, terminal: col, pid: 100, 5) == id)
        #expect(r.runtime[id]?.attention == .needsFeedback)
    }
}

// The SIGKILL crash test lives with the spike S1 prototype (needs its writer executable).
@Suite struct CrashRestart {
    /// Restart = new process, new registry instance: ids and bindings come back from disk.
    @Test func restartKeepsIDs() throws {
        let url = storeURL()
        let (r, id, _) = sample()
        try AgentSessionStore.Writer.acquire(url).save(r)
        let (back, _) = try AgentSessionStore.read(url)
        #expect(back.session(provider: .claude, providerSessionID: "c-2")?.id == id)
        #expect(back.session(id)?.missionBinding?.taskID == "T-2")
    }
}
