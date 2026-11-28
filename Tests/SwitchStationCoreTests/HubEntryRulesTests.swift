import Testing
@testable import SwitchStationCore

@Suite("Hub entry (T-HUB-07, T-HUB-09)")
struct HubEntryRulesTests {
    @Test func railShowsHubOnlyInProjectModeWithWorkspaceInstalled() {
        #expect(HubEntryRules.showsOnRail(workspaceInstalled: true, displayMode: .project))
        #expect(!HubEntryRules.showsOnRail(workspaceInstalled: true, displayMode: .state))
        #expect(!HubEntryRules.showsOnRail(workspaceInstalled: false, displayMode: .project))
        #expect(!HubEntryRules.showsOnRail(workspaceInstalled: false, displayMode: .state))
    }

    @Test func menuShowsOpenHubInEveryModeWhenInstalled() {
        #expect(HubEntryRules.showsInMenu(workspaceInstalled: true))
        #expect(!HubEntryRules.showsInMenu(workspaceInstalled: false))
    }
}
