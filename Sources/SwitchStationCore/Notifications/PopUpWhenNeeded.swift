import Foundation

/// ADR-087 Pop Up When Needed: a chosen project's session that turns Done or Waiting for you comes to the front instead of
/// posting a banner (voice still speaks). Same window rules as Super Focus Am. 1; weaker than Super Focus (a running
/// focus decides first).
public enum PopUpMode: String, CaseIterable, Sendable {
    case off, chosen, all
}

public enum PopUpWhenNeeded {
    /// The pop waits for the keyboard to be quiet this long, so a window never jumps in while the owner types.
    public static let typingQuiet: TimeInterval = 1.5
    /// Waiting longer than this for a quiet keyboard: a banner instead.
    public static let maxWait: TimeInterval = 10

    /// The project pops up: every project with All, the chosen ones with Chosen, none with Off.
    public static func applies(mode: PopUpMode, projectKey: String?, chosen: [String]) -> Bool {
        switch mode {
        case .off: false
        case .all: projectKey != nil
        case .chosen: projectKey.map(chosen.contains) ?? false
        }
    }

    /// The tile's mark shows only with Chosen (with All every project would carry it).
    public static func showsMark(mode: PopUpMode, projectKey: String?, chosen: [String]) -> Bool {
        mode == .chosen && applies(mode: mode, projectKey: projectKey, chosen: chosen)
    }
}

extension AppPreferences {
    private static let popUpModeKey = "popUpMode"
    private static let popUpProjectsKey = "popUpProjects"

    /// Settings › NOTIFICATIONS › Pop up when needed. Default: Chosen (nothing pops until a project is chosen).
    public var popUpMode: PopUpMode {
        get { defaults.string(forKey: Self.popUpModeKey).flatMap(PopUpMode.init(rawValue:)) ?? .chosen }
        set { defaults.set(newValue.rawValue, forKey: Self.popUpModeKey) }
    }

    /// Project keys chosen from their context menu.
    public var popUpProjects: [String] {
        get { defaults.stringArray(forKey: Self.popUpProjectsKey) ?? [] }
        set { defaults.set(newValue, forKey: Self.popUpProjectsKey) }
    }
}
