import SwitchStationCore
import SwiftUI

/// U06 · Project Dock - collapsed Rail in project mode (PRJ-03/06/09). Pen frames `EqdQH`,
/// `R0D94v` (drag), `hpdzZ` (no projects); counts as three fixed slots `exkfU` / `OqrrG` (ADR-013 Am. 1).
struct ProjectDockView: View {
    let counts: CollapsedRailContent
    let projects: [Project]
    /// U06 R-HUB-D1: right under the counts, above the projects; nil when Workspace is not installed.
    let hub: HubEntryState?
    let actions: RailActions
    @ObservedObject var layout: RailLayoutModel
    /// R-APP-043 (`.pen` A1): no agent connected yet.
    var setUp = false
    /// R-APP-043 (`.pen` A2 / A3): "Hide inactive projects" is on, and how many projects that leaves out.
    var shortRail = false
    var hiddenCount = 0
    @Environment(\.superFocusMute) private var superFocus
    @State private var hovering = false

    private var pinned: [Project] { projects.filter(\.pinned) }
    private var unpinned: [Project] { projects.filter { !$0.pinned } }

    static let iconHeight: CGFloat = 40
    static let dividerHeight: CGFloat = 9

    var body: some View {
        VStack(spacing: 0) {
            if projects.isEmpty, counts == .neutralHandle {
                Button(action: actions.expand) {
                    NeutralHandle(width: RailTokens.projectDockWidth).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // R-HUB-D4: no projects → handle, Hub.
                if let hub { HubDockIcon(state: hub, open: actions.openHub) }
            } else {
                // Fixed area: counts (expand), Hub, divider (R-HUB-D1 - owner 2026-10-26: Hub belongs with the
                // indicators and never scrolls). Dragging here moves the Rail (ADR-011, R-HUB-D3).
                VStack(spacing: 0) {
                    // ADR-080 SF-2 (`jLBg2`): countdown on top while a Super Focus runs.
                    if let focus = superFocus.focus {
                        SuperFocusCap(focus: focus, width: RailTokens.projectDockWidth, end: actions.endSuperFocus)
                        DockDivider()
                    }
                    // A Button (not onTapGesture): next to the ScrollView, tap gestures did not fire in
                    // the non-activating panel (owner smoke 4c, step B).
                    Button(action: actions.expand) {
                        VStack(spacing: 0) {
                            if case .indicators(let items) = counts {
                                ForEach(items, id: \.state) { item in
                                    CountIndicator(indicator: item, width: RailTokens.projectDockWidth)
                                        .superFocusMuted(superFocus.isActive, opacity: 0.45)
                                }
                            } else {
                                // POL-07: no counts (hidden by the setting, or all zero) - keep a way to expand.
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(RailTokens.textSecondary)
                                    .frame(width: RailTokens.projectDockWidth, height: 22)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Expand Attention Rail")
                    if setUp { SetUpTile(width: RailTokens.projectDockWidth, open: actions.openIntegrations) }
                    if let hub { HubDockIcon(state: hub, open: actions.openHub) }
                    if !projects.isEmpty { DockDivider() }
                }
                .measure(.dockFixed, into: layout)

                ScrollView(.vertical) {
                    column.measure(.dockList, into: layout)
                }
                .scrollIndicators(.never)
                .frame(height: layout.dockScrollHeight)
                // `.pen` A2 / A3: a thin handle while the pointer is on the Rail, or while projects are hidden.
                if hovering || (shortRail && hiddenCount > 0) {
                    ShortRailHandle(short: shortRail, hidden: hiddenCount, toggle: actions.toggleHideInactive)
                }
            }
        }
        .onHover { hovering = $0 }
        .padding(.top, RailTokens.dockTopPadding)
        .padding(.bottom, RailTokens.dockBottomPadding)
        .frame(width: RailTokens.projectDockWidth)
        .railChrome()
    }

    private var column: some View {
        VStack(spacing: 0) {
            ForEach(pinned) { project in icon(project) }
            if !pinned.isEmpty, !unpinned.isEmpty { DockDivider() }
            ForEach(unpinned) { project in icon(project) }
        }
        .overlay(alignment: .topLeading) { dropIndicator }
        .coordinateSpace(name: Self.space)
    }

    private func icon(_ project: Project) -> some View {
        DockIcon(project: project,
                 isDragged: layout.dragging?.key == project.key && project.key != nil,
                 actions: actions.project,
                 drag: dragGesture(for: project))
    }

    // MARK: drag to reorder (U06 R4)

    static let space = "dockColumn"

    private func dragGesture(for project: Project) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard let key = project.key else { return }
                layout.dragging = DockDrag(key: key, wasPinned: project.pinned, y: value.location.y,
                                           insertion: insertion(forY: value.location.y, dragging: key))
            }
            .onEnded { _ in
                if let drag = layout.dragging, let index = drag.insertion {
                    // Anchor on the visible icon below the drop point, so hidden pinned projects keep
                    // their place in the full order (ADR-018 R-HIDE-4).
                    let others = pinned.compactMap(\.key).filter { $0 != drag.key }
                    actions.project.pin(drag.key, index < others.count ? others[index] : nil)
                }
                layout.dragging = nil
            }
    }

    /// Insertion index into the pinned list for a pointer at `y`, or `nil` if the pointer is below
    /// the pinned zone (dragging a pinned icon out of the zone never unpins it).
    private func insertion(forY y: CGFloat, dragging key: String) -> Int? {
        let pinnedKeys = pinned.compactMap(\.key)
        let zoneBottom = CGFloat(pinnedKeys.count) * Self.iconHeight
            + (pinnedKeys.isEmpty ? 0 : Self.dividerHeight) + Self.iconHeight / 2
        guard y <= zoneBottom else { return nil }
        let before = pinnedKeys.enumerated().filter { index, other in
            other != key && (CGFloat(index) + 0.5) * Self.iconHeight < y
        }.count
        if let current = pinnedKeys.firstIndex(of: key), current == before { return nil }
        return before
    }

    @ViewBuilder private var dropIndicator: some View {
        if let drag = layout.dragging, let index = drag.insertion {
            let others = pinned.compactMap(\.key).filter { $0 != drag.key }
            let original = pinned.compactMap(\.key)
            // Boundary in the current (undragged) layout: after the `index`-th remaining pinned icon.
            let anchorKey = index == 0 ? nil : others[index - 1]
            let row = anchorKey.flatMap { original.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            Capsule()
                .fill(RailTokens.stateWorking)
                .frame(width: 28, height: 2)
                .offset(x: 8, y: CGFloat(row) * Self.iconHeight - 1)
                .allowsHitTesting(false)
        }
    }
}

/// One project in the dock (`component.project-icon` `seSYc`, 44 × 40).
private struct DockIcon<G: Gesture>: View {
    let project: Project
    let isDragged: Bool
    let actions: ProjectActions
    let drag: G
    @EnvironmentObject private var icons: ProjectIconStore
    @Environment(\.activeFocus) private var focus
    @Environment(\.superFocusMute) private var superFocus
    @State private var hovered = false

    @Environment(\.popUp) private var popUp
    private var isActive: Bool { project.isActive(focus) }
    private var muted: Bool { superFocus.mutes(projectKey: project.key) }
    private var focused: Bool { superFocus.isFocused(projectKey: project.key) }
    private var tooltip: String {
        let popsUp = popUp.on(project.key) ? "\nPops up when needed" : ""
        if project.isBackground, let terminal = project.terminal {
            return "\(project.name)\nRunning in background · \(terminal.terminalCount) terminal\(terminal.terminalCount == 1 ? "" : "s")" + popsUp
        }
        return project.name + popsUp
    }
    /// ADR-070 R-LIFE-1 (`kFflZ`): open 100% · background 70% + ▶ · not running 40%.
    private var stateOpacity: Double {
        project.isRunning ? (project.isBackground ? 0.7 : 1) : 0.4
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isActive {
                RoundedRectangle(cornerRadius: 8).fill(RailTokens.surfaceHover)
                    .frame(width: 40, height: 38).offset(x: 2, y: 1)
                ActiveMarker().offset(x: 1, y: 12)
            }
            if focused {
                // ADR-080 SF-2 (`ng3w2`): the focused project's ring.
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(RailTokens.stateWorking, lineWidth: 2)
                    .shadow(color: RailTokens.stateWorking.opacity(0.45), radius: 5)
                    .frame(width: 34, height: 34)
                    .offset(x: 5, y: 3)
            }
            ProjectIconView(source: icons.source(for: project), size: 28)
                .offset(x: 8, y: 6)
            if popUp.marks(project.key) {
                // ADR-087 `.pen` B1 V4: the Pop Up arc inside the icon's top-left corner.
                PopUpMark(source: icons.source(for: project), size: 28).offset(x: 8, y: 6)
            }
            if let badge = project.badgeState {
                Circle()
                    .fill(RailTokens.stateColor(badge))
                    .overlay(Circle().stroke(RailTokens.surfaceBg, lineWidth: 2))
                    .frame(width: 10, height: 10)
                    .workingPulse(muted ? nil : badge)
                    .offset(x: 29, y: 3)
            }
            if project.sessionCount >= 2 {
                Text(project.sessionCount > 9 ? "9+" : String(project.sessionCount))
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(RailTokens.textSecondary)
                    .padding(.horizontal, 3)
                    .frame(minWidth: 12, minHeight: 13)
                    .background(Capsule().fill(RailTokens.surfaceRaised))
                    .overlay(Capsule().stroke(RailTokens.surfaceBorder, lineWidth: 1))
                    .offset(x: 27, y: 24)
            }
        }
        .frame(width: RailTokens.projectDockWidth, height: ProjectDockView.iconHeight, alignment: .topLeading)
        .opacity(isDragged ? 0.45 : stateOpacity)
        .superFocusMuted(muted)
        .overlay(alignment: .topLeading) {
            if project.isBackground {
                // `kFflZ`: the background mark sits bottom-left.
                Image(systemName: "play.fill")
                    .font(.system(size: 5.5, weight: .semibold))
                    .foregroundStyle(RailTokens.textSecondary)
                    .frame(width: 13, height: 13)
                    .background(Circle().fill(RailTokens.surfaceBg))
                    .overlay(Circle().strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
                    .offset(x: 4, y: 24)
            }
        }
        .background(Rectangle().fill(hovered && !isDragged ? RailTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .railTooltip(tooltip)
        .onTapWithFrame { frame in actions.click(project, frame) }
        .simultaneousGesture(drag)
        .contextMenu { ProjectContextMenu(project: project, actions: actions) }
        .help(project.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tooltip.replacingOccurrences(of: "\n", with: ", "))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}

/// The Hub entry (`component.hub-icon` `wkcRw`, 44 × 40): project-tile family, ink tile + grid (A · Grid).
/// U24 T-CC-06 (`.pen` `EgbcV`): a yellow count of things waiting for the owner; clicking then opens Attention.
private struct HubDockIcon: View {
    let state: HubEntryState
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        // A Button, like the counts above it: tap gestures next to the ScrollView do not fire in the
        // non-activating panel (owner smoke 4c, step B).
        Button(action: open) { tile }
            .buttonStyle(.plain)
    }

    private var tile: some View {
        ZStack(alignment: .topLeading) {
            if state.isActive {
                RoundedRectangle(cornerRadius: 8).fill(RailTokens.surfaceHover)
                    .frame(width: 40, height: 38).offset(x: 2, y: 1)
                ActiveMarker().offset(x: 1, y: 12)
            }
            HubTile(size: 28).offset(x: 8, y: 6)
            if state.attention > 0 {
                Text(state.attention > 99 ? "99+" : "\(state.attention)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(RailTokens.stateNeedsInput))
                    .overlay(Capsule().stroke(.white, lineWidth: 1.5))
                    .offset(x: 26, y: 2)
            }
        }
        .frame(width: RailTokens.projectDockWidth, height: ProjectDockView.iconHeight, alignment: .topLeading)
        .background(Rectangle().fill(hovered ? RailTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .railTooltip("Hub")
        .help("Hub")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.attention > 0 ? "Hub - \(state.attention) waiting for you" : "Hub - all projects")
        .accessibilityAddTraits(state.isActive ? [.isButton, .isSelected] : .isButton)
    }
}

/// Ink tile + grid glyph (U18 symbol A · Grid). Same in light and dark; a faint white edge on dark surfaces.
struct HubTile: View {
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: (size * 0.25).rounded(), style: .continuous)
        shape.fill(Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255))
            .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .overlay(Image(systemName: "square.grid.2x2").font(.system(size: size * 0.5, weight: .medium))
                .foregroundStyle(.white))
            .frame(width: size, height: size)
    }
}

private struct DockDivider: View {
    var body: some View {
        Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
            .padding(.vertical, 4).padding(.horizontal, 10)
            .frame(width: RailTokens.projectDockWidth)
    }
}

/// R-APP-043 (`.pen` A2 / A3): the short-Rail handle at the dock's bottom. Full Rail: a thin pill with a chevron up
/// ("Show active projects only"); short Rail: "+N" with a chevron down. Flips "Hide inactive projects".
private struct ShortRailHandle: View {
    let short: Bool
    let hidden: Int
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 2) {
                Image(systemName: short ? "chevron.down" : "chevron.up").font(.system(size: 7, weight: .bold))
                if short && hidden > 0 { Text("+\(hidden)").font(.system(size: 9, weight: .bold)) }
            }
            .foregroundStyle(RailTokens.textSecondary)
            .frame(width: short && hidden > 0 ? 34 : 26, height: short && hidden > 0 ? 16 : 9)
            .background(Capsule().fill(RailTokens.surfaceHover))
            .overlay(Capsule().strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
            .frame(width: RailTokens.projectDockWidth, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .railTooltip(short ? "\(hidden) project\(hidden == 1 ? "" : "s") hidden: no running session. Click to show all."
                           : "Show active projects only. Hides projects with no running session; click again to show all.")
        .help(short ? "Show all projects" : "Show active projects only")
        .accessibilityLabel(short ? "Show all projects, \(hidden) hidden" : "Show active projects only")
    }
}
