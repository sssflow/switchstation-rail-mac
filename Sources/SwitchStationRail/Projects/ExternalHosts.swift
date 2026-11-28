import AppKit
import SwitchStationKit

/// An installed editor that can open a project folder (U06 R-IPC-4 menu, U07 "Open in ▸").
struct HostChoice: Identifiable, Equatable {
    let name: String
    let host: PreferredHost
    let url: URL
    var id: String { url.path }
}

/// Cursor / VS Code / Antigravity (+ Zed), when installed - found by bundle id (`ExternalIDE`, shared with
/// Sidepulse Terminal): apps that do not register as folder openers (Antigravity) still count.
/// Sidepulse Terminal is handled by `TerminalBridge`.
enum ExternalHosts {
    static func installed(forFolder root: String) -> [HostChoice] {
        ExternalIDE.installed { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .map { HostChoice(name: $0.ide.name, host: $0.ide.host ?? .other, url: $0.app) }
    }

    static func open(_ root: String, with choice: HostChoice) {
        open(root, withApplicationAt: choice.url)
    }

    static func open(_ root: String, withApplicationAt app: URL) {
        // A host started here must not inherit an agent session's markers (AgentSessionEnvironment).
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.environment = AgentSessionEnvironment.cleaned()
        NSWorkspace.shared.open([URL(fileURLWithPath: root, isDirectory: true)], withApplicationAt: app,
                                configuration: configuration)
    }

    /// "Other App…": any app from /Applications (owner, smoke Batch 28). Not remembered as the Preferred Host.
    @MainActor
    static func openWithOtherApp(_ root: String) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Open"
        panel.message = "Open “\((root as NSString).lastPathComponent)” in…"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let app = panel.url else { return }
        open(root, withApplicationAt: app)
    }
}
