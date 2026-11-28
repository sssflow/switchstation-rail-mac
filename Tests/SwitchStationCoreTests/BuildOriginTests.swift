import Foundation
import Testing
@testable import SwitchStationCore

/// Batch 124 (U10 `HDt59` / `jM2IK` / `VJdwT`, rules `kSl9B`): the ABOUT origin row.
@Suite("Build origin (Batch 124)")
struct BuildOriginTests {
    let commit = "a1b2c3d000000000000000000000000000000000"
    let team = "ABCDE12345"
    var source: Data {
        Data(#"{"export_schema":"switchstation.oss-export/1","rail_source_commit":"\#(commit)","kit_source_commit":"1111111000000000000000000000000000000000","exporter_version":"1.0.0"}"#.utf8)
    }

    @Test func officialNeedsSourceFileAndMatchingTeam() {
        let origin = BuildOrigin.resolve(channel: .stable, ossSource: source, signingTeamID: team, officialTeamID: team)
        #expect(origin == .official(commit: commit))
        #expect(origin.title() == "Built from a1b2c3d · Official build")
        #expect(origin.detail(publisher: "SSS Flow") == "Signed by SSS Flow, built from the public source.")
        #expect(origin.commit == commit)
    }

    @Test func signatureMismatchOrMissingIsCommunity() {
        for signing in ["ZZZZZ99999", nil] as [String?] {
            let origin = BuildOrigin.resolve(channel: .stable, ossSource: source, signingTeamID: signing, officialTeamID: team)
            #expect(origin == .community(commit: commit))
            #expect(origin.title() == "Community build")
            #expect(origin.detail(publisher: "SSS Flow")
                    == "Built from a1b2c3d, not signed by SSS Flow. Works with Workspace the same way.")
        }
    }

    @Test func noOfficialTeamYetIsAlwaysCommunity() {
        // Before Batch 12 there is no official Developer ID: RailBranding.officialTeamID is nil.
        #expect(BuildOrigin.resolve(channel: .stable, ossSource: source, signingTeamID: team, officialTeamID: nil)
                == .community(commit: commit))
        #expect(BuildOrigin.resolve(channel: .stable, ossSource: source, signingTeamID: "", officialTeamID: "")
                == .community(commit: commit))
    }

    @Test func noSourceFileIsCommunityFromLocalSource() {
        let origin = BuildOrigin.resolve(channel: .stable, ossSource: nil, signingTeamID: team, officialTeamID: team)
        #expect(origin == .community(commit: nil))
        #expect(origin.commit == nil)
        #expect(origin.detail(publisher: "SSS Flow") == "Built from local source. Works with Workspace the same way.")
    }

    @Test func malformedOrForeignSourceFileCountsAsAbsent() {
        let bad = [
            #"{"export_schema":"other/1","rail_source_commit":"a1b2c3da65b7"}"#,
            #"{"export_schema":"switchstation.oss-export/1","rail_source_commit":"not-a-commit"}"#,
            #"{"export_schema":"switchstation.oss-export/1","rail_source_commit":"84d"}"#,
            #"{"export_schema":"switchstation.oss-export/1"}"#,
            "not json",
        ]
        for text in bad {
            #expect(BuildOrigin.resolve(channel: .stable, ossSource: Data(text.utf8), signingTeamID: team, officialTeamID: team)
                    == .community(commit: nil))
        }
    }

    @Test func devBuildShowsTheDevRowInstead() {
        let origin = BuildOrigin.resolve(channel: .dev, ossSource: source, signingTeamID: team, officialTeamID: team)
        #expect(origin == .development(line: "Development build · data in SwitchStationDev"))
        #expect(origin.title() == "Development build · data in SwitchStationDev")
        #expect(origin.detail(publisher: "SSS Flow")
                == "Its own hook, sockets, preferences and log: the installed Rail is not touched.")
        #expect(origin.commit == nil)
    }
}
