import AppKit
import SwitchStationKit

/// Everything that names or links this app, in one file (`delivery.md` T.45.2a, Batch 124): the app name, website,
/// download / update / privacy / issue links, GitHub, the guide and the SwitchStation family rows in
/// Settings › ABOUT. A fork edits this file (plus `Resources/Info.plist` for the bundle id and the icons in
/// `Resources/`): the name "SwitchStation" and the icons are trademarks, not covered by Apache-2.0 (ADR-076,
/// `TRADEMARKS.md`). Every link only opens the browser when the user clicks: the Rail itself never connects to the
/// internet (`technical.md` TT21.6).
enum RailBranding {
    /// Shown in the menu bar menu, the Settings window title, alerts and accessibility labels.
    static let appName = "SwitchStation Rail"

    /// "Open source · Apache-2.0" + View on GitHub, the GitHub update and issue links: only once the public repo
    /// exists (Batch 126). Before that, updates and issues go to the site and email.
    static let isPublicSource = false

    static let website = URL(string: "https://switchstation.sssflow.com/")!
    static let download = URL(string: "https://switchstation.sssflow.com/#download")!
    static let privacy = URL(string: "https://switchstation.sssflow.com/privacy.html")!
    static let github = URL(string: "https://github.com/sssflow/switchstation-rail-mac")!
    static let supportEmail = "switchstation@sssflow.com"
    /// Check for Updates: the site's download section. Signed builds are published in a separate releases repo, not in
    /// this source repo, so its own Releases page stays empty.
    static var updates: URL { download }
    static var reportIssue: URL {
        isPublicSource ? github.appendingPathComponent("issues")
            : URL(string: "mailto:\(supportEmail)?subject=SwitchStation%20Rail")!
    }
    /// The ebook *Stop Babysitting Your Agents*, pay what you want (ADR-081 / 082 Am. 1, Rail only): the website's Guide
    /// section, which links to the checkout. `nil` hides the row.
    static let guide: URL? = URL(string: "https://switchstation.sssflow.com/?utm_source=rail&utm_medium=about&utm_campaign=guide#guide")

    /// Who signs official builds, named in the ABOUT origin row (Batch 124, `kSl9B`).
    static let publisher = "SSS Flow"
    /// Team ID of the official Developer ID signature (Batch 12, ADR-084): builds signed by another team show "Community build".
    /// A fork leaves it nil (or sets its own).
    static let officialTeamID: String? = "773Q7XAAR6"
    /// "View Commit" in the origin row: only once the public repo exists.
    static func commitURL(_ commit: String) -> URL? {
        isPublicSource ? github.appendingPathComponent("commit").appendingPathComponent(commit) : nil
    }

    /// The SwitchStation family in Settings › ABOUT (Batch 121a `F74v4D`): name + one line per app.
    enum Family {
        static let rail = (name: "Rail", line: "Know what needs you")
        static let workspace = (name: "Workspace", line: "Projects, terminals, prompts")
        static let remote = (name: "Remote", line: "Agents on your phone")
        static var remoteLink: URL { SwitchStationLinks.remote }
        static var remoteLinkTitle: String { SwitchStationLinks.remoteLinkTitle }
    }

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev" }

    /// Workspace's own icon when it is installed (local lookup by bundle id, no network), else nil.
    @MainActor static var workspaceIcon: NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: TerminalBridge.bundleIdentifier)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    static var remoteIcon: NSImage? {
        Bundle.main.url(forResource: "FamilyRemote", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    }
}
