import SwitchStationCore
import SwiftUI

/// Callbacks from the Rail views. Views hold no business logic (Tech Spec §21).
struct RailActions {
    var expand: () -> Void
    var collapse: () -> Void
    var switchTo: (String) -> Void
    /// Drag-to-reorder (POL-03): session id, insertion slot, ids of its visible group in display order.
    var move: (String, Int, [String]) -> Void
    var markDone: (String) -> Void
    var markStillWorking: (String) -> Void
    var remove: (String) -> Void
    var openAccessibilitySettings: () -> Void
    var setDisplayMode: (RailDisplayMode) -> Void
    var project: ProjectActions
    /// Hub entry clicked (T-HUB-08).
    var openHub: () -> Void = {}
    /// ADR-080: the countdown, the expanded strip and the menu bar end Super Focus.
    var endSuperFocus: () -> Void = {}
    /// R-APP-043 (`.pen` A1): the Set up tile opens Integrations.
    var openIntegrations: () -> Void = {}
    /// R-APP-043 (`.pen` A2 / A3): the handle at the dock's bottom flips "Hide inactive projects".
    var toggleHideInactive: () -> Void = {}
}

/// The Rail's Hub entry when it is shown (U06 R-HUB-D1, U08 R-HUB-E1): active while the Hub window is key.
struct HubEntryState: Equatable {
    var isActive: Bool
    /// U24 Attention count (T-CC-06); 0 hides the mark.
    var attention: Int = 0
}

/// Project-mode actions (U06–U09). `anchor` is the clicked view's frame in the Rail's coordinate
/// space (SwiftUI global, top-left origin); the panel controller converts it to screen coordinates.
struct ProjectActions {
    var click: (Project, CGRect) -> Void
    var togglePin: (String) -> Void
    /// Pins the key right before the anchor key, or last when `nil` (ADR-018 R-HIDE-4).
    var pin: (String, String?) -> Void
    var changeIcon: (Project) -> Void
    var resetIcon: (String) -> Void
    var revealInFinder: (String) -> Void
    /// T-IPC: open / focus in Sidepulse Terminal (`nil` = not installed), other installed hosts.
    var openInTerminal: ((String) -> Void)? = nil
    var hosts: (String) -> [HostChoice] = { _ in [] }
    var openWith: (String, HostChoice) -> Void = { _, _ in }
    var openWithOther: (String) -> Void = { _ in }
    /// Session actions offered from the project's context menu (POL-08).
    var markReviewed: (String) -> Void = { _ in }
    var markStillWorking: (String) -> Void = { _ in }
    var removeSession: (String) -> Void = { _ in }
    /// ADR-070 (`Udx9A`): end the project's Workspace terminals after a confirmation; leave the Rail (stay in Hub).
    var stopProject: ((Project) -> Void)? = nil
    var setInactive: ((String) -> Void)? = nil
    /// ADR-080 SF-1: start Super Focus on the project for N minutes; end the running one.
    var superFocus: (Project, Int) -> Void = { _, _ in }
    var endSuperFocus: () -> Void = {}
    /// ADR-087 (`.pen` B2): the project menu's Pop Up When Needed switch.
    var togglePopUp: (String) -> Void = { _ in }
}

/// Rail presentation state owned by `RailPanelController`.
@MainActor
final class RailLayoutModel: ObservableObject {
    @Published var expanded = false
    /// Height cap for the expanded Rail and the dock, from the main screen (ADR-017, U02 R1). Set by
    /// `RailPanelController` on every relayout, so it follows resolution / Dock / menu bar changes.
    @Published var maxHeight: CGFloat = RailTokens.expandedMaxHeightFloor
    /// Measured heights used to size the scrolling list (`maxHeight` overall - U02 R1).
    @Published var headerHeight: CGFloat = 0
    @Published var listHeight: CGFloat = 0
    /// Project dock: fixed counts block and the scrolling icon column (U06 R5).
    @Published var dockFixedHeight: CGFloat = 0
    @Published var dockListHeight: CGFloat = 0
    /// Drag-to-reorder state in the dock (U06 R4).
    @Published var dragging: DockDrag?
    /// Natural size of the rendered Rail content.
    @Published var contentSize: CGSize = .zero

    var scrollHeight: CGFloat {
        let available = maxHeight - headerHeight - RailTokens.legendHeight
        return max(0, min(listHeight, available))
    }

    var dockScrollHeight: CGFloat {
        // The whole dock, paddings included, stays within the cap (ADR-017).
        let available = maxHeight - dockFixedHeight - RailTokens.dockTopPadding - RailTokens.dockBottomPadding
        return max(0, min(dockListHeight, available))
    }
}

struct DockDrag: Equatable {
    let key: String
    let wasPinned: Bool
    /// Pointer position in the icon column's coordinate space.
    var y: CGFloat
    /// Insertion index into the pinned list, or `nil` when the drop would change nothing.
    var insertion: Int?
}

struct RailRootView: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var accessibility: AccessibilityService
    @ObservedObject var layout: RailLayoutModel
    @ObservedObject var settings: ProjectSettings
    @ObservedObject var focus: FocusTracker
    let icons: ProjectIconStore
    @ObservedObject var notifications: NotificationSettings
    let permission: NotificationPermissionService
    @ObservedObject var terminal: TerminalBridge
    @ObservedObject var integrations: IntegrationService
    @ObservedObject var superFocus: SuperFocusController
    var actions: RailActions
    /// R-APP-012: hover reports for the Rail's own icon tooltip.
    var tooltip = RailTooltipHover()

    var body: some View {
        // ADR-013 (+ Am. 1 for the dock): fixed slots, so the Rail keeps its height as counts come and go.
        let counts = CollapsedRailContent.fixedSlots(needsInput: store.needsInputCount,
                                                     needsFeedback: store.needsFeedbackCount,
                                                     working: store.workingCount)
        let projects = self.projects
        let mute = superFocusMute(projects)
        Group {
            switch (settings.displayMode, layout.expanded) {
            case (.state, false):
                CollapsedRailView(content: counts, expand: actions.expand, endSuperFocus: actions.endSuperFocus,
                                  setUp: needsSetup ? actions.openIntegrations : nil)
            case (.state, true):
                ExpandedRailView(mode: .state, accessibilityTrusted: accessibility.isTrusted, actions: actions,
                                 layout: layout, update: terminal.update) {
                    StateSectionsList(sections: RailPresentation.visibleSections(store.sections),
                                      accessibilityTrusted: accessibility.isTrusted, actions: actions)
                }
            case (.project, false):
                // POL-05: the summary counts can be hidden in Project view.
                ProjectDockView(counts: settings.showProjectDockCounts ? counts : .neutralHandle, projects: projects,
                                hub: hubEntry, actions: actions, layout: layout, setUp: needsSetup,
                                shortRail: settings.hideInactiveProjects, hiddenCount: hiddenProjectCount(shown: projects.count))
            case (.project, true):
                ExpandedRailView(mode: .project, accessibilityTrusted: accessibility.isTrusted, actions: actions,
                                 layout: layout, update: terminal.update) {
                    ProjectSectionsList(projects: projects, hub: hubEntry, accessibilityTrusted: accessibility.isTrusted,
                                        actions: actions)
                }
            }
        }
        .environmentObject(icons)
        .environmentObject(notifications)
        .environmentObject(permission)
        .environment(\.workingPulseEnabled, settings.animateWorkingIndicator)
        .environment(\.activeFocus, focus.active)
        .environment(\.missionBadges, terminal.missionBadges)
        .environment(\.railTooltip, tooltip)
        .environment(\.superFocusMute, mute)
        .environment(\.popUp, PopUpState(mode: notifications.popUpMode, chosen: notifications.popUpProjects))
        .environmentObject(superFocus.clock)
        .fixedSize()
        // The panel is sized from this measurement of the rendered content (no off-screen copy,
        // which lagged behind state changes). Content stays pinned top-right while the panel animates.
        .reportSize { layout.contentSize = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

extension RailRootView {
    /// T-HUB-07: first item of the Projects area, only when Workspace is installed.
    var hubEntry: HubEntryState? {
        HubEntryRules.showsOnRail(workspaceInstalled: terminal.isInstalled, displayMode: settings.displayMode)
            ? HubEntryState(isActive: terminal.hubIsKey, attention: notifications.showHubAttentionCount ? terminal.attentionCount : 0) : nil
    }

    /// R-APP-043 (`.pen` A1): no agent integration installed yet.
    var needsSetup: Bool { IntegrationSetup.needsSetup(Array(integrations.statuses.values)) }

    /// Projects the short Rail leaves out (`.pen` A3: "+N" on the handle).
    func hiddenProjectCount(shown: Int) -> Int {
        guard settings.hideInactiveProjects else { return 0 }
        let all = ProjectGrouping.projects(sessions: store.visibleSessions.values, pinned: settings.railPinned,
                                           terminals: terminal.presence, names: settings.projectNames)
        return max(0, all.count - shown)
    }

    /// ADR-080: which project is focused and which sessions are muted, recomputed only when sessions or the focus change.
    func superFocusMute(_ projects: [Project]) -> SuperFocusMute {
        guard let focus = superFocus.focus else { return SuperFocusMute() }
        let muted = projects.filter { focus.mutes(projectKey: $0.key) }.flatMap { $0.sessions.map(\.id) }
        return SuperFocusMute(focus: focus, mutedSessionIDs: Set(muted))
    }

    /// Dock + expanded list (U06 / U08); empty projects drop out when "Hide inactive projects" is on (ADR-018).
    var projects: [Project] {
        ProjectGrouping.visible(
            ProjectGrouping.projects(sessions: store.visibleSessions.values, pinned: settings.railPinned,
                                     terminals: terminal.presence, names: settings.projectNames),
            hideInactive: settings.hideInactiveProjects)
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

enum MeasuredPart: Sendable {
    case header
    case list
    case dockFixed
    case dockList
}

extension RailLayoutModel {
    func update(_ part: MeasuredPart, height: CGFloat) {
        switch part {
        case .header: if abs(headerHeight - height) > 0.5 { headerHeight = height }
        case .list: if abs(listHeight - height) > 0.5 { listHeight = height }
        case .dockFixed: if abs(dockFixedHeight - height) > 0.5 { dockFixedHeight = height }
        case .dockList: if abs(dockListHeight - height) > 0.5 { dockListHeight = height }
        }
    }
}

extension View {
    /// Reports this view's height to the layout model whenever it changes.
    func measure(_ part: MeasuredPart, into model: RailLayoutModel) -> some View {
        background(GeometryReader { proxy in Color.clear.preference(key: HeightKey.self, value: proxy.size.height) })
            .onPreferenceChange(HeightKey.self) { height in
                MainActor.assumeIsolated { model.update(part, height: height) }
            }
    }
}

/// Tap that also reports the view's frame in the hosting view (SwiftUI global space), used to anchor
/// the project popover next to the clicked icon.
private struct TapWithFrame: ViewModifier {
    let action: (CGRect) -> Void
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { frame = proxy.frame(in: .global) }
                    .onChange(of: proxy.frame(in: .global)) { _, new in frame = new }
            })
            .onTapGesture { action(frame) }
    }
}

extension View {
    func onTapWithFrame(_ action: @escaping (CGRect) -> Void) -> some View {
        modifier(TapWithFrame(action: action))
    }
}

extension View {
    /// Reports the view's rendered size whenever it changes.
    func reportSize(_ update: @escaping @MainActor (CGSize) -> Void) -> some View {
        onGeometryChange(for: CGSize.self) { proxy in proxy.size } action: { size in
            MainActor.assumeIsolated { update(size) }
        }
    }
}
