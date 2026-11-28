import AppKit
import SwitchStationCore
import SwiftUI

/// U04 · Integrations panel (INT-UI-01..03). A regular window (buttons need focus, U04 R6); status
/// is re-read whenever it becomes key, so outside edits show up (U04 §5). Pen frames `v69oyZ`,
/// `Q05RO`, `a5nui0`, `Tc2Ti`, `eSHUX`.
@MainActor
final class IntegrationsWindowController: NSObject, NSWindowDelegate {
    private let service: IntegrationService
    private var window: NSWindow?
    private var previousApp: NSRunningApplication?

    init(service: IntegrationService) {
        self.service = service
    }

    func show() {
        service.refresh()
        if window == nil {
            previousApp = NSWorkspace.shared.frontmostApplication
            service.clearOutcome()
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Integrations"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: IntegrationsView(service: service))
            window.delegate = self
            window.center()
            self.window = window
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        service.refresh()
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        if let app = previousApp, app != NSRunningApplication.current { app.activate() }
        previousApp = nil
    }
}

private struct IntegrationsView: View {
    @ObservedObject var service: IntegrationService

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("SwitchStation adds its own lifecycle hooks next to your existing ones. Your config is backed up before every change.")
                .font(RailTokens.font(RailTokens.fsMeta))
                .foregroundStyle(RailTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(EdgeInsets(top: 2, leading: 14, bottom: 8, trailing: 14))

            ForEach(Array(AgentProvider.allCases.enumerated()), id: \.element) { index, provider in
                if index > 0 { Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1) }
                IntegrationRow(provider: provider, service: service)
            }

            notes
        }
        .padding(.bottom, 6)
        .frame(width: 460)
        .background(RailTokens.surfaceBg)
    }

    @ViewBuilder private var notes: some View {
        switch service.outcome {
        case .installed(let p, let backup)?:
            Note(kind: .success, title: "\(p.integrationName) hooks installed",
                 message: backup.map { "Backup: \($0)" } ?? "No previous config - nothing to back up.")
            if p == .codex, service.codexAwaitingApproval {
                Note(kind: .warning, title: "One more step in Codex",
                     message: "Codex asks you to trust new hooks. Run codex, type /hooks and approve the \(HookConfigEditor.events.count) SwitchStation hooks.")
            }
        case .uninstalled(let p, let backup)?:
            Note(kind: .success, title: "\(p.integrationName) hooks removed",
                 message: backup.map { "Only SwitchStation's hooks were removed. Backup: \($0)" }
                    ?? "Nothing to remove.")
        case .configInvalid(_, let path)?:
            Note(kind: .error, title: "\(path) is not valid JSON",
                 message: "SwitchStation won't change it. Fix the file, then click Install again.")
        case .writeFailed(_, let path, let reason)?:
            Note(kind: .error, title: "Couldn't write \(path)", message: "\(reason) Nothing was changed.")
        case nil:
            // R8-2 (T-STB-06): installed earlier, still not approved in Codex.
            if service.codexAwaitingApproval {
                Note(kind: .warning, title: "Codex isn't using the SwitchStation hooks yet",
                     message: "Codex hasn't approved them. Run codex, type /hooks and approve the \(HookConfigEditor.events.count) SwitchStation hooks - the Rail shows Codex sessions right after.")
            }
            // R2: an invalid config is explained even before any click.
            ForEach(AgentProvider.allCases.filter { service.status($0) == .configInvalid }, id: \.self) { p in
                Note(kind: .error, title: "\(service.displayPath(service.manager(p).configURL.path)) is not valid JSON",
                     message: "SwitchStation won't change it. Fix the file, then click Install again.")
            }
        }
    }
}

/// `component.integration-row` (`s84fC`).
private struct IntegrationRow: View {
    let provider: AgentProvider
    @ObservedObject var service: IntegrationService

    var body: some View {
        let status = service.status(provider)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.integrationName)
                    .font(RailTokens.font(RailTokens.fsBody, .semibold))
                    .foregroundStyle(RailTokens.textPrimary)
                Text(pathLine)
                    .font(RailTokens.font(RailTokens.fsMeta))
                    .foregroundStyle(RailTokens.textTertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            StatusPill(status: status)

            primaryButton(status)

            if status == .installed || status == .needsRepair {
                Menu {
                    Button("Reveal Config in Finder") { service.revealConfig(provider) }
                    Button("Reveal Last Backup") { service.revealLastBackup(provider) }
                        .disabled(!service.hasBackup(provider))
                    Divider()
                    Button("Uninstall Integration") { service.uninstall(provider) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RailTokens.textSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More")
            } else {
                Color.clear.frame(width: 24, height: 24)
            }
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
    }

    private var pathLine: String {
        let path = service.displayPath(service.manager(provider).configURL.path)
        return service.configFolderMissing(provider) ? "\(path) - \(provider.integrationName) config folder will be created" : path
    }

    @ViewBuilder private func primaryButton(_ status: IntegrationStatus) -> some View {
        let isInstall = status == .notInstalled || status == .configInvalid
        let prominent = status == .notInstalled
        Button { service.install(provider) } label: {
            Text(isInstall ? "Install" : "Repair")
                .font(RailTokens.font(12, .medium))
                .foregroundStyle(status == .configInvalid ? RailTokens.textTertiary
                                 : prominent ? Color.white : RailTokens.textPrimary)
                .padding(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                .background(RoundedRectangle(cornerRadius: 6).fill(prominent ? RailTokens.stateWorking : RailTokens.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(prominent ? RailTokens.stateWorking : RailTokens.surfaceBorder, lineWidth: 1))
                .shadow(color: .black.opacity(prominent ? 0 : 0.1), radius: 0.5, y: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(status == .configInvalid)  // R1
    }
}

private struct StatusPill: View {
    let status: IntegrationStatus

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(status.color).frame(width: 6, height: 6)
            Text(status.title)
                .font(RailTokens.font(RailTokens.fsMeta))
                .foregroundStyle(RailTokens.textSecondary)
        }
        .padding(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
        .background(Capsule().fill(RailTokens.surfaceHover))
    }
}

private struct Note: View {
    enum Kind { case success, warning, error }
    let kind: Kind
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(RailTokens.font(12, .semibold))
                    .foregroundStyle(RailTokens.textPrimary)
                Text(message)
                    .font(RailTokens.font(RailTokens.fsMeta))
                    .foregroundStyle(RailTokens.textSecondary)
                    .textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
        .background(RoundedRectangle(cornerRadius: 7).fill(tint.opacity(kind == .warning ? 0.12 : 0.08)))
        .padding(EdgeInsets(top: 0, leading: 14, bottom: 12, trailing: 14))
    }

    private var icon: String {
        switch kind {
        case .success: "checkmark.circle"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "exclamationmark.triangle"
        }
    }

    private var tint: Color {
        switch kind {
        case .success: RailTokens.statusInstalled
        case .warning: RailTokens.stateWarning
        case .error: RailTokens.stateNeedsFeedback
        }
    }
}

extension IntegrationStatus {
    /// Pill / menu text (U04 §6, U05).
    var title: String {
        switch self {
        case .notInstalled: "Not installed"
        case .installed: "Installed"
        case .needsRepair: "Needs repair"
        case .configInvalid: "Config invalid"
        }
    }

    /// U05 R4 / U04 pills: green installed, orange needs repair, red invalid, grey not installed.
    var color: Color {
        switch self {
        case .notInstalled: RailTokens.stateIdle
        case .installed: RailTokens.statusInstalled
        case .needsRepair: RailTokens.stateWarning
        case .configInvalid: RailTokens.stateNeedsFeedback
        }
    }

    var menuColor: NSColor {
        switch self {
        case .notInstalled: .systemGray
        case .installed: .systemGreen
        case .needsRepair: .systemOrange
        case .configInvalid: .systemRed
        }
    }
}
