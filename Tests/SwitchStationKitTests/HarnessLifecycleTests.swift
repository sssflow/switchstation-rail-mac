import Foundation
import Testing
@testable import SwitchStationKit

/// ADR-053 lifecycle fold, Swift port vs `session.py` (base 0.6.11): every case is the Python fold's own output.
@Suite struct HarnessLifecycleTests {
    @Test(arguments: lifecycleParityCases.map(\.name))
    func matchesSessionPyFold(name: String) throws {
        let c = try #require(lifecycleParityCases.first { $0.name == name })
        let s = HarnessLifecycle.fold(eventsJSONL: Data(c.jsonl.utf8), now: lifecycleParityT0.addingTimeInterval(c.nowOffset))
        #expect(s.phase.rawValue == c.phase)
        #expect(s.canCompact == c.canCompact)
        #expect(s.onboarded == c.onboarded)
        #expect(s.finalized == c.finalized)
        #expect(s.question == c.question)
    }

    @Test func readNeedsARecordAndAddsEndResult() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lc-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #expect(HarnessLifecycle.read(sessionsDir: dir, providerSessionID: "c-1") == nil)     // no Harness record
        try #"{"session_id":"c-1"}"#.write(to: dir.appendingPathComponent("c-1.json"), atomically: true, encoding: .utf8)
        #expect(HarnessLifecycle.read(sessionsDir: dir, providerSessionID: "c-1")?.phase == .unknown)
        try #"{"v":1,"ts":"2026-11-17T10:00:00+00:00","event":"finalization_completed"}"#
            .write(to: dir.appendingPathComponent("c-1.events.jsonl"), atomically: true, encoding: .utf8)
        try #"{"v":1,"status":"completed","commits":[{"repo":".","sha":"abc1234"},{"repo":"x","sha":"def5678"}],"push":"pushed"}"#
            .write(to: dir.appendingPathComponent("c-1.end.json"), atomically: true, encoding: .utf8)
        let s = try #require(HarnessLifecycle.read(sessionsDir: dir, providerSessionID: "c-1"))
        #expect(s.phase == .finalized && s.canCompact)
        #expect(s.commits == 2 && s.push == "pushed")
        #expect(HarnessLifecycle.read(sessionsDir: dir, providerSessionID: "../c-1") == nil)
    }

    @Test func nonCodeValuesAreDropped() {
        let s = HarnessLifecycle.fold(eventsJSONL: Data(#"{"event":"finalization_needs_owner","question":"Push to /Users/me?"}"#.utf8))
        #expect(s.phase == .finalizationNeedsOwner)
        #expect(s.question == nil)
    }
}
