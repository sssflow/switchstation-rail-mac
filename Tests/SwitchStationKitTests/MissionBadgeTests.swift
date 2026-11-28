import Foundation
import Testing
@testable import SwitchStationKit

/// T-MIS-23 (U02 R-MSN-14): a Mission rides on its agent's column snapshot to the Rail - id + need only.
@Suite struct MissionBadgeTests {
    @Test func textNamesTheMissionAndWhatItNeeds() {
        #expect(MissionBadge(mission: "M-003", need: .decision).text == "Mission M-003 · needs your decision")
        #expect(MissionBadge(mission: "M-003", need: .acceptance).text == "Mission M-003 · ready for your acceptance")
        #expect(MissionBadge(mission: "M-005", need: .running, verified: 3, total: 7).text == "Mission M-005 · running · 3 / 7")
        #expect(MissionBadge(mission: "M-002", need: .accepted).text == "Mission M-002 · accepted")
        #expect(MissionBadge(mission: "M-003", need: .decision).needsOwner)
        #expect(!MissionBadge(mission: "M-003", need: .running).needsOwner)
    }

    @Test func olderSnapshotsDecodeWithoutAMissionAndUnknownNeedsStillAsk() throws {
        let id = UUID()
        let old = #"{"id":"\#(id.uuidString)","name":"Claude","state":"idle"}"#
        let snapshot = try JSONDecoder().decode(TerminalSnapshot.self, from: Data(old.utf8))
        #expect(snapshot.mission == nil)
        let newer = #"{"mission":"M-009","need":"something-new","verified":0,"total":0}"#
        #expect(try JSONDecoder().decode(MissionBadge.self, from: Data(newer.utf8)).need == .decision)
        let withBadge = TerminalSnapshot(id: id, name: "Claude", state: .agentWorking, mission: MissionBadge(mission: "M-001", need: .running))
        let round = try JSONDecoder().decode(TerminalSnapshot.self, from: JSONEncoder().encode(withBadge))
        #expect(round == withBadge)
    }
}
