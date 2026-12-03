import Foundation

/// Links both apps show for the family (release audit 2026-11-27).
public enum SwitchStationLinks {
    /// Flip when the Android app is public on Google Play (its listing answers 404 while in a closed test). The family
    /// rows already open the App Store (iPhone + iPad).
    public static let remotePublished = false

    public static let googlePlay = URL(string: "https://play.google.com/store/apps/details?id=com.sssflow.switchstation.remote")!
    public static let remoteOnSite = URL(string: "https://switchstation.sssflow.com/#remote")!
    /// SwitchStation Remote for iPhone + iPad, on the App Store since 2026-12-03 (claims v0.8); Android stays a beta.
    public static let appStore = URL(string: "https://apps.apple.com/app/switchstation-remote/id6841246235")!

    public static var remote: URL { appStore }
    /// The link word on a family row.
    public static var remoteLinkTitle: String { "App Store" }
}
