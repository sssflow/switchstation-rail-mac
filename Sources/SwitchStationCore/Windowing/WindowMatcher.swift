import CoreGraphics
import Foundation

/// Why a session cannot be switched to its exact window (WIN-06). Shown unobtrusively on the row.
public enum BindingIssue: String, Sendable, Equatable {
    /// Accessibility permission missing - exact window switching unavailable (Tech Spec §7).
    case accessibilityUnavailable
    /// Bound window is gone and no fallback matched (Tech Spec §10).
    case windowNotFound
    /// Host application is no longer running.
    case appNotRunning
}

/// Fallback window matching when the stored AX reference is invalid (Tech Spec §10, WIN-05):
/// 1. exact captured title (closest frame breaks ties), 2. closest captured frame within tolerance.
public enum WindowMatcher {
    public struct Candidate: Sendable {
        public let title: String?
        public let frame: CGRect?
        public init(title: String?, frame: CGRect?) {
            self.title = title
            self.frame = frame
        }
    }

    public enum Match: Equatable, Sendable {
        case title(index: Int)
        case frame(index: Int)
    }

    /// Sum of |Δx| + |Δy| + |Δw| + |Δh| in points. Beyond this a frame is not "the same window".
    public static let frameTolerance: CGFloat = 120

    public static func bestMatch(capturedTitle: String?, capturedFrame: CGRect?,
                                 candidates: [Candidate]) -> Match? {
        if let title = capturedTitle, !title.isEmpty {
            let titled = candidates.indices.filter { candidates[$0].title == title }
            if titled.count == 1 { return .title(index: titled[0]) }
            if titled.count > 1 {
                let best = titled.min { distance(candidates[$0].frame, capturedFrame) < distance(candidates[$1].frame, capturedFrame) }
                return best.map { .title(index: $0) }
            }
        }
        guard let capturedFrame else { return nil }
        let scored = candidates.indices.map { ($0, distance(candidates[$0].frame, capturedFrame)) }
        guard let (index, d) = scored.min(by: { $0.1 < $1.1 }), d <= frameTolerance else { return nil }
        return .frame(index: index)
    }

    static func distance(_ a: CGRect?, _ b: CGRect?) -> CGFloat {
        guard let a, let b else { return .greatestFiniteMagnitude }
        return abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height)
    }

    /// For a session bound while Accessibility was off (no title / frame captured): editors put the
    /// folder name in the window title ("main.swift - demo - Visual Studio Code"), so pick the one
    /// window whose title has `name` as a separate part. A single-window app needs no name.
    public static func byProjectName(_ name: String?, candidates: [Candidate]) -> Int? {
        if let name = name?.trimmingCharacters(in: .whitespaces).lowercased(), !name.isEmpty {
            let hits = candidates.indices.filter { i in
                titleParts(candidates[i].title).contains(name)
            }
            if hits.count == 1 { return hits[0] }
            if hits.count > 1 { return nil }  // ambiguous: don't guess
        }
        return candidates.count == 1 ? 0 : nil
    }

    /// WIN-02 guard at capture time: the host app's focused window is trusted unless its title does
    /// not name the project while exactly one other window of the same app does - a prompt that lands
    /// while the user looks at a sibling editor window must not bind to it. Returns the index to bind.
    public static func captureIndex(focused: Int?, projectName: String?, candidates: [Candidate]) -> Int? {
        guard let name = projectName?.trimmingCharacters(in: .whitespaces).lowercased(), !name.isEmpty else {
            return focused
        }
        if let focused, candidates.indices.contains(focused), titleParts(candidates[focused].title).contains(name) {
            return focused
        }
        let hits = candidates.indices.filter { titleParts(candidates[$0].title).contains(name) }
        return hits.count == 1 ? hits[0] : focused
    }

    public static func titleParts(_ title: String?) -> [String] {
        guard let title else { return [] }
        var parts = [title]
        for separator in [" — ", " – ", " - ", " | "] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        return parts.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    }
}
