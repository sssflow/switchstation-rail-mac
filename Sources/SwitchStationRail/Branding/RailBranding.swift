import AppKit
import SwitchStationKit

/// Everything that names or links this app, in one file (`delivery.md` T.45.2a, Batch 124): the app name, website,
/// download / update / privacy / issue links, GitHub, Buy me a coffee and the SwitchStation family rows in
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
    /// Check for Updates: GitHub Releases once public (D-OSS-011), the site's download section before.
    static var updates: URL { isPublicSource ? github.appendingPathComponent("releases") : download }
    static var reportIssue: URL {
        isPublicSource ? github.appendingPathComponent("issues")
            : URL(string: "mailto:\(supportEmail)?subject=SwitchStation%20Rail")!
    }
    /// Buy me a coffee (owner 2026-11-26, Rail only). `nil` hides the row until the owner's page link is set.
    static let coffee: URL? = nil

    /// Who signs official builds, named in the ABOUT origin row (Batch 124, `kSl9B`).
    static let publisher = "SSS Flow"
    /// Team ID of the official Developer ID signature. `nil` until Batch 12: every build shows "Community build".
    /// A fork leaves it nil (or sets its own).
    static let officialTeamID: String? = nil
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
