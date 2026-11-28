import AppKit
import SwitchStationCore
import Combine

/// App-side owner of the two hook integrations (U04, MBR-03). Status is re-read from disk on every
/// call that matters (panel focus, after an action, menu open) - never cached (Tech §24).
@MainActor
final class IntegrationService: ObservableObject {
    /// Last action result shown under the rows (U04 INT-UI-02).
    enum Outcome: Equatable {
        case installed(AgentProvider, backup: String?)
        case uninstalled(AgentProvider, backup: String?)
        case configInvalid(AgentProvider, path: String)
        case writeFailed(AgentProvider, path: String, reason: String)
    }

    @Published private(set) var statuses: [AgentProvider: IntegrationStatus] = [:]
    @Published private(set) var outcome: Outcome?
    /// T-STB-06: Codex hooks installed but not yet approved in Codex (`/hooks`) - read from its config.
    @Published private(set) var codexAwaitingApproval = false

    let home: URL
    let hookExecutable: String
    /// ADR-075: a dev build installs, repairs and removes only its own `--channel dev` hook, never the stable one.
    let channel = SwitchStationPaths.channel

    init() {
        // DEBUG only: point the installer at a fixture home so dev/smoke never touches the real
        // ~/.claude / ~/.codex. `open --env AR_INTEGRATION_HOME=/tmp/x …`
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["AR_INTEGRATION_HOME"], override.hasPrefix("/") {
            home = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            home = FileManager.default.homeDirectoryForCurrentUser
        }
        #else
        home = FileManager.default.homeDirectoryForCurrentUser
        #endif
        // In the bundle; beside the executable in a `swift build` tree (a dev build's own hook, ADR-075).
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/SwitchStationHook").path
        let beside = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("SwitchStationHook").path
        hookExecutable = FileManager.default.isExecutableFile(atPath: bundled) ? bundled
            : beside.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil } ?? bundled
        refresh()
        AppLog.write("integrations home=\(home.path == FileManager.default.homeDirectoryForCurrentUser.path ? "~" : "override") channel=\(channel.rawValue)")
    }

    func manager(_ provider: AgentProvider) -> HookIntegrationManager {
        HookIntegrationManager(provider: provider, home: home, hookExecutable: hookExecutable, channel: channel)
    }

    func status(_ provider: AgentProvider) -> IntegrationStatus {
        statuses[provider] ?? manager(provider).status()
    }

    func refresh() {
        var next: [AgentProvider: IntegrationStatus] = [:]
        for p in AgentProvider.allCases { next[p] = manager(p).status() }
        if next != statuses { statuses = next }
        let awaiting = next[.codex] == .installed && codexUntrustedCount() > 0
        if awaiting != codexAwaitingApproval { codexAwaitingApproval = awaiting }
    }

    /// Our Codex hooks that `~/.codex/config.toml` has no trust entry for. Read-only: this file is never written.
    private func codexUntrustedCount() -> Int {
        let hooksURL = manager(.codex).configURL
        guard let data = try? Data(contentsOf: hooksURL),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return 0 }
        let config = (try? String(contentsOf: hooksURL.deletingLastPathComponent().appendingPathComponent("config.toml"),
                                  encoding: .utf8)) ?? ""
        return CodexHookTrust.untrustedCount(hooksPath: hooksURL.path, hooksRoot: root, configToml: config, channel: channel)
    }

    func clearOutcome() { outcome = nil }

    /// Install or Repair (INT-*-02..05).
    func install(_ provider: AgentProvider) {
        do {
            let backup = try manager(provider).install()
            outcome = .installed(provider, backup: backup.map { displayPath($0.path) })
            AppLog.write("integration install \(provider.rawValue) → ok backup=\(backup != nil)")
        } catch {
            record(error, provider)
        }
        refresh()
    }

    /// INT-*-06.
    func uninstall(_ provider: AgentProvider) {
        do {
            let backup = try manager(provider).uninstall()
            outcome = .uninstalled(provider, backup: backup.map { displayPath($0.path) })
            AppLog.write("integration uninstall \(provider.rawValue) → ok")
        } catch {
            record(error, provider)
        }
        refresh()
    }

    func revealConfig(_ provider: AgentProvider) {
        let url = manager(provider).configURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    func revealLastBackup(_ provider: AgentProvider) {
        guard let url = manager(provider).lastBackup() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func hasBackup(_ provider: AgentProvider) -> Bool { manager(provider).lastBackup() != nil }

    func configFolderMissing(_ provider: AgentProvider) -> Bool {
        !FileManager.default.fileExists(atPath: manager(provider).configURL.deletingLastPathComponent().path)
    }

    /// `~/…` relative to the integration home.
    func displayPath(_ path: String) -> String {
        ProjectIdentity.abbreviatedPath(path, home: home.path)
    }

    private func record(_ error: IntegrationError, _ provider: AgentProvider) {
        switch error {
        case .configInvalid(let path):
            outcome = .configInvalid(provider, path: displayPath(path))
        case .writeFailed(let path, let reason):
            outcome = .writeFailed(provider, path: displayPath(path), reason: reason)
        }
        AppLog.write("integration \(provider.rawValue) failed: \(AppLog.describe(error))")
    }
}
