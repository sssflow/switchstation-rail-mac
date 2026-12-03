import SwitchStationCore
import SwitchStationKit
import Combine
import Foundation

/// Composition root: the one place services are created and wired.
@MainActor
final class AppEnvironment {
    let preferences: AppPreferences
    let accessibility: AccessibilityService
    let store: SessionStore
    let dispatcher: EventDispatcher
    let receiver: AgentEventReceiver
    let actions: SessionActions
    let projectSettings: ProjectSettings
    let icons: ProjectIconStore
    /// ADR-019: Project Registry (pins) and Core ⇄ Sidepulse Terminal (T-IPC).
    let registry: ProjectRegistryService
    let terminal: TerminalBridge
    /// ADR-054 (Remote R2): the AgentSession registry, owned here (Control Core).
    let agentSessions: AgentSessionHub
    let integrations: IntegrationService
    let focus: FocusTracker
    let fullScreen: FullScreenWatcher
    let notificationSettings: NotificationSettings
    let notificationPermission: NotificationPermissionService
    let speech: SpeechAnnouncer
    let notifications: NotificationCoordinator
    /// ADR-080: one project keeps the Rail's attention for a while; the others are shown grey and silent.
    let superFocus: SuperFocusController
    /// Settings (U10) opens from the Rail and the menu bar. ADR-071: no license, trial or offer on the Rail.
    let settingsWindow: SettingsWindowController
    /// U28: the Welcome window (first launch, and Welcome to Rail… in the menu bar).
    private(set) lazy var welcome = RailWelcome(environment: self)

    init(preferences: AppPreferences = AppPreferences()) {
        self.preferences = preferences
        // U28 R2: a new install starts in Project mode, an earlier one keeps State. Before ProjectSettings reads it.
        if let mode = preferences.settleDisplayModeDefault() { AppLog.write("display mode default: \(mode.rawValue)") }
        self.accessibility = AccessibilityService()
        self.store = SessionStore()
        self.dispatcher = EventDispatcher(store: store, windowCapture: AXWindowCapture(accessibility: accessibility))
        self.receiver = AgentEventReceiver(dispatcher: dispatcher)
        self.actions = SessionActions(store: store, switcher: WindowSwitcher(accessibility: accessibility))
        self.projectSettings = ProjectSettings(preferences: preferences)
        self.icons = ProjectIconStore(settings: projectSettings)
        self.registry = ProjectRegistryService(settings: projectSettings)
        self.terminal = TerminalBridge()
        terminal.observe(store)
        terminal.onUpdateProject = { [registry] in registry.apply($0) }
        terminal.onRemoveProject = { [registry] in registry.remove(id: $0) }
        terminal.onSessionsEnded = { [store] ids in for id in ids { store.remove(id) } }
        self.agentSessions = AgentSessionHub()
        Self.wire(agentSessions, dispatcher: dispatcher, terminal: terminal, store: store, registry: registry)
        registry.onUpdate = { [terminal] in terminal.projectUpdated($0) }
        registry.onRemove = { [terminal] in terminal.projectRemoved($0) }
        dispatcher.onAncestry = { [terminal] in terminal.note(sessionID: $0, ancestry: $1) }
        actions.terminal = terminal
        self.integrations = IntegrationService()
        self.focus = FocusTracker(store: store, accessibility: accessibility)
        focus.terminal = terminal
        focus.projectName = { [projectSettings] root in projectSettings.projectNames[root] ?? (root as NSString).lastPathComponent }
        actions.focusTracker = focus
        self.fullScreen = FullScreenWatcher(store: store, settings: projectSettings)
        self.notificationSettings = NotificationSettings(preferences: preferences)
        self.notificationPermission = NotificationPermissionService()
        self.speech = SpeechAnnouncer()
        self.superFocus = SuperFocusController(preferences: preferences)
        superFocus.projectKey = { [projectSettings, terminal] session in
            ProjectScope.effectiveKey(session.projectKey, pinned: projectSettings.railPinned,
                                      workspaceRoots: Array(terminal.presence.keys))
        }
        superFocus.projects = { [store, projectSettings, terminal] in
            ProjectGrouping.projects(sessions: store.visibleSessions.values, pinned: projectSettings.railPinned,
                                     terminals: terminal.presence, names: projectSettings.projectNames)
        }
        self.notifications = NotificationCoordinator(settings: notificationSettings, permission: notificationPermission,
                                                     speech: speech, focus: focus, superFocus: superFocus, actions: actions,
                                                     identity: BannerIdentity(store: store, projectSettings: projectSettings,
                                                                              icons: icons))
        // U28 / U12: once the Welcome asked (R6), the first banner no longer asks for permission by itself.
        notifications.asksForPermissionInContext = { [preferences] in !preferences.welcomeShown }
        dispatcher.onTransition = { [notifications] in notifications.handle($0) }
        self.settingsWindow = SettingsWindowController(settings: projectSettings, notifications: notificationSettings,
                                                       permission: notificationPermission, speech: speech,
                                                       workspaceInstalled: { [terminal] in terminal.isInstalled },
                                                       update: terminal.update)
        settingsWindow.openWorkspace = { [terminal] in terminal.openHub() }
        settingsWindow.workspaceOutdated = { [terminal] in terminal.workspaceOutdated }
        // U02 R4: when Accessibility comes back, rows stop warning without a restart or a click.
        accessibilityObserver = accessibility.$isTrusted.removeDuplicates().dropFirst()
            .filter { $0 }
            .sink { [store] _ in store.clearAccessibilityIssues() }
        // ADR-070 R-LIFE-2: a turn left unanswered in the background for 2 h stops asking for attention.
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [store, terminal] _ in
            MainActor.assumeIsolated {
                for session in store.sessions.values
                where FeedbackFade.shouldFade(session, background: terminal.isDetached(sessionID: session.id)) {
                    if store.markDone(session.id) { AppLog.write("needs feedback faded s=\(SessionTag.short(session.id)) → done") }
                }
            }
        }
    }

    private var fadeTimer: Timer?
    private var accessibilityObserver: AnyCancellable?

    /// U24 (ADR-055): the session list follows attention changes, coalesced; a slow timer catches Harness
    /// lifecycle files changing between hook events (End Session steps, compact).
    private static let controlPublisher = ControlPublisher()
    /// Every Rail state change, not only hook events: Done / Still Working on the Rail and other store-only changes
    /// must reach the Control Center too (owner smoke 2026-11-17: Hub showed Needs input for working sessions).
    private static var attentionObserver: AnyCancellable?

    /// ADR-054: feed the AgentSession registry from hook events, liveness and Workspace columns.
    private static func wire(_ hub: AgentSessionHub, dispatcher: EventDispatcher, terminal: TerminalBridge,
                             store: SessionStore, registry: ProjectRegistryService) {
        hub.projectRoot = { [registry, terminal] id in registry.project(id: id)?.rootPath ?? terminal.workspaceRoot(projectID: id) }
        hub.onChange = { [terminal] in
            terminal.agentSessionsChanged()
            controlPublisher.schedule()
        }
        terminal.controlSessions = { [hub] in hub.controlSessions() }
        terminal.onControl = { [hub, store, terminal] request in
            let marks: [ControlAction] = [.stillWorking, .notWorking, .reviewed]
            guard marks.contains(request.action) else { return hub.handle(request) }
            let outcome = hub.stillWorking(request, sessions: store.sessions) {
                switch request.action {
                case .stillWorking: store.markStillWorking($0)
                case .notWorking: store.markNotWorking($0)
                default: store.markDone($0)   // .reviewed: like the Rail's own Mark Reviewed (R-MOB-69)
                }
            }
            AppLog.write("control \(request.action.rawValue) s=\(request.sessionID.description.prefix(8)) → \(outcome == .applied ? "applied" : "refused")")
            // The new state goes out before the result: a phone that refreshes on "done" must already see it working
            // (owner 2026-12-02: it took several taps, the first answer raced the 0.3 s publish).
            if outcome == .applied { terminal.publishControlSessions() }
            return outcome
        }
        hub.log = { AppLog.write($0) }
        func projectID(railID: String, ref: TerminalRef?, fallbackRoot: String?) -> UUID {
            let root = store.sessions[railID]?.scopeRoot ?? fallbackRoot
            return AgentSessionFeed.projectID(workspaceProject: ref?.projectID,
                                              registered: root.flatMap { registry.resolve(cwd: $0)?.id }, root: root)
        }
        attentionObserver = store.$sessions.sink { [hub] sessions in
            for s in sessions.values {
                hub.attention(provider: s.provider, sessionID: s.sourceSessionId, state: s.state)
                hub.marked(provider: s.provider, sessionID: s.sourceSessionId, s.markedStillWorking)
            }
            controlPublisher.schedule()
        }
        dispatcher.onApplied = { [hub, terminal, store] event, agent in
            let railID = AgentSession.makeID(provider: event.provider, sourceSessionId: event.sessionId)
            let ref = terminal.bindings[railID]
            let event = event.with(terminalID: AgentSessionFeed.trustedTerminal(event, openColumns: terminal.openColumns))
            hub.ingest(event, projectID: projectID(railID: railID, ref: ref, fallbackRoot: event.projectDir ?? event.cwd),
                       terminalID: ref?.terminalID, agent: agent)
            if let session = store.sessions[railID] {
                hub.attention(provider: session.provider, sessionID: session.sourceSessionId, state: session.state)
            }
            controlPublisher.schedule()
        }
        terminal.onTerminalsEnded = { [hub] in hub.terminalsEnded($0) }
        terminal.onSessionsLost = { [hub] in hub.sessionsLost($0) }
        terminal.onBound = { [hub] bound in
            for (railID, ref) in bound { hub.bound(railID: railID, to: ref) }
        }
        terminal.onResumeIntent = { [hub] in hub.resumeIntent(terminalID: $0, provider: $1, sessionID: $2) }
        terminal.onMissionColumns = { [hub] columns in
            for (terminalID, mission) in columns {
                hub.bindMission(terminalID: terminalID, binding: MissionBinding(missionID: mission, role: .coordinator))
            }
        }
        terminal.agentSessionID = { [hub] in hub.id(provider: $0, sessionID: $1) }
        controlPublisher.publish = { [terminal] in terminal.publishControlSessions() }
        controlPublisher.start()
    }
}

/// Coalesces Control Center list sends (U24): at most one per 0.3 s, plus one every 5 s for lifecycle files.
@MainActor
final class ControlPublisher {
    var publish: () -> Void = {}
    private var scheduled = false
    private var timer: Timer?

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.publish() }
        }
    }

    func schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            MainActor.assumeIsolated { [weak self] in
                self?.scheduled = false
                self?.publish()
            }
        }
    }
}
