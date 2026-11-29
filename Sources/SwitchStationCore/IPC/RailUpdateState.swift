import Foundation
import SwitchStationKit

/// What the Rail shows about a newer Rail (ADR-085, U05 / U10 / U02 §4upd). Only Workspace finds updates and sends
/// them over the Local Protocol (`railUpdate`, capability `app.update.v1`): the Rail itself never goes online, and
/// the offer carries version strings only. Everything is cleared when Workspace goes away, so a stale offer never
/// outlives the app that would install it (R-RUP-4).
public struct RailUpdateState: Equatable, Sendable {
    /// The latest offer from Workspace; nil = nothing newer, or no Workspace to install it.
    public private(set) var status: RailUpdateStatus?
    /// Workspace's app version from its handshake, for the required-update banner.
    public private(set) var workspaceVersion: String?

    public init(status: RailUpdateStatus? = nil, workspaceVersion: String? = nil) {
        self.status = nil
        self.workspaceVersion = nil
        receive(status)
        if let workspaceVersion { workspaceHandshake(version: workspaceVersion) }
    }

    /// A `railUpdate` message. A status without a version counts as none.
    public mutating func receive(_ status: RailUpdateStatus?) {
        guard let status, !status.version.trimmingCharacters(in: .whitespaces).isEmpty else {
            self.status = nil
            return
        }
        self.status = status
    }

    public mutating func workspaceHandshake(version: String) {
        let trimmed = version.trimmingCharacters(in: .whitespaces)
        workspaceVersion = trimmed.isEmpty ? nil : trimmed
    }

    /// Workspace quit, said goodbye or speaks a protocol this Rail does not serve.
    public mutating func workspaceGone() {
        status = nil
        workspaceVersion = nil
    }

    // MARK: Presentation

    /// The first item of the menu bar menu (R-RUP-1..3).
    public enum MenuItem: Equatable, Sendable {
        /// "Update Rail to <version>…", clickable.
        case offer(version: String)
        /// "Updating Rail…", disabled, with a spinner.
        case installing
    }

    public var menuItem: MenuItem? {
        guard let status else { return nil }
        switch status.phase {
        case .available, .failed: return .offer(version: status.version)
        case .installing: return .installing
        }
    }

    /// Blue dot on the menu bar icon: something the user can act on (available, or failed and ready to retry).
    public var showsDot: Bool { offerVersion != nil }

    /// The version a click installs; nil while installing or without an offer.
    public var offerVersion: String? {
        guard let status, status.phase != .installing else { return nil }
        return status.version
    }

    public static let defaultFailureReason = "The update could not be installed. Try again later."

    /// R-RUP-3: one line under the item after a failed install.
    public var failureReason: String? {
        guard let status, status.phase == .failed else { return nil }
        let firstLine = status.message?
            .split(whereSeparator: \.isNewline).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return firstLine.isEmpty ? Self.defaultFailureReason : firstLine
    }

    /// U10 §4upd: the ABOUT version row offers "Update to <version>" (available or failed).
    public var aboutOffer: String? { offerVersion }

    /// U02 §4upd: the required-update banner on the expanded rail. It never blocks anything.
    public struct Banner: Equatable, Sendable {
        public let title: String
        public let detail: String
        /// "Update Rail…" link; hidden while Workspace is already installing.
        public let canInstall: Bool
    }

    public func banner(railVersion: String) -> Banner? {
        guard let status, status.required else { return nil }
        let workspace = workspaceVersion.map { "Workspace \($0)" } ?? "this Workspace"
        return Banner(title: "Update Rail to keep it working",
                      detail: "Rail \(railVersion) no longer works with \(workspace).",
                      canInstall: offerVersion != nil)
    }
}
