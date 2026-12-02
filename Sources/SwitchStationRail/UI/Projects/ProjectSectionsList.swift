import SwitchStationCore
import SwiftUI

/// U08 · Expanded Rail grouped by project (PRJ-05). Pen frame `gN2eK`.
struct ProjectSectionsList: View {
    let projects: [Project]
    /// U08 R-HUB-E1: the Hub row first; nil when Workspace is not installed.
    let hub: HubEntryState?
    let accessibilityTrusted: Bool
    let actions: RailActions
    @Environment(\.superFocusMute) private var superFocus

    var body: some View {
        if let hub {
            HubHeaderRow(state: hub, open: actions.openHub)
            RailDivider()
        }
        if projects.isEmpty {
            EmptyRailState()
        }
        ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
            if index > 0 { RailDivider() }
            ProjectHeaderRow(project: project, actions: actions.project)
                .superFocusMuted(superFocus.mutes(projectKey: project.key), opacity: 0.32)
            if !project.sessions.isEmpty {
                ReorderableSessionRows(sessions: project.sessions, accessibilityTrusted: accessibilityTrusted,
                                       actions: actions, projectTitles: true)
                    .padding(.horizontal, 8)
            }
            // U08 R-IPC-2: open in Sidepulse Terminal → its row, last in the group.
            if let presence = project.terminal, let key = project.key, let open = actions.project.openInTerminal {
                TerminalWorkspaceRow(presence: presence) { open(key) }
                    .padding(EdgeInsets(top: 2, leading: 8, bottom: 4, trailing: 8))
                    .superFocusMuted(superFocus.mutes(projectKey: project.key), opacity: 0.32)
            }
        }
    }
}

/// U08 R-HUB-E1 (`k2bQn`): Hub icon 18 · "Hub" · "All projects ›". Click → open / focus the Hub.
private struct HubHeaderRow: View {
    let state: HubEntryState
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            HubTile(size: 18)
            Text("Hub")
                .font(RailTokens.font(12, .bold))
                .foregroundStyle(RailTokens.textPrimary)
            Spacer(minLength: 0)
            Text("All projects")
                .font(RailTokens.font(RailTokens.fsMeta))
                .foregroundStyle(RailTokens.textTertiary)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(RailTokens.textTertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Rectangle().fill(hovered || state.isActive ? RailTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: open)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hub - all projects")
        .accessibilityAddTraits(state.isActive ? [.isButton, .isSelected] : .isButton)
    }
}

/// Project header (U08 R2, R-IPC-3): icon 18, bold name, pin glyph, red/green counts or "Not running".
private struct ProjectHeaderRow: View {
    let project: Project
    let actions: ProjectActions
    @EnvironmentObject private var icons: ProjectIconStore
    @Environment(\.activeFocus) private var focus
    @Environment(\.popUp) private var popUp
    @State private var hovered = false

    private var isActive: Bool { project.isActive(focus) }

    var body: some View {
        HStack(spacing: 8) {
            ProjectIconView(source: icons.source(for: project), size: 18)
            Text(project.name)
                .font(RailTokens.font(12, .bold))
                .foregroundStyle(RailTokens.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            if project.pinned {
                Image(systemName: "pin")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(RailTokens.textTertiary)
            }
            if popUp.marks(project.key) {
                // ADR-087 `.pen` B3: "Pops up" after the name, only with Chosen projects.
                Text("Pops up")
                    .font(RailTokens.font(10, .semibold))
                    .foregroundStyle(RailTokens.textSecondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
            }
            Spacer(minLength: 0)
            if !project.isRunning {
                Text("Not running")
                    .font(RailTokens.font(RailTokens.fsMeta))
                    .foregroundStyle(RailTokens.textSecondary)
            } else {
                if project.needsInputCount > 0 { MiniCount(state: .needsInput, count: project.needsInputCount) }
                if project.needsFeedbackCount > 0 { MiniCount(state: .needsFeedback, count: project.needsFeedbackCount) }
                if project.workingCount > 0 { MiniCount(state: .working, count: project.workingCount) }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 4, trailing: 12))
        .opacity(project.isRunning ? 1 : 0.55)
        .background(
            RoundedRectangle(cornerRadius: RailTokens.radiusRow)
                .fill(hovered ? RailTokens.surfaceHover : isActive ? RailTokens.surfaceRaised : .clear)
                .padding(.horizontal, 6)
        )
        .overlay(alignment: .leading) { if isActive { ActiveMarker().padding(.leading, 2) } }
        .contentShape(Rectangle())
        .onHover { hovered = $0 && !project.isOther }
        .onTapWithFrame { frame in actions.click(project, frame) }
        .contextMenu { ProjectContextMenu(project: project, actions: actions) }
        .help(project.key.map { ProjectIdentity.abbreviatedPath($0) } ?? "")
    }
}

private struct MiniCount: View {
    let state: SessionState
    let count: Int

    var body: some View {
        HStack(spacing: 3) {
            Circle().fill(RailTokens.stateColor(state)).frame(width: 6, height: 6)
                .workingPulse(state)
            Text(RailPresentation.countText(count))
                .font(RailTokens.font(RailTokens.fsMeta, .semibold))
                .foregroundStyle(RailTokens.textSecondary)
                .monospacedDigit()
        }
    }
}

/// Project context menu (U07 `w7Dx3`, PRJ-06/08). "Other" has no menu.
struct ProjectContextMenu: View {
    let project: Project
    let actions: ProjectActions
    @Environment(\.superFocusMute) private var superFocusMute
    @Environment(\.popUp) private var popUp

    var body: some View {
        // POL-08: session actions - directly for one session, one submenu per session otherwise.
        if project.sessions.count == 1, let session = project.sessions.first {
            sessionItems(session)
            Divider()
        } else if project.sessions.count > 1 {
            ForEach(project.sessions) { session in
                Menu("\(RailPresentation.projectRowTitle(session)) - \(RailPresentation.stateText(session))") {
                    sessionItems(session)
                    Divider()
                    Button("Remove Session") { actions.removeSession(session.id) }
                }
            }
            Divider()
        }
        if let key = project.key {
            // U07 R-IPC-2 (`A04ID`): Open in Sidepulse Terminal · Open in ▸ (installed hosts).
            let hosts = actions.hosts(key)
            if let openInTerminal = actions.openInTerminal {
                Button("Open in SwitchStation Workspace") { openInTerminal(key) }
            }
            Menu("Open in") {
                ForEach(hosts) { choice in Button(choice.name) { actions.openWith(key, choice) } }
                if !hosts.isEmpty { Divider() }
                Button("Other App…") { actions.openWithOther(key) }
            }
            Divider()
            // ADR-080 SF-1 (`u2t01S`): about this project, so right after Open.
            if superFocusMute.isFocused(projectKey: key) {
                Button { actions.endSuperFocus() } label: { Label("End Super Focus", systemImage: "stop.circle") }
            } else {
                Menu {
                    ForEach(SuperFocus.durations, id: \.self) { minutes in
                        Button(minutes == SuperFocus.defaultMinutes ? "\(minutes) minutes (default)" : "\(minutes) minutes") {
                            actions.superFocus(project, minutes)
                        }
                    }
                } label: {
                    Label("Super Focus", systemImage: "scope")
                }
            }
            // ADR-087 `.pen` B2: right under Super Focus. With All projects every project pops up: checked, not a choice.
            Button { actions.togglePopUp(key) } label: {
                Label(popUp.on(key) ? "✓ Pop Up When Needed" : "Pop Up When Needed", systemImage: "rectangle.portrait.and.arrow.forward")
            }
            .disabled(popUp.mode == .all)
            Divider()
            // ADR-070 R-LIFE-3 / R-LIFE-4 (`Udx9A`).
            if project.terminal != nil, let stop = actions.stopProject {
                Button("Stop Project…") { stop(project) }
            }
            if project.pinned, let setInactive = actions.setInactive {
                Button("Set Inactive") { setInactive(key) }
            }
            if project.terminal != nil || project.pinned { Divider() }
            Button(project.pinned ? "Unpin from Rail" : "Pin to Rail") { actions.togglePin(key) }
            Divider()
            Button("Change Icon…") { actions.changeIcon(project) }
            Button("Reset Icon to Automatic") { actions.resetIcon(key) }
            Divider()
            Button("Reveal in Finder") { actions.revealInFinder(key) }
        }
    }

    @ViewBuilder private func sessionItems(_ session: AgentSession) -> some View {
        Button(RailPresentation.markReviewedTitle) { actions.markReviewed(session.id) }
            .disabled(!RailPresentation.canMarkReviewed(session))
        Button(RailPresentation.canMarkNotWorking(session) ? RailPresentation.notWorkingTitle : RailPresentation.stillWorkingTitle) { actions.markStillWorking(session.id) }
            .disabled(!RailPresentation.canMarkStillWorking(session) && !RailPresentation.canMarkNotWorking(session))
    }
}
