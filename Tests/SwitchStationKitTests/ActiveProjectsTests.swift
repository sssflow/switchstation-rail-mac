import Foundation
import Testing
@testable import SwitchStationKit

/// Batch 58 (T-PRC-09): Free keeps 3 projects active, nothing deleted.
@Suite("Active projects")
struct ActiveProjectsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func project(_ name: String) -> SwitchStationProject {
        SwitchStationProject(name: name, rootPath: "/tmp/\(name)")
    }

    @Test func theThreeMostRecentAreActive() {
        let ps = ["a", "b", "c", "d", "e"].map(project)
        let used: [UUID: Date] = [ps[0].id: now, ps[1].id: now - 10, ps[2].id: now - 20, ps[3].id: now - 30]
        let active = ActiveProjects.resolve(ps, cap: 3, lastUsed: { used[$0] })
        #expect(active == Set([ps[0].id, ps[1].id, ps[2].id]))
        #expect(ActiveProjects.resolve(ps, cap: nil, lastUsed: { used[$0] }).count == 5)
        #expect(ActiveProjects.activeList(ps, cap: 3, lastUsed: { used[$0] }).map(\.name) == ["a", "b", "c"])
    }

    @Test func activateSwapsWithTheChosenOne() {
        var ps = ["a", "b", "c", "d"].map(project)
        let used: [UUID: Date] = [ps[0].id: now, ps[1].id: now - 10, ps[2].id: now - 20, ps[3].id: now - 30]
        let changed = ActiveProjects.activate(ps[3], settingInactive: ps[0], now: now + 1)
        for c in changed { ps[ps.firstIndex { $0.id == c.id }!] = c }
        #expect(ActiveProjects.resolve(ps, cap: 3, lastUsed: { used[$0] }) == Set([ps[1].id, ps[2].id, ps[3].id]))
        #expect(ps[0].inactive && !ps[3].inactive)
    }

    @Test func newFieldsRoundTripAndOldFilesStillDecode() throws {
        var p = project("x")
        p.activatedAt = now
        p.inactive = true
        let back = try JSONDecoder().decode(SwitchStationProject.self, from: JSONEncoder().encode(p))
        #expect(back == p)
        let plain = try JSONEncoder().encode(project("y"))
        #expect(!String(decoding: plain, as: UTF8.self).contains("inactive"))
        let old = #"{"id":"\#(UUID().uuidString)","name":"o","rootPath":"/o","preferredHost":"cursor","monitorAgents":true}"#
        let decoded = try JSONDecoder().decode(SwitchStationProject.self, from: Data(old.utf8))
        #expect(!decoded.inactive && decoded.activatedAt == nil)
    }

    /// Smoke 2026-11-26: Activate (Batch 58) and Set Inactive (ADR-070) reach the registry through `upsert`.
    @Test func upsertKeepsActiveState() {
        var registry = ProjectRegistry()
        let added = registry.upsert(SwitchStationProject(name: "a", rootPath: "/a"))
        var edited = added
        edited.inactive = true
        #expect(registry.upsert(edited).inactive)
        edited.inactive = false
        edited.activatedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let back = registry.upsert(edited)
        #expect(!back.inactive && back.activatedAt == edited.activatedAt)
    }
}
