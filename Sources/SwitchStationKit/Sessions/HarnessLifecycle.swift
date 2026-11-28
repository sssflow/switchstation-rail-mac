import Foundation

/// Harness Session Lifecycle v2 (ADR-053) as Control Core sees it: a pure Swift port of `session.py fold` over
/// `<sessions_dir>/<provider_session_id>.events.jsonl`, plus the last End Session result (`.end.json`).
/// Reads data files only (never runs project scripts); codes and counts only, no content.
public struct HarnessLifecycle: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case unknown, started, onboarding, ready
        case finalizing
        case finalizationNeedsOwner = "finalization_needs_owner"
        case finalizationInterrupted = "finalization_interrupted"
        case finalizationFailed = "finalization_failed"
        case finalized, compacting, compacted
        case providerEndedUnfinalized = "provider_ended_unfinalized"
    }

    public var phase: Phase
    public var onboarded: Bool
    public var finalized: Bool
    /// Compact & Continue is offered only here: End Session completed and no compact finished since (ADR-053 §6).
    public var canCompact: Bool
    /// `finalization_needs_owner` question code (`recap`, `push`, ...), when End Session is waiting on the owner.
    public var question: String?
    /// From `.end.json`: commits made by the last End Session and what happened to the push.
    public var commits: Int?
    public var push: String?

    public static let compactTimeout: TimeInterval = 600

    public init(phase: Phase, onboarded: Bool, finalized: Bool, canCompact: Bool, question: String? = nil,
                commits: Int? = nil, push: String? = nil) {
        self.phase = phase
        self.onboarded = onboarded
        self.finalized = finalized
        self.canCompact = canCompact
        self.question = question
        self.commits = commits
        self.push = push
    }

    /// `nil` when the project has no Harness record for this provider id (lifecycle unknown is still a value).
    public static func read(sessionsDir: URL, providerSessionID: String, now: Date = Date()) -> HarnessLifecycle? {
        guard providerSessionID.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else { return nil }
        let record = sessionsDir.appendingPathComponent("\(providerSessionID).json")
        guard FileManager.default.fileExists(atPath: record.path) else { return nil }
        let events = (try? Data(contentsOf: sessionsDir.appendingPathComponent("\(providerSessionID).events.jsonl"))) ?? Data()
        var state = fold(eventsJSONL: events, now: now)
        if let data = try? Data(contentsOf: sessionsDir.appendingPathComponent("\(providerSessionID).end.json")),
           let end = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            state.commits = (end["commits"] as? [Any])?.count
            state.push = (end["push"] as? String).flatMap(code)
        }
        return state
    }

    /// Same events → same state. A torn line (crash mid-write) is skipped, as in `session.py read_events`.
    public static func fold(eventsJSONL data: Data, now: Date = Date()) -> HarnessLifecycle {
        let events: [[String: Any]] = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap {
            guard let obj = try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any],
                  let e = obj["event"] as? String, !e.isEmpty else { return nil }
            return obj
        }
        var onboard = "none", finalization = "none", compact = "none"
        var onboarded = false, providerEnded = false
        var question: String?
        var finSeq = 0, compactDoneSeq = 0
        var justCompleted = false
        for (offset, ev) in events.enumerated() {
            let i = offset + 1
            let e = ev["event"] as? String ?? ""
            let done = e == "compact_completed" || (e == "session_started" && ev["source"] as? String == "compact")
            if done {
                // Counted even without compact_started; SessionStart(compact) + PostCompact back to back count once.
                if !justCompleted {
                    compact = "completed"
                    compactDoneSeq = i
                }
                justCompleted = true
                if e == "session_started" { providerEnded = false }
                continue
            }
            justCompleted = false
            if compact == "running" && e != "compact_failed" { compact = "failed" }
            switch e {
            case "session_started": providerEnded = false
            case "onboard_started": onboard = "running"
            case "onboard_completed": onboard = "completed"; onboarded = true
            case "finalization_started": finalization = "running"; question = nil
            case "finalization_needs_owner": finalization = "needs_owner"; question = (ev["question"] as? String).flatMap(code)
            case "finalization_completed": finalization = "completed"; question = nil; finSeq = i
            case "finalization_failed": finalization = "failed"
            case "compact_started": compact = "running"
            case "compact_failed": compact = "failed"
            case "provider_session_end":
                providerEnded = true
                // needs_owner survives: asking the owner ends the turn (headless).
                if finalization == "running" { finalization = "interrupted" }
            default: break
            }
        }
        if compact == "running",
           let started = events.last(where: { $0["event"] as? String == "compact_started" }).flatMap({ timestamp($0["ts"]) }),
           now.timeIntervalSince(started) > compactTimeout {
            compact = "failed"
        }
        let finalized = finalization == "completed"
        let compactedSinceFinalize = finSeq > 0 && compactDoneSeq > finSeq
        let canCompact = finalized && !compactedSinceFinalize && compact != "running"
        let phase: Phase
        if compact == "running" { phase = .compacting }
        else if finalization == "running" { phase = .finalizing }
        else if finalization == "needs_owner" { phase = .finalizationNeedsOwner }
        else if finalization == "interrupted" { phase = .finalizationInterrupted }
        else if finalization == "failed" { phase = .finalizationFailed }
        else if canCompact { phase = .finalized }
        else if compactedSinceFinalize { phase = .compacted }
        else if providerEnded { phase = .providerEndedUnfinalized }
        else if onboarded { phase = .ready }
        else if onboard == "running" { phase = .onboarding }
        else if !events.isEmpty { phase = .started }
        else { phase = .unknown }
        return HarnessLifecycle(phase: phase, onboarded: onboarded, finalized: finalized, canCompact: canCompact,
                                question: phase == .finalizationNeedsOwner ? question : nil)
    }

    /// Event values are codes `[a-z0-9_.-]`; anything else is dropped, never shown.
    static func code(_ s: String) -> String? {
        s.range(of: "^[a-z0-9_.-]{1,40}$", options: .regularExpression) != nil ? s : nil
    }

    static func timestamp(_ any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}
