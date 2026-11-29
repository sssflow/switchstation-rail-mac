import AppKit
import SwitchStationCore
import SwiftUI

/// U04 · Integrations panel (INT-UI-01..03). A regular window (buttons need focus, U04 R6); status
/// is re-read whenever it becomes key, so outside edits show up (U04 §5). Pen frames `v69oyZ`,
/// `Q05RO`, `a5nui0`, `Tc2Ti`, `eSHUX`; support levels and "What Rail can see" (U04 R9, Batch 131) `nZUQh`,
/// `s6Meb`, `Rm5sC`, `zBn1p`.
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

            ForEach(Array(ProviderID.allCases.enumerated()), id: \.element) { index, provider in
                if index > 0 { Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1) }
                IntegrationRow(provider: provider, service: service)
            }

            notes

            CapabilitySection()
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
            if service.awaitingApproval.contains(p), let step = p.adapter.hookApprovalStep {
                Note(kind: .warning, title: "One more step in \(p.displayName)",
                     message: "\(p.displayName) asks you to trust new hooks. \(step) the \(p.adapter.hookConfig.events.count) SwitchStation hooks.")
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
            ForEach(ProviderID.allCases.filter { service.awaitingApproval.contains($0) }, id: \.self) { p in
                if let step = p.adapter.hookApprovalStep {
                    Note(kind: .warning, title: "\(p.displayName) isn't using the SwitchStation hooks yet",
                         message: "\(p.displayName) hasn't approved them. \(step) the \(p.adapter.hookConfig.events.count) SwitchStation hooks - the Rail shows \(p.displayName) sessions right after.")
                }
            }
            // R2: an invalid config is explained even before any click.
            ForEach(ProviderID.allCases.filter { service.status($0) == .configInvalid }, id: \.self) { p in
                Note(kind: .error, title: "\(service.displayPath(service.manager(p).configURL.path)) is not valid JSON",
                     message: "SwitchStation won't change it. Fix the file, then click Install again.")
            }
        }
    }
}

/// `component.integration-row` (`s84fC`).
private struct IntegrationRow: View {
    let provider: ProviderID
    @ObservedObject var service: IntegrationService

    var body: some View {
        let status = service.status(provider)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(provider.integrationName)
                        .font(RailTokens.font(RailTokens.fsBody, .semibold))
                        .foregroundStyle(RailTokens.textPrimary)
                    SupportBadge(level: provider.supportLevel)
                        .help(provider.supportLevel.meaning(agent: provider.displayName))  // R9-2
                }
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

/// `component.support-badge` (`dckt5`, U04 R9-1).
private struct SupportBadge: View {
    let level: SupportLevel

    var body: some View {
        Text(level.title)
            .font(RailTokens.font(10, .semibold))
            .foregroundStyle(tint)
            .padding(EdgeInsets(top: 1, leading: 5, bottom: 1, trailing: 5))
            .background(RoundedRectangle(cornerRadius: 4).fill(tint.opacity(0.12)))
    }

    private var tint: Color {
        switch level {
        case .full: RailTokens.statusInstalled
        case .partial: RailTokens.stateWarning
        case .basic: RailTokens.textTertiary
        }
    }
}

/// "What Rail can see" (U04 R9-3..5, `Rm5sC`): closed by default, a column per provider, notes for every cell
/// that is not reliable, legend, then the planned providers.
private struct CapabilitySection: View {
    @State private var open = false
    private let providers = ProviderID.allCases

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(RailTokens.textSecondary)
                        .frame(width: 12)
                    Text("What Rail can see")
                        .font(RailTokens.font(12, .medium))
                        .foregroundStyle(RailTokens.textPrimary)
                    Spacer()
                }
                .padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open { table }

            HStack(spacing: 6) {
                Text("Planned:")
                    .foregroundStyle(RailTokens.textTertiary)
                Text(ProviderRegistry.planned.joined(separator: " · "))
                    .foregroundStyle(RailTokens.textSecondary)
            }
            .font(RailTokens.font(RailTokens.fsMeta))
            .padding(EdgeInsets(top: 8, leading: 14, bottom: 6, trailing: 14))
        }
    }

    private var table: some View {
        VStack(alignment: .leading, spacing: 0) {
            row {
                Text("").frame(maxWidth: .infinity)
            } cells: { p in
                Text(p.integrationName).font(RailTokens.font(10, .semibold)).foregroundStyle(RailTokens.textTertiary)
            }
            ForEach(CapabilityProfile.Item.allCases, id: \.self) { item in
                row {
                    Text(item.title)
                        .font(RailTokens.font(RailTokens.fsMeta))
                        .foregroundStyle(RailTokens.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } cells: { p in
                    SupportMark(support: p.adapter.profile[item])
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(notes, id: \.self) { note in
                    Text(note)
                        .font(RailTokens.font(10))
                        .foregroundStyle(RailTokens.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    ForEach([CapabilityProfile.Support.reliable, .partial, .unavailable], id: \.self) { s in
                        HStack(spacing: 4) {
                            SupportMark(support: s, size: 9)
                            Text(s.title).font(RailTokens.font(10)).foregroundStyle(RailTokens.textTertiary)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
        }
        .padding(EdgeInsets(top: 0, leading: 14, bottom: 4, trailing: 14))
    }

    /// 96 pt for two providers (`Rm5sC`); narrower as providers are added, so the labels keep their width.
    private var columnWidth: CGFloat { providers.count <= 2 ? 96 : max(64, 240 / CGFloat(providers.count)) }

    private var notes: [String] {
        providers.flatMap { p in CapabilityProfile.Item.allCases.compactMap { p.adapter.profile.notes[$0] } }
    }

    private func row<Label: View, Cell: View>(@ViewBuilder _ label: () -> Label,
                                               @ViewBuilder cells: @escaping (ProviderID) -> Cell) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                label()
                ForEach(providers, id: \.self) { p in cells(p).frame(width: columnWidth) }
            }
            .padding(.vertical, 5)
            Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
        }
    }
}

private struct SupportMark: View {
    let support: CapabilityProfile.Support
    var size: CGFloat = 11

    var body: some View {
        switch support {
        case .reliable:
            Image(systemName: "checkmark").font(.system(size: size, weight: .semibold)).foregroundStyle(RailTokens.statusInstalled)
                .help("Reliable")
        case .partial:
            Image(systemName: "circle.lefthalf.filled").font(.system(size: size, weight: .semibold)).foregroundStyle(RailTokens.stateWarning)
                .help("Partial")
        case .unavailable:
            Image(systemName: "minus").font(.system(size: size, weight: .semibold)).foregroundStyle(RailTokens.textTertiary)
                .help("Not available")
        }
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
