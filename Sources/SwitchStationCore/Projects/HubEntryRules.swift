/// Where the Rail offers SwitchStation Hub (ADR-024; U06 R-HUB-D1, U08 R-HUB-E2, U05 R-HUB-M1).
public enum HubEntryRules {
    /// Hub entry on the Rail: the first item of the Projects area, so project mode only - and never a dead
    /// action, so only when SwitchStation Workspace is installed.
    public static func showsOnRail(workspaceInstalled: Bool, displayMode: RailDisplayMode) -> Bool {
        workspaceInstalled && displayMode == .project
    }

    /// "Open Hub" in the menu bar menu: every display mode, Workspace installed.
    public static func showsInMenu(workspaceInstalled: Bool) -> Bool { workspaceInstalled }
}
