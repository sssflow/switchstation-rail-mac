import Foundation

/// What Rail can see for one provider (ADR-078, U04 R9). Shown in Integrations ("What Rail can see") and in the
/// public `SUPPORT.md`; a test keeps the two identical and every value must match what the adapter's tests cover.
public struct CapabilityProfile: Equatable, Sendable {
    public enum Item: String, CaseIterable, Sendable {
        case working, done, waitingForYou, backgroundTasks, windowReturn, workspaceColumn

        /// Row label (U04 R9-3).
        public var title: String {
            switch self {
            case .working: "Working"
            case .done: "Done"
            case .waitingForYou: "Waiting for you"
            case .backgroundTasks: "Background tasks"
            case .windowReturn: "Back to the session's window"
            case .workspaceColumn: "Back to the Workspace column"
            }
        }
    }

    public enum Support: String, Sendable {
        case reliable, partial, unavailable

        public var title: String {
            switch self {
            case .reliable: "Reliable"
            case .partial: "Partial"
            case .unavailable: "Not available"
            }
        }
    }

    public var support: [Item: Support]
    /// One sentence for every item that is not reliable (U04 R9-4).
    public var notes: [Item: String]

    public init(support: [Item: Support] = [:], notes: [Item: String] = [:]) {
        self.support = support
        self.notes = notes
    }

    /// Every item reliable unless listed.
    public static func reliable(except: [Item: (Support, String)] = [:]) -> CapabilityProfile {
        var p = CapabilityProfile()
        for item in Item.allCases { p.support[item] = except[item]?.0 ?? .reliable }
        for (item, value) in except { p.notes[item] = value.1 }
        return p
    }

    public subscript(_ item: Item) -> Support { support[item] ?? .unavailable }

    /// Full: Working, Done, Waiting for you and the way back to the session's window are reliable. Partial:
    /// Working and Done are. Basic: anything less (ADR-078).
    public var level: SupportLevel {
        let core: [Item] = [.working, .done, .waitingForYou, .windowReturn]
        if core.allSatisfy({ self[$0] == .reliable }) { return .full }
        if self[.working] == .reliable && self[.done] == .reliable { return .partial }
        return .basic
    }
}

public enum SupportLevel: String, Sendable {
    case full, partial, basic

    /// Badge text (U04 R9-1).
    public var title: String {
        switch self {
        case .full: "Full"
        case .partial: "Partial"
        case .basic: "Basic"
        }
    }

    /// Tooltip / `SUPPORT.md` sentence (U04 R9-2).
    public func meaning(agent: String) -> String {
        switch self {
        case .full: "Full support - Rail sees when \(agent) is working, done or waiting for you, and brings you back to the session."
        case .partial: "Partial support - Rail sees when \(agent) is working and done; some signals are missing (see What Rail can see)."
        case .basic: "Basic support - Rail only sees whether \(agent) is running."
        }
    }
}

extension ProviderRegistry {
    /// Providers on the public roadmap, not supported yet (U04 R9-5, ADR-078 P1).
    public static let planned = ["Cursor"]

    /// The "What Rail can see" table as Markdown, exactly as `SUPPORT.md` carries it.
    public static func supportTable() -> String {
        let providers = all
        let mark: (CapabilityProfile.Support) -> String = { s in
            switch s {
            case .reliable: "✓"
            case .partial: "Partial"
            case .unavailable: "-"
            }
        }
        let names: [String] = providers.map { $0.integrationName }
        let levels: [String] = providers.map { "**" + $0.profile.level.title + "**" }
        var lines: [String] = []
        lines.append("| | " + names.joined(separator: " | ") + " |")
        lines.append("|---|" + String(repeating: "---|", count: providers.count))
        lines.append("| Support level | " + levels.joined(separator: " | ") + " |")
        for item in CapabilityProfile.Item.allCases {
            let cells: [String] = providers.map { mark($0.profile[item]) }
            lines.append("| " + item.title + " | " + cells.joined(separator: " | ") + " |")
        }
        var notes: [String] = []
        for p in providers {
            for item in CapabilityProfile.Item.allCases {
                if let note = p.profile.notes[item] { notes.append("- " + note) }
            }
        }
        if !notes.isEmpty {
            lines.append("")
            lines.append(contentsOf: notes)
        }
        return lines.joined(separator: "\n")
    }
}
