import AppKit
import SwitchStationCore
import Combine
import SwiftUI

/// Borderless, non-activating, floating panel (HUD-01, SPIKE-01/05). Never key or main, so the
/// editor keeps keyboard focus.
final class RailPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // MARK: vertical move (ADR-011, MOVE-01/02)

    enum DragEvent {
        case began
        /// Pointer travel since the press, in screen points (y up).
        case moved(dy: CGFloat)
        case ended
    }

    /// Whether a press at this point (content coordinates, origin top-left) may move the Rail.
    var dragZone: ((CGPoint) -> Bool)?
    var onDrag: ((DragEvent) -> Void)?
    /// Any press on the Rail (click, drag, move, context menu): the tooltip steps aside (R-TIP-3).
    var onPress: (() -> Void)?
    private var pressLocation: CGPoint?
    private var dragging = false

    /// Mouse events are looked at before SwiftUI: a press that travels ≥ 4 pt vertically inside the
    /// drag zone moves the panel instead of reaching the content. Its release is moved to the panel's
    /// bottom-left corner (no control there) so the pressed Button does not fire; taps on the Rail
    /// itself are ignored by the controller right after a drag.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .rightMouseDown, .otherMouseDown:
            onPress?()
        case .leftMouseDown:
            onPress?()
            dragging = false
            let point = event.locationInWindow
            let inZone = dragZone?(CGPoint(x: point.x, y: frame.height - point.y)) ?? false
            pressLocation = inZone ? NSEvent.mouseLocation : nil
        case .leftMouseDragged:
            if let start = pressLocation {
                let now = NSEvent.mouseLocation
                if !dragging, RailPosition.isDrag(from: start, to: now) {
                    dragging = true
                    onDrag?(.began)
                }
                if dragging {
                    onDrag?(.moved(dy: now.y - start.y))
                    return
                }
            }
        case .leftMouseUp:
            let wasDragging = dragging
            pressLocation = nil
            dragging = false
            if wasDragging {
                onDrag?(.ended)
                if let cancel = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: 1, y: 1),
                                                   modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                                                   windowNumber: event.windowNumber, context: nil,
                                                   eventNumber: event.eventNumber, clickCount: event.clickCount,
                                                   pressure: 0) {
                    super.sendEvent(cancel)
                }
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }
}

/// Owns the Rail panel: anchoring, collapsed/expanded/hidden state and sizing (HUD-01, HUD-03).
@MainActor
final class RailPanelController {
    private let panel = RailPanel()
    private var hosting: NSHostingController<RailRootView>!
    /// R-APP-043: the Set up tile opens Integrations (the menu bar owns that window; set by the app delegate).
    var openIntegrations: () -> Void = {}
    private let layout = RailLayoutModel()
    private let environment: AppEnvironment
    private var cancellables: Set<AnyCancellable> = []
    private var relayoutScheduled = false
    private var pendingAnimation = false
    /// Last frame requested (the panel's own frame lags behind while animating).
    private var targetFrame: CGRect = .zero
    /// MOVE-01/02: top edge when the drag started; clicks are ignored right after a drag ends.
    private var dragStartTop: CGFloat = 0
    private var suppressClicksUntil = Date.distantPast
    /// Window managers (e.g. Magnet) treat the Rail drag as a window drag and snap the panel on release.
    private var holdPositionUntil = Date.distantPast

    private let popover: ProjectPopoverController
    /// ADR-080: "Leave Super Focus?" and the recap.
    private let superFocusPanel: SuperFocusPanelController
    /// R-APP-012: the Rail's own tooltip beside dock icons.
    private var tooltip: RailTooltipController!
    private var hostMenu: HostMenu?
    private let iconPicker: IconPickerWindowController

    private(set) var isVisible = false
    /// FIT-02 (ADR-023): the band the Rail owns starts at the collapsed Rail, whatever the current state.
    var collapsedWidth: CGFloat {
        environment.projectSettings.displayMode == .project ? RailTokens.projectDockWidth : RailTokens.collapsedWidth
    }
    /// FIT-04: the toast sits beside the Rail as it is drawn now.
    var frame: CGRect { targetFrame == .zero ? panel.frame : targetFrame }
    /// ADR-016 (FS-03): stepped aside for a full-screen app. Separate from `isVisible` (the user's
    /// Show / Hide choice, MBR-02), which it never changes.
    private var suppressedByFullScreen = false

    init(environment: AppEnvironment) {
        self.environment = environment
        popover = ProjectPopoverController(environment: environment)
        superFocusPanel = SuperFocusPanelController(clock: environment.superFocus.clock)
        iconPicker = IconPickerWindowController(environment: environment)
        let inert = ProjectActions(click: { _, _ in }, togglePin: { _ in }, pin: { _, _ in }, changeIcon: { _ in },
                                   resetIcon: { _ in }, revealInFinder: { _ in })
        let root = RailRootView(store: environment.store, accessibility: environment.accessibility,
                                layout: layout, settings: environment.projectSettings, focus: environment.focus,
                                icons: environment.icons, notifications: environment.notificationSettings,
                                permission: environment.notificationPermission,
                                terminal: environment.terminal,
                                integrations: environment.integrations,
                                superFocus: environment.superFocus,
                                actions: RailActions(expand: {}, collapse: {}, switchTo: { _ in },
                                                     move: { _, _, _ in }, markDone: { _ in }, markStillWorking: { _ in },
                                                     remove: { _ in }, openAccessibilitySettings: {},
                                                     setDisplayMode: { _ in }, project: inert))
        tooltip = RailTooltipController(toScreen: { [weak self] rect in self?.screenRect(fromHosting: rect) ?? rect })
        var live = root
        live.actions = makeActions()
        live.tooltip = tooltip.hover
        hosting = NSHostingController(rootView: live)
        // The controller sizes the panel itself; the hosting view must not resize the window.
        hosting.sizingOptions = []
        panel.contentViewController = hosting
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = .clear

        layout.expanded = environment.preferences.lastRailDisplayState == .expanded

        // Any change in sessions, permission or measured heights → resize on the next run-loop turn.
        environment.store.objectWillChange.sink { [weak self] in self?.scheduleRelayout() }.store(in: &cancellables)
        environment.accessibility.objectWillChange.sink { [weak self] in self?.scheduleRelayout() }.store(in: &cancellables)
        environment.terminal.objectWillChange.sink { [weak self] in self?.scheduleRelayout() }.store(in: &cancellables)
        layout.objectWillChange.sink { [weak self] in self?.scheduleRelayout() }.store(in: &cancellables)
        environment.projectSettings.objectWillChange.sink { [weak self] in self?.scheduleRelayout() }.store(in: &cancellables)
        environment.icons.objectWillChange.sink { [weak self] in self?.scheduleRelayout() }.store(in: &cancellables)
        environment.superFocus.objectWillChange.sink { [weak self] in self?.scheduleRelayout() }.store(in: &cancellables)
        environment.superFocus.onRecap = { [weak self] recap in self?.showSuperFocusRecap(recap) }
        popover.onSwitch = { [weak self] id in self?.switchToSession(id) }
        popover.onOpenTerminal = { [weak self] root in self?.openInTerminal(root) }
        // Diagnostic (MOVE-01 smoke): log any panel move we did not ask for.
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: panel)
            .sink { [weak self] _ in
                guard let self else { return }
                let f = self.panel.frame, t = self.targetFrame
                if abs(f.minX - t.minX) > 1 || abs(f.maxY - t.maxY) > 1 {
                    // Right after a drag nothing else may move the Rail (window managers such as Magnet
                    // snap it on release): put it back where it was dropped.
                    if Date() < self.holdPositionUntil { self.panel.setFrame(t, display: true) }
                    AppLog.write("rail panel moved outside layout: frame=\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height)) target=\(Int(t.minX)),\(Int(t.minY)) \(Int(t.width))×\(Int(t.height))")
                }
            }
            .store(in: &cancellables)
        panel.dragZone = { [weak self] point in self?.isInDragZone(point) ?? false }
        panel.onDrag = { [weak self] event in self?.handleDrag(event) }
        panel.onPress = { [weak self] in self?.tooltip.suppress() }
        // MOVE-04: Reset (menu bar or Settings) glides back to the default height.
        environment.projectSettings.$railTopFraction.dropFirst().filter { $0 == nil }
            .sink { [weak self] _ in self?.scheduleRelayout(animated: true) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.relayout(animated: false) }
            .store(in: &cancellables)
        // T-UX-04: menu bar, Settings or the Rail itself - Workspace hears every display-mode change.
        environment.projectSettings.$displayMode.removeDuplicates().dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.environment.terminal.railChanged() } } }
            .store(in: &cancellables)
        environment.fullScreen.$suppressRail.removeDuplicates()
            .sink { [weak self] in self?.setSuppressedByFullScreen($0) }
            .store(in: &cancellables)
    }

    // MARK: visibility (MBR-02)

    func show() {
        isVisible = true
        if targetFrame == .zero, let usable = NSScreen.screens.first?.visibleFrame {
            // Provisional frame so the content renders and reports its size.
            let top = RailPosition.top(fraction: environment.projectSettings.railTopFraction, height: 50, usable: usable)
            panel.setFrame(CGRect(x: usable.maxX - RailTokens.collapsedWidth, y: top - 50,
                                  width: RailTokens.collapsedWidth, height: 50), display: false)
        }
        relayout(animated: false)
        if !suppressedByFullScreen { panel.orderFrontRegardless() }
        environment.terminal.railChanged()
    }

    func hide() {
        isVisible = false
        popover.close()
        tooltip.suppress()
        panel.orderOut(nil)
        environment.terminal.railChanged()
    }

    private func setSuppressedByFullScreen(_ suppressed: Bool) {
        guard suppressed != suppressedByFullScreen else { return }
        suppressedByFullScreen = suppressed
        guard isVisible else { return }
        if suppressed {
            popover.close()
            tooltip.suppress()
            panel.orderOut(nil)
        } else {
            relayout(animated: false)
            panel.orderFrontRegardless()
        }
    }

    // MARK: expand / collapse (HUD-03)

    var isExpanded: Bool { layout.expanded }

    func setExpanded(_ expanded: Bool, animated: Bool = true, reason: String = "") {
        AppLog.debug("rail \(expanded ? "expand" : "collapse") requested (\(reason)) current=\(layout.expanded ? "expanded" : "collapsed")")
        guard layout.expanded != expanded else { return }
        if expanded {
            environment.accessibility.refresh()
            // 🔔 warning reflects System Settings changes made while the Rail was collapsed.
            environment.notificationPermission.refresh()
        }
        popover.close()
        tooltip.suppress()
        layout.expanded = expanded
        environment.preferences.lastRailDisplayState = expanded ? .expanded : .collapsed
        // Measure on the next run-loop turn, once SwiftUI has rendered the new content.
        scheduleRelayout(animated: animated)
    }

    /// Display mode (PRJ-02). Keeps the current expanded/collapsed state (U08 R4).
    func setDisplayMode(_ mode: RailDisplayMode) {
        guard environment.projectSettings.displayMode != mode else { return }
        popover.close()
        environment.projectSettings.displayMode = mode
        AppLog.write("display mode \(mode.rawValue)")
    }

    /// HUD-06 / U07 R3: return to the window; collapse unless "Keep Rail open" is on (U10 R5).
    private func switchToSession(_ id: String) {
        // ADR-080 SF-5: a session of a grey project asks before leaving the focus.
        if let session = environment.store.sessions[id], environment.superFocus.mutes(session) {
            confirmLeaveSuperFocus(anchor: frame) { [weak self] in self?.switchToSession(id) }
            return
        }
        environment.actions.switchTo(id)
        if !environment.projectSettings.keepRailOpenAfterSwitch { setExpanded(false, reason: "switch") }
    }

    private func makeActions() -> RailActions {
        RailActions(
            expand: { [weak self] in
                guard let self, !self.clickSuppressed else { return }
                self.setExpanded(true, reason: "rail click")
            },
            collapse: { [weak self] in self?.setExpanded(false, reason: "chevron") },
            switchTo: { [weak self] id in self?.switchToSession(id) },
            move: { [weak self] id, index, group in self?.environment.store.move(id, to: index, in: group) },
            markDone: { [weak self] id in self?.environment.store.markDone(id) },
            markStillWorking: { [weak self] id in self?.environment.store.toggleStillWorking(id) },
            remove: { [weak self] id in self?.environment.store.remove(id) },
            openAccessibilitySettings: { [weak self] in self?.environment.accessibility.requestAccess() },
            setDisplayMode: { [weak self] mode in self?.setDisplayMode(mode) },
            project: ProjectActions(
                click: { [weak self] project, frame in
                    guard let self, !self.clickSuppressed else { return }
                    self.clickProject(project, frame: frame)
                },
                togglePin: { [weak self] key in
                    guard let settings = self?.environment.projectSettings else { return }
                    settings.isPinned(key) ? settings.unpin(key) : settings.pin(key)
                },
                pin: { [weak self] key, anchor in self?.environment.projectSettings.pin(key, before: anchor) },
                changeIcon: { [weak self] project in self?.popover.close(); self?.iconPicker.show(for: project) },
                resetIcon: { [weak self] key in self?.environment.icons.resetToAutomatic(key) },
                revealInFinder: { [weak self] key in self?.revealInFinder(key) },
                openInTerminal: environment.terminal.isInstalled ? { [weak self] key in self?.openInTerminal(key) } : nil,
                hosts: { ExternalHosts.installed(forFolder: $0) },
                openWith: { [weak self] key, choice in self?.popover.close(); ExternalHosts.open(key, with: choice) },
                openWithOther: { [weak self] key in self?.popover.close(); ExternalHosts.openWithOtherApp(key) },
                markReviewed: { [weak self] id in self?.environment.store.markDone(id) },
                markStillWorking: { [weak self] id in self?.environment.store.toggleStillWorking(id) },
                removeSession: { [weak self] id in self?.environment.store.remove(id) },
                stopProject: environment.terminal.isInstalled ? { [weak self] project in self?.confirmStop(project) } : nil,
                setInactive: { [weak self] key in
                    self?.environment.registry.setInactive(root: key)
                    AppLog.write("project set inactive")
                },
                superFocus: { [weak self] project, minutes in
                    self?.popover.close()
                    self?.superFocusPanel.close()
                    self?.environment.superFocus.start(project, minutes: minutes)
                },
                endSuperFocus: { [weak self] in self?.environment.superFocus.end(.stopped) },
                togglePopUp: { [weak self] key in
                    guard let settings = self?.environment.notificationSettings else { return }
                    settings.togglePopUp(key)
                    // Choosing a project while Pop Up is Off means the owner wants it: Chosen projects.
                    if settings.popsUp(key), settings.popUpMode == .off { settings.popUpMode = .chosen }
                }
            ),
            openHub: { [weak self] in self?.openHub() },
            endSuperFocus: { [weak self] in self?.environment.superFocus.end(.stopped) },
            openIntegrations: { [weak self] in self?.openIntegrations() },
            toggleHideInactive: { [weak self] in
                guard let settings = self?.environment.projectSettings else { return }
                settings.hideInactiveProjects.toggle()
            }
        )
    }

    /// ADR-070 R-LIFE-3 (`WwDuM`): asks, then Workspace ends every terminal of the project, open or in the background.
    private func confirmStop(_ project: Project) {
        guard let key = project.key else { return }
        popover.close()
        let terminals = project.terminal?.terminalCount ?? 0
        let agents = project.sessions.count
        let what = [agents > 0 ? "\(agents) agent\(agents == 1 ? "" : "s")" : nil,
                    "\(terminals) terminal\(terminals == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: " and ")
        let alert = NSAlert()
        alert.messageText = "Stop “\(project.name)”?"
        alert.informativeText = "Ends \(what) in this project, open or in the background. Files, Prompts and the window layout stay."
        alert.addButton(withTitle: "Stop Project")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let sent = environment.terminal.stopProject(root: key)
        AppLog.write("project stop requested (\(sent ? "sent" : "workspace not listening"))")
    }

    // MARK: project clicks (U06 §5, U08 R5, U10 R2)

    private func clickProject(_ project: Project, frame: CGRect) {
        // ADR-080 SF-5: a grey project asks first; Switch Project ends the focus, then the click goes through.
        if environment.superFocus.mutes(projectKey: project.key) {
            confirmLeaveSuperFocus(anchor: screenRect(fromHosting: frame)) { [weak self] in
                self?.clickProject(project, frame: frame)
            }
            return
        }
        let action = ProjectGrouping.clickAction(for: project, directOpen: environment.projectSettings.projectDirectOpen,
                                                 inWorkspace: Set(environment.terminal.bindings.keys))
        AppLog.write("project click \(SessionTag.short(project.id)) sessions=\(project.sessionCount) windows=\(project.distinctWindowCount) → \(action)")
        switch action {
        case .revealInFinder(let path): revealInFinder(path)
        case .focusTerminal(let root): openInTerminal(root)
        case .open(let root): openNotRunning(project, root: root, anchor: screenRect(fromHosting: frame))
        case .switchTo(let id): popover.close(); switchToSession(id)
        case .showSessions: popover.toggle(projectID: project.id, anchor: screenRect(fromHosting: frame))
        case .none: break
        }
    }

    // MARK: Super Focus (ADR-080)

    private func confirmLeaveSuperFocus(anchor: CGRect, then proceed: @escaping () -> Void) {
        guard let focus = environment.superFocus.focus else { proceed(); return }
        popover.close()
        superFocusPanel.showLeave(focus: focus, anchor: anchor, stay: {
            AppLog.write("super focus kept (leave cancelled)")
        }, switchProject: { [weak self] in
            self?.environment.superFocus.end(.switched)
            proceed()
        })
    }

    private func showSuperFocusRecap(_ recap: SuperFocusRecap) {
        let last = environment.superFocus.lastEnded
        superFocusPanel.showRecap(recap, railFrame: frame, focusAgain: { [weak self] in
            guard let last else { return }
            self?.environment.superFocus.focusAgain(projectKey: last.projectKey, name: last.projectName)
        }, review: { [weak self] in
            self?.setExpanded(true, reason: "super focus recap")
        })
    }

    /// T-HUB-08: Rail → Hub. Collapses like opening a project does.
    func openHub() {
        guard !clickSuppressed else { return }
        popover.close()
        AppLog.write("hub click")
        // T-CC-06: with things waiting, the Hub opens on Attention (U24).
        if environment.terminal.attentionCount > 0 { environment.terminal.openHub(section: "attention") }
        else { environment.terminal.openHub() }
        if !environment.projectSettings.keepRailOpenAfterSwitch { setExpanded(false, reason: "open hub") }
    }

    /// T-IPC-03/04: launch / restore / focus the project in Sidepulse Terminal.
    private func openInTerminal(_ root: String) {
        popover.close()
        let project = environment.registry.project(root: root)
        environment.terminal.open(root: root, name: project?.name ?? (root as NSString).lastPathComponent,
                                  projectID: project?.id)
        if !environment.projectSettings.keepRailOpenAfterSwitch { setExpanded(false, reason: "open terminal") }
    }

    /// U06 R-IPC-4: not running → Preferred Host; Ask Every Time (or host missing) → menu; nothing → Finder.
    private func openNotRunning(_ project: Project, root: String, anchor: CGRect) {
        popover.close()
        let host = environment.registry.preferredHost(root: root)
        let hosts = ExternalHosts.installed(forFolder: root)
        let terminalInstalled = environment.terminal.isInstalled
        if host == .workspace, terminalInstalled { openInTerminal(root); return }
        if let choice = hosts.first(where: { $0.host == host }) { ExternalHosts.open(root, with: choice); return }
        // Nothing installed still offers Other App… and Finder (owner, Batch 28).
        hostMenu = HostMenu(project: project, root: root, terminal: terminalInstalled, hosts: hosts,
                            canRemember: project.pinned) { [weak self] pick, remember in
            guard let self else { return }
            switch pick {
            case .terminal:
                if remember { self.environment.registry.setPreferredHost(.workspace, root: root) }
                self.openInTerminal(root)
            case .host(let choice):
                if remember { self.environment.registry.setPreferredHost(choice.host, root: root) }
                ExternalHosts.open(root, with: choice)
            case .finder:
                self.revealInFinder(root)
            case .otherApp:
                ExternalHosts.openWithOtherApp(root)
            }
        }
        hostMenu?.show(at: CGPoint(x: anchor.minX - 4, y: anchor.maxY))
    }

    /// PRJ-09: Finder, without collapsing or changing any state (U06 AC-5).
    private func revealInFinder(_ path: String) {
        popover.close()
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// SwiftUI global frame (top-left origin in the hosting view) → screen coordinates.
    private func screenRect(fromHosting rect: CGRect) -> CGRect {
        let frame = targetFrame == .zero ? panel.frame : targetFrame
        return CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: geometry (Tech Spec §6, U01 R2, U02 R1/R2)

    private func scheduleRelayout(animated: Bool = false) {
        pendingAnimation = pendingAnimation || animated
        guard !relayoutScheduled else { return }
        relayoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let animated = self.pendingAnimation
                self.relayoutScheduled = false
                self.pendingAnimation = false
                self.relayout(animated: animated)
            }
        }
    }

    private func relayout(animated: Bool) {
        guard isVisible, let screen = NSScreen.screens.first else { return }
        let usable = screen.visibleFrame
        // ADR-017: list / dock caps follow the screen; a change re-renders and comes back through here.
        let maxHeight = RailPosition.maxHeight(usableHeight: usable.height)
        if layout.maxHeight != maxHeight { layout.maxHeight = maxHeight }
        let width = layout.expanded ? RailTokens.expandedWidth
            : environment.projectSettings.displayMode == .project ? RailTokens.projectDockWidth : RailTokens.collapsedWidth
        // Wait until the rendered content matches the target state (its width tells us which one).
        let fitted = layout.contentSize
        guard abs(fitted.width - width) < 0.5, fitted.height > 0 else {
            pendingAnimation = pendingAnimation || animated
            return
        }
        let height = ceil(min(fitted.height, layout.expanded ? maxHeight : 10_000))
        // Anchored to the right edge at the saved height (ADR-011); pushed up if it would run past the
        // bottom of the usable area.
        let top = RailPosition.top(fraction: environment.projectSettings.railTopFraction, height: height, usable: usable)
        let frame = CGRect(x: usable.maxX - width, y: top - height, width: width, height: height)
        guard frame != targetFrame else { return }
        targetFrame = frame
        #if DEBUG
        AppLog.write("rail frame \(Int(frame.width))×\(Int(frame.height)) y=\(Int(frame.minY)) animated=\(animated) header=\(Int(layout.headerHeight)) list=\(Int(layout.listHeight))")
        #endif

        // Always go through the animator (duration 0 when not animated) so a later frame replaces
        // an in-flight animation instead of being overwritten when it finishes.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? RailTokens.expandDuration : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.panel.invalidateShadow() }
        }
    }

    // MARK: vertical move (ADR-011)

    /// MOVE-01: collapsed Rail anywhere, project dock outside its icon column (icons keep drag-to-reorder,
    /// U06 R4). MOVE-02: expanded Rail by its header only (rows keep their own drag, POL-03).
    private func isInDragZone(_ point: CGPoint) -> Bool {
        if layout.expanded { return point.y <= layout.headerHeight }
        guard environment.projectSettings.displayMode == .project else { return true }
        let iconsTop = RailTokens.dockTopPadding + layout.dockFixedHeight
        return !(point.y >= iconsTop && point.y < iconsTop + layout.dockScrollHeight)
    }

    private func handleDrag(_ event: RailPanel.DragEvent) {
        guard let usable = NSScreen.screens.first?.visibleFrame else { return }
        switch event {
        case .began:
            popover.close()
            dragStartTop = panel.frame.maxY
            NSCursor.closedHand.push()
            AppLog.write("rail drag began frame=\(Int(panel.frame.minX)),\(Int(panel.frame.minY)) \(Int(panel.frame.width))×\(Int(panel.frame.height))")
        case .moved(let dy):
            let height = panel.frame.height
            let top = RailPosition.clampTop(dragStartTop + dy, height: height, usable: usable)
            let frame = CGRect(x: panel.frame.minX, y: top - height, width: panel.frame.width, height: height)
            targetFrame = frame
            panel.setFrame(frame, display: true)
        case .ended:
            NSCursor.pop()
            suppressClicksUntil = Date().addingTimeInterval(0.3)
            holdPositionUntil = Date().addingTimeInterval(1)
            let fraction = RailPosition.fraction(forTop: panel.frame.maxY, usable: usable)
            environment.projectSettings.railTopFraction = fraction
            AppLog.write("rail moved top=\(String(format: "%.3f", fraction)) frame=\(Int(panel.frame.minX)),\(Int(panel.frame.minY)) \(Int(panel.frame.width))×\(Int(panel.frame.height))")
        }
    }

    /// A click that lands right after a drag is the drag's own release, not a click.
    private var clickSuppressed: Bool { Date() < suppressClicksUntil }

    #if DEBUG
    /// Dev-only evidence for design conformance: renders the Rail view into a PNG (no Screen
    /// Recording permission needed). Triggered by a local debug notification (see AppDelegate).
    func writeSnapshot(to url: URL, appearance: NSAppearance.Name?) {
        let view = hosting.view
        let saved = view.appearance
        if let appearance { view.appearance = NSAppearance(named: appearance) }
        defer { view.appearance = saved }
        view.layoutSubtreeIfNeeded()
        view.display()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        AppLog.write("snapshot written \(url.lastPathComponent) \(Int(view.bounds.width))×\(Int(view.bounds.height))")
    }
    #endif
}
