import Foundation

/// U24 Attention (R-CC-2): everything waiting for the owner across projects, most urgent first. Built from the
/// Core's session list plus open Missions; the Rail's Hub tile shows its count (T-CC-06). Pure.
public enum ControlAttention {
    public struct Item: Hashable, Sendable, Identifiable {
        /// Order of the sections: an agent asking mid-turn, a Mission decision / acceptance, End Session asking,
        /// an agent that finished its turn.
        public enum Kind: Int, Comparable, Sendable {
            case needsInput = 0, missionDecision, endSessionAsks, needsFeedback
            public static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
        }

        public var kind: Kind
        public var projectID: UUID
        public var sessionID: SwitchStationSessionID?
        public var missionID: String?
        /// Waiting since (last activity of the session); nil for a Mission without a time.
        public var since: Date?

        public var id: String { "\(kind.rawValue):\(sessionID?.description ?? "")\(projectID.uuidString):\(missionID ?? "")" }

        public init(kind: Kind, projectID: UUID, sessionID: SwitchStationSessionID? = nil, missionID: String? = nil, since: Date? = nil) {
            self.kind = kind
            self.projectID = projectID
            self.sessionID = sessionID
            self.missionID = missionID
            self.since = since
        }
    }

    /// An open Mission waiting on the owner (decision, human gate, packet approval, acceptance).
    public struct MissionNeed: Hashable, Sendable {
        public var projectID: UUID
        public var missionID: String
        public var since: Date?
        public init(projectID: UUID, missionID: String, since: Date? = nil) {
            self.projectID = projectID
            self.missionID = missionID
            self.since = since
        }
    }

    public static func items(sessions: [ControlSession], missions: [MissionNeed]) -> [Item] {
        var out: [Item] = []
        for s in sessions where s.open {
            // End Session asking the owner ends the agent's turn too: show it once, as the question.
            if s.lifecycle?.phase == .finalizationNeedsOwner {
                out.append(Item(kind: .endSessionAsks, projectID: s.projectID, sessionID: s.id, since: s.lastSeenAt))
                continue
            }
            switch s.attention {
            case .needsInput: out.append(Item(kind: .needsInput, projectID: s.projectID, sessionID: s.id, since: s.lastSeenAt))
            case .needsFeedback: out.append(Item(kind: .needsFeedback, projectID: s.projectID, sessionID: s.id, since: s.lastSeenAt))
            case .idle, .working: break
            }
        }
        var seen = Set<String>()
        for m in missions where seen.insert("\(m.projectID):\(m.missionID)").inserted {
            out.append(Item(kind: .missionDecision, projectID: m.projectID, missionID: m.missionID, since: m.since))
        }
        // Within a section the longest wait first.
        return out.sorted { a, b in
            a.kind != b.kind ? a.kind < b.kind : (a.since ?? .distantFuture, a.id) < (b.since ?? .distantFuture, b.id)
        }
    }

    public static func count(sessions: [ControlSession], missions: [MissionNeed]) -> Int {
        items(sessions: sessions, missions: missions).count
    }
}
