import Foundation

/// IDEs a project can be opened in (T-EXT-01..03) - shared by the Rail (U06/U07 "Open in") and the Terminal header. Found by bundle identifier, so a renamed or moved app
/// still counts; the first identifier that is installed wins (Antigravity IDE before the older Antigravity app - owner 2026-10-25).
public struct ExternalIDE: Equatable, Sendable {
    public let name: String
    public let bundleIDs: [String]
    /// The Preferred Host this IDE stands for, if any (`SwitchStationProject.preferredHost`).
    public let host: PreferredHost?

    public static let all: [ExternalIDE] = [
        ExternalIDE(name: "Cursor", bundleIDs: ["com.todesktop.230313mzl4w4u92"], host: .cursor),
        ExternalIDE(name: "VS Code", bundleIDs: ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"], host: .vscode),
        ExternalIDE(name: "Antigravity", bundleIDs: ["com.google.antigravity-ide", "com.google.antigravity"], host: .antigravity),
        ExternalIDE(name: "Zed", bundleIDs: ["dev.zed.Zed"], host: nil),
    ]

    /// Installed IDEs in menu order, each with the app to launch.
    public static func installed(lookup: (String) -> URL?) -> [(ide: ExternalIDE, app: URL)] {
        all.compactMap { ide in ide.bundleIDs.lazy.compactMap(lookup).first.map { (ide, $0) } }
    }

    /// The header button's direct target: the preferred host when it is an installed IDE, else nil ("Open in…").
    public static func preferred(_ host: PreferredHost, among installed: [(ide: ExternalIDE, app: URL)]) -> (ide: ExternalIDE, app: URL)? {
        installed.first { $0.ide.host == host }
    }
}

