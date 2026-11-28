import Foundation

/// Links both apps show for the family (release audit 2026-11-27).
public enum SwitchStationLinks {
    /// Flip when SwitchStation Remote is public on Google Play. Until then its rows open the site's Remote section,
    /// because the Play listing answers 404 while the app is in a closed test.
    public static let remotePublished = false

    public static let googlePlay = URL(string: "https://play.google.com/store/apps/details?id=com.sssflow.switchstation.remote")!
    public static let remoteOnSite = URL(string: "https://switchstation.sssflow.com/#remote")!

    public static var remote: URL { remotePublished ? googlePlay : remoteOnSite }
    /// The link word on a family row: "Google Play" once published, else "Website".
    public static var remoteLinkTitle: String { remotePublished ? "Google Play" : "Website" }
}
