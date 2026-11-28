import Foundation
import SwitchStationKit

/// Where this Rail build comes from, for one row of Settings › ABOUT (Batch 124, `delivery.md` T.45.2a, U10
/// `HDt59` / `jM2IK` / `VJdwT`, rules `kSl9B`). Display only: it never changes what the Rail does or how it talks to
/// Workspace (ADR-073), and finding it out makes no network call.
public enum BuildOrigin: Equatable, Sendable {
    /// `OSS_SOURCE.json` in the bundle and the code signed by the official Team ID.
    case official(commit: String)
    /// Anything else: a fork, a build from the public tree, a local checkout (`commit` nil).
    case community(commit: String?)
    /// A build without the stable flag (ADR-075): the dev row takes the origin row's place.
    case development(line: String)

    /// Decides the row. `ossSource`: the bundled `OSS_SOURCE.json`, if any. `signingTeamID`: the Team ID of the
    /// running code's valid signature (nil when unsigned, ad-hoc or invalid). `officialTeamID`: nil until the
    /// official Developer ID exists (Batch 12), so every build is Community until then.
    public static func resolve(channel: SwitchStationChannel, ossSource: Data?, signingTeamID: String?,
                               officialTeamID: String?) -> BuildOrigin {
        if let line = channel.aboutLine { return .development(line: line) }
        let commit = ossSource.flatMap(OSSSource.init(data:))?.railSourceCommit
        if let commit, let official = officialTeamID, !official.isEmpty, signingTeamID == official {
            return .official(commit: commit)
        }
        return .community(commit: commit)
    }

    /// The source commit a "View Commit" link opens (only shown once the public repo exists).
    public var commit: String? {
        switch self {
        case .official(let commit): commit
        case .community(let commit): commit
        case .development: nil
        }
    }

    public func title() -> String {
        switch self {
        case .official(let commit): "Built from \(Self.short(commit)) · Official build"
        case .community: "Community build"
        case .development(let line): line
        }
    }

    /// `publisher`: who signs official builds (`RailBranding.publisher`).
    public func detail(publisher: String) -> String {
        switch self {
        case .official: "Signed by \(publisher), built from the public source."
        case .community(let commit?): "Built from \(Self.short(commit)), not signed by \(publisher). Works with Workspace the same way."
        case .community(nil): "Built from local source. Works with Workspace the same way."
        case .development: "Its own hook, sockets, preferences and log: the installed Rail is not touched."
        }
    }

    static func short(_ commit: String) -> String { String(commit.prefix(7)) }
}

/// The part of `OSS_SOURCE.json` (written by `scripts/export-oss-rail`) the Rail reads. Anything else in it is
/// ignored; a file of another schema or with a malformed commit counts as absent.
public struct OSSSource: Equatable, Sendable {
    public static let schema = "switchstation.oss-export/1"
    public let railSourceCommit: String

    public init?(data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["export_schema"] as? String == Self.schema,
              let commit = object["rail_source_commit"] as? String,
              (7...64).contains(commit.count), commit.allSatisfy(\.isHexDigit)
        else { return nil }
        railSourceCommit = commit.lowercased()
    }
}
