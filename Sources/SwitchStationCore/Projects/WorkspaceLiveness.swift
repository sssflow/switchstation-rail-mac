import Foundation

/// When the Rail decides SwitchStation Workspace is gone (R-APP-006). One failed connect to `terminal.sock`
/// on a loaded machine is not a quit: clearing then dropped every workspace binding and ended their sessions
/// while Workspace kept running and never resent its snapshots.
public struct WorkspaceLiveness: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case none
        /// Workspace is gone: drop its workspaces.
        case clear
        /// Workspace listens again after the Rail lost or cleared it: ask for every snapshot.
        case resync
    }

    /// Consecutive failed checks before the Rail believes the socket (5 s timer: ~15 s).
    public static let missesToClear = 3

    public private(set) var misses = 0
    /// Workspaces were cleared or the socket went quiet; a later answer asks for a resync.
    public private(set) var lost = false
    /// Process id from the last `hello`. A `goodbye` from any other process is not believed: a second Workspace
    /// binary quitting once made the Rail drop the running Workspace's terminals (2026-11-27, Batch 122).
    public private(set) var helloPID: Int32?

    public enum Goodbye: Equatable, Sendable {
        /// The Workspace that said hello is leaving: drop its workspaces.
        case clear
        /// Another process: nothing changes.
        case ignore
        /// No hello seen since the Rail started: keep everything, let the next ticks check the socket (resync or clear).
        case verify
    }

    public init() {}

    /// One timer tick. `listening`: `terminal.sock` accepts a connection. `processRunning`: a Workspace
    /// process exists (asked only after a miss). `tracking`: the Rail holds workspaces or the Hub is key.
    public mutating func tick(listening: Bool, processRunning: () -> Bool, tracking: Bool) -> Action {
        if listening {
            defer { misses = 0; lost = false }
            return lost ? .resync : .none
        }
        guard tracking else { misses = 0; return .none }
        misses += 1
        if misses >= Self.missesToClear, !processRunning() {
            misses = 0
            lost = true
            return .clear
        }
        if misses >= Self.missesToClear { lost = true }
        return .none
    }

    public mutating func hello(pid: Int32) {
        helloPID = pid
        reset()
    }

    public mutating func goodbye(pid: Int32) -> Goodbye {
        guard let helloPID else {
            lost = true
            return .verify
        }
        guard pid == helloPID else { return .ignore }
        self.helloPID = nil
        reset()
        return .clear
    }

    /// Workspace said goodbye or hello: no catch-up needed.
    public mutating func reset() {
        misses = 0
        lost = false
    }
}
