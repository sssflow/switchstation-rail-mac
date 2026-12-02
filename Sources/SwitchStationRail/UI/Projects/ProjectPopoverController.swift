import AppKit
import SwitchStationCore
import Combine
import SwiftUI

/// U07 · Project popover (PRJ-04). A second non-activating panel to the left of the Rail, so the
/// editor keeps keyboard focus. Closes on click outside, Esc, a session switch, or when the
/// project runs out of sessions (U07 R3, §5).
@MainActor
final class ProjectPopoverController {
    private let panel = RailPanel()
    private let environment: AppEnvironment
    private var hosting: NSHostingController<ProjectPopoverRoot>!
    private let model = PopoverModel()
    private var monitors: [Any] = []
    private var cancellables: Set<AnyCancellable> = []
    private var anchor: CGRect = .zero

    /// Called when a session row is clicked (switch + Rail collapse policy live in the Rail controller).
    var onSwitch: (String) -> Void = { _ in }
    /// The Sidepulse Terminal row (U07 R-IPC-1); opening lives in the Rail controller too.
    var onOpenTerminal: (String) -> Void = { _ in }

    var isShown: Bool { model.projectID != nil }
    var shownProjectID: String? { model.projectID }

    init(environment: AppEnvironment) {
        self.environment = environment
        let root = ProjectPopoverRoot(store: environment.store, settings: environment.projectSettings,
                                      accessibility: environment.accessibility, model: model, focus: environment.focus,
                                      terminal: environment.terminal, icons: environment.icons, actions: .init())
        var live = root
        live.actions = makeActions()
        hosting = NSHostingController(rootView: live)
        hosting.sizingOptions = []
        panel.contentViewController = hosting
        panel.hasShadow = true

        // Close when the project disappears or has no sessions left; otherwise resize to content.
        environment.store.objectWillChange.merge(with: environment.projectSettings.objectWillChange,
                                                 environment.terminal.objectWillChange.eraseToAnyPublisher(),
                                                 model.$contentSize.map { _ in () }.eraseToAnyPublisher())
            .sink { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
            }
            .store(in: &cancellables)
    }

    func toggle(projectID: String, anchor: CGRect) {
        if model.projectID == projectID { close(); return }
        show(projectID: projectID, anchor: anchor)
    }

    func show(projectID: String, anchor: CGRect) {
        self.anchor = anchor
        model.projectID = projectID
        // Provisional frame left of the anchor; the content then reports its size and refresh() fits it.
        if !panel.isVisible {
            panel.setFrame(CGRect(x: anchor.minX - ProjectPopoverRoot.totalWidth - 2, y: anchor.midY - 60,
                                  width: ProjectPopoverRoot.totalWidth, height: 120), display: false)
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.refresh(); self.panel.orderFrontRegardless() } }
        installMonitors()
    }

    func close() {
        guard model.projectID != nil else { return }
        model.projectID = nil
        panel.orderOut(nil)
        removeMonitors()
    }

    private func currentProject() -> Project? {
        guard let id = model.projectID else { return nil }
        return ProjectPopoverRoot.project(id: id, store: environment.store, settings: environment.projectSettings,
                                          terminal: environment.terminal)
    }

    private func refresh() {
        guard let id = model.projectID else { return }
        guard let project = currentProject(), !project.sessions.isEmpty else { close(); return }
        let size = model.contentSize
        guard size.height > 0 else { return }
        let usable = (NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.screens[0]).visibleFrame
        let height = ceil(min(size.height, usable.height))
        var y = anchor.midY - height / 2
        y = min(max(y, usable.minY), usable.maxY - height)
        let frame = CGRect(x: anchor.minX - ProjectPopoverRoot.totalWidth - 2, y: y,
                           width: ProjectPopoverRoot.totalWidth, height: height)
        model.arrowY = height - (anchor.midY - y)  // from the top, SwiftUI space
        if frame != panel.frame { panel.setFrame(frame, display: true) }
        panel.invalidateShadow()
    }

    private func makeActions() -> PopoverActions {
        PopoverActions(
            switchTo: { [weak self] id in
                // U10 R5: with "Keep Rail open" the popover stays too, so the next session is one click away.
                guard let self else { return }
                if !self.environment.projectSettings.keepRailOpenAfterSwitch { self.close() }
                self.onSwitch(id)
            },
            markDone: { [weak self] id in self?.environment.store.markDone(id) },
            markStillWorking: { [weak self] id in self?.environment.store.toggleStillWorking(id) },
            remove: { [weak self] id in self?.environment.store.remove(id) },
            togglePin: { [weak self] key in
                guard let settings = self?.environment.projectSettings else { return }
                settings.isPinned(key) ? settings.unpin(key) : settings.pin(key)
            },
            reveal: { [weak self] key in
                self?.close()
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: key)])
            },
            openTerminal: { [weak self] key in
                self?.close()
                self?.onOpenTerminal(key)
            }
        )
    }

    // MARK: outside click / Esc

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        // Clicks in other apps.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(m) }
        // Clicks in our own windows outside the popover (the Rail's own handler runs after this).
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.panel { self.closeUnlessReopening(event) }
            }
            return event
        }) { monitors.append(m) }
        // Esc (global key events are delivered only while Accessibility is granted).
        let esc: (NSEvent) -> Void = { [weak self] event in
            if event.keyCode == 53 { MainActor.assumeIsolated { self?.close() } }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: esc) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { esc($0); return $0 }) { monitors.append(m) }
    }

    /// A click on the same project icon is handled by `toggle`, so don't close first.
    private func closeUnlessReopening(_ event: NSEvent) {
        let point = event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? NSEvent.mouseLocation
        if anchor.contains(point) { return }
        close()
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}

@MainActor
final class PopoverModel: ObservableObject {
    @Published var projectID: String?
    @Published var arrowY: CGFloat = 20
    @Published var contentSize: CGSize = .zero
}

struct PopoverActions {
    var switchTo: (String) -> Void = { _ in }
    var markDone: (String) -> Void = { _ in }
    var markStillWorking: (String) -> Void = { _ in }
    var remove: (String) -> Void = { _ in }
    var togglePin: (String) -> Void = { _ in }
    var reveal: (String) -> Void = { _ in }
    /// U07 R-IPC-1: the Sidepulse Terminal row.
    var openTerminal: (String) -> Void = { _ in }
}

struct ProjectPopoverRoot: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var settings: ProjectSettings
    @ObservedObject var accessibility: AccessibilityService
    @ObservedObject var model: PopoverModel
    @ObservedObject var focus: FocusTracker
    @ObservedObject var terminal: TerminalBridge
    let icons: ProjectIconStore
    var actions: PopoverActions

    /// The project as the Rail shows it.
    static func project(id: String, store: SessionStore, settings: ProjectSettings, terminal: TerminalBridge) -> Project? {
        ProjectGrouping.projects(sessions: store.visibleSessions.values, pinned: settings.railPinned,
                                 terminals: terminal.presence, names: settings.projectNames)
            .first { $0.id == id }
    }

    static let arrowWidth: CGFloat = 8
    static let totalWidth = RailTokens.popoverWidth + arrowWidth

    var body: some View {
        let project = model.projectID.flatMap { Self.project(id: $0, store: store, settings: settings, terminal: terminal) }
        HStack(alignment: .top, spacing: 0) {
            if let project {
                ProjectPopoverView(project: project, accessibilityTrusted: accessibility.isTrusted, actions: actions)
            }
            PopoverArrow()
                .fill(RailTokens.surfaceBg)
                .overlay(PopoverArrow(open: true).stroke(RailTokens.surfaceBorder, lineWidth: 1))
                .frame(width: Self.arrowWidth, height: 16)
                .offset(x: -1, y: max(12, model.arrowY - 8))
        }
        .fixedSize()
        .reportSize { model.contentSize = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environmentObject(icons)
        .environment(\.workingPulseEnabled, settings.animateWorkingIndicator)
        .environment(\.activeFocus, focus.active)
    }
}

/// Small triangle pointing right, toward the clicked icon.
private struct PopoverArrow: Shape {
    var open = false

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        if !open { p.closeSubpath() }
        return p
    }
}

/// Popover content (`TLbS1` › Popover).
struct ProjectPopoverView: View {
    let project: Project
    let accessibilityTrusted: Bool
    let actions: PopoverActions
    @EnvironmentObject private var icons: ProjectIconStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                ProjectIconView(source: icons.source(for: project), size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(project.name)
                        .font(RailTokens.font(RailTokens.fsBody, .bold))
                        .foregroundStyle(RailTokens.textPrimary)
                        .lineLimit(1)
                    if let key = project.key {
                        Text(ProjectIdentity.abbreviatedPath(key))
                            .font(RailTokens.font(RailTokens.fsCaption))
                            .foregroundStyle(RailTokens.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let key = project.key {
                    Button { actions.togglePin(key) } label: {
                        Image(systemName: project.pinned ? "pin.fill" : "pin")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(project.pinned ? RailTokens.textPrimary : RailTokens.textTertiary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverFillStyle())
                    .help(project.pinned ? "Unpin from Rail" : "Pin to Rail")
                }
            }
            .padding(EdgeInsets(top: 10, leading: 12, bottom: 8, trailing: 10))

            Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)

            if let presence = project.terminal, let key = project.key {
                TerminalWorkspaceRow(presence: presence, large: true) { actions.openTerminal(key) }
                    .padding(EdgeInsets(top: 6, leading: 6, bottom: 0, trailing: 6))
            }

            VStack(spacing: 0) {
                ForEach(project.sessions) { session in
                    SessionRowView(session: session, accessibilityTrusted: accessibilityTrusted,
                                   actions: rowActions,
                                   title: RailPresentation.projectRowTitle(session),
                                   subtitle: RailPresentation.projectRowSubtitle(session))
                }
            }
            .padding(EdgeInsets(top: 4, leading: 6, bottom: 0, trailing: 6))

            if let key = project.key {
                Button { actions.reveal(key) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                        Text("Reveal in Finder")
                            .font(RailTokens.font(RailTokens.fsMeta))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(RailTokens.textSecondary)
                    .padding(EdgeInsets(top: 6, leading: 12, bottom: 2, trailing: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 6)
        .frame(width: RailTokens.popoverWidth)
        .background(RoundedRectangle(cornerRadius: RailTokens.radiusRail).fill(RailTokens.surfaceBg))
        .overlay(RoundedRectangle(cornerRadius: RailTokens.radiusRail).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
    }

    private var rowActions: RailActions {
        RailActions(expand: {}, collapse: {}, switchTo: actions.switchTo, move: { _, _, _ in },
                    markDone: actions.markDone, markStillWorking: actions.markStillWorking, remove: actions.remove, openAccessibilitySettings: {},
                    setDisplayMode: { _ in },
                    project: ProjectActions(click: { _, _ in }, togglePin: { _ in }, pin: { _, _ in },
                                            changeIcon: { _ in }, resetIcon: { _ in }, revealInFinder: { _ in }))
    }
}
