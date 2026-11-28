import AppKit

/// "About SwitchStation Rail / Workspace" (ABOUT-01, U05 §4l · U14): the standard macOS About panel - 
/// icon, name, version and build, © from Info.plist - with the website as one credits line. The link
/// opens in the default browser; the app makes no network call.
@MainActor
public enum AboutPanel {
    public static let website = URL(string: "https://switchstation.sssflow.com")!

    /// `website`: the app's own site (the Rail passes `RailBranding.website`, so a fork names its own). The credits
    /// line shows its host.
    public static func show(website: URL = AboutPanel.website) {
        // The Rail is an LSUIElement app: without this the panel opens behind the front app.
        NSApp.activate(ignoringOtherApps: true)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let credits = NSAttributedString(string: website.host ?? website.absoluteString, attributes: [
            .link: website,
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .paragraphStyle: style,
        ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
