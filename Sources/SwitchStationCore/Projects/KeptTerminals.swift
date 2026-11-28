import Foundation

/// Columns Workspace said keep running in the Session Host across its restart (ADR-056 §6). Their AgentSessions
/// do not end on the old Workspace's `goodbye`; if no Workspace reports them within `hold`, they end then.
public struct KeptTerminals: Equatable, Sendable {
    /// Longer than the host's 60 s grace: by then the terminals are either back or gone.
    public static let hold: TimeInterval = 90
    /// IPC messages travel on separate connections and are read concurrently, so `terminalsKept` can be handled just
    /// after the `workspaceClosed` / `goodbye` it belongs to (smoke 2026-11-18): closed columns wait this long first.
    public static let settle: TimeInterval = 2
    private var until: [UUID: Date] = [:]
    private var closing: [UUID: Date] = [:]

    public init() {}

    public var isEmpty: Bool { until.isEmpty && closing.isEmpty }

    public mutating func keep(_ ids: [UUID], now: Date = Date()) {
        for id in ids { until[id] = now.addingTimeInterval(Self.hold) }
    }

    /// A Workspace reported these columns again: they are live, nothing is pending any more.
    public mutating func seen(_ ids: [UUID]) {
        for id in ids { until[id] = nil; closing[id] = nil }
    }

    /// Columns whose Workspace said goodbye / closed: they end after `settle` unless kept or reported again by then.
    public mutating func closed(_ ids: [UUID], now: Date = Date()) {
        for id in ids where closing[id] == nil { closing[id] = now.addingTimeInterval(Self.settle) }
    }

    /// Closed columns whose wait is over and that nobody kept or reported again (`live`): they end now.
    public mutating func closedDue(now: Date = Date(), live: Set<UUID>) -> [UUID] {
        let due = closing.filter { $0.value <= now }.map(\.key)
        for id in due { closing[id] = nil }
        return due.filter { until[$0] == nil && !live.contains($0) }.sorted { $0.uuidString < $1.uuidString }
    }

    /// The column may still come back: kept by the Session Host, or closed and still settling.
    public func pending(_ id: UUID) -> Bool { until[id] != nil || closing[id] != nil }

    /// Of columns whose Workspace said goodbye / closed: the ones that really end now.
    public func ending(_ ids: [UUID]) -> [UUID] { ids.filter { until[$0] == nil } }

    /// Kept columns that never came back: end them now (`live` = columns some Workspace reports).
    public mutating func expired(now: Date = Date(), live: Set<UUID>) -> [UUID] {
        let gone = until.filter { $0.value <= now && !live.contains($0.key) }.map(\.key).sorted { $0.uuidString < $1.uuidString }
        for id in until.keys where until[id]! <= now { until[id] = nil }
        return gone
    }
}
