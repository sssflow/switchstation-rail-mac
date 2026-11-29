import Combine
import SwitchStationCore
import SwitchStationKit

/// The latest Rail update offer from Workspace (ADR-085), observed by the menu bar, Settings › ABOUT and the
/// expanded rail. `TerminalBridge` feeds it; `install` asks Workspace to install (the Rail never downloads).
@MainActor
final class RailUpdateModel: ObservableObject {
    @Published private(set) var state = RailUpdateState()
    /// Sends `installRailUpdate(version)` to Workspace; set by `TerminalBridge`.
    var onInstall: (String) -> Void = { _ in }

    func receive(_ status: RailUpdateStatus?) {
        var next = state
        next.receive(status)
        if next != state { state = next }
    }

    func workspaceHandshake(version: String) {
        var next = state
        next.workspaceHandshake(version: version)
        if next != state { state = next }
    }

    func workspaceGone() {
        guard state != RailUpdateState() else { return }
        state.workspaceGone()
    }

    /// "Update Rail to <v>…", "Update to <v>" and "Update Rail…" all land here.
    func install() {
        guard let version = state.offerVersion else { return }
        onInstall(version)
    }
}
