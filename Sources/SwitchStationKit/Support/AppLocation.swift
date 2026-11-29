import Foundation

/// Where a running app bundle sits (Batch 12b, U05 §4rel / U14 §7rel R-REL-1). An app opened from the disk image,
/// from Downloads or under App Translocation runs from a path that goes away (eject) or changes every launch, so
/// hooks or Rail's link to Workspace would point at nothing. Pure: the UI lives in `MoveToApplications`.
public enum AppLocation: Equatable, Sendable {
    /// `/Applications` or `~/Applications`.
    case installed
    /// A mounted volume (`/Volumes/...`): the disk image, most likely.
    case diskImage
    /// Gatekeeper's random read-only copy of a quarantined app (`.../AppTranslocation/...`).
    case translocated
    /// `~/Downloads`.
    case downloads
    /// Anywhere else (a folder the user picked, a build tree): left alone.
    case elsewhere
    /// Not an `.app` bundle (`swift run`, tests).
    case notBundled

    public static func of(bundlePath: String, home: String = NSHomeDirectory()) -> AppLocation {
        let path = (bundlePath as NSString).standardizingPath
        guard path.hasSuffix(".app") else { return .notBundled }
        if path.contains("/AppTranslocation/") { return .translocated }
        if path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/") { return .installed }
        if path.hasPrefix("/Volumes/") { return .diskImage }
        if path.hasPrefix(home + "/Downloads/") { return .downloads }
        return .elsewhere
    }

    /// Ask to move to Applications (R-REL-1).
    public var needsMove: Bool { self == .diskImage || self == .translocated || self == .downloads }

    /// "is running from the disk image" / "from Downloads" (R-REL-2). A translocated copy came from either; the
    /// disk image is the common case.
    public var runningFrom: String { self == .downloads ? "Downloads" : "the disk image" }
}
