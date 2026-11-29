import AppKit
import Combine
import Foundation
import SwitchStationCore
import SwitchStationKit

/// Core side of Core ⇄ Sidepulse Terminal (T-IPC-01..05, ADR-019). Listens on `core.sock` for workspace
/// snapshots (IDs, roots, counts - never terminal content), launches / restores Terminal and asks it to
/// focus a project. Terminal not installed or not running never affects the Rail.
@MainActor
final class TerminalBridge: ObservableObject {
    static let bundleIdentifier = "com.sssflow.switchstation.workspace"

    /// Open workspaces by project root (U06 R-IPC-2).
    @Published private(set) var presence: [String: TerminalPresence] = [:]
    /// The Hub window is key in Workspace (T-HUB-08): the Rail's Hub entry shows as active.
    @Published private(set) var hubIsKey = false
    /// Session → the Mission its column coordinates (T-MIS-23, U02 R-MSN-14): id + need, from the snapshot.
    @Published private(set) var missionBadges: [String: MissionBadge] = [:]
    private var workspaces: [UUID: WorkspaceSnapshot] = [:] { didSet { publish(); rebind() } }
    /// Columns held by the Session Host across a Workspace restart (ADR-056 §6).
    private var kept = KeptTerminals()

    // MARK: Agent binding (T-AGT-01..04, ADR-020)

    /// Hook ancestry per session (pids only), from the latest event.
    private var ancestry: [String: [Int32]] = [:]
    /// Session → the Terminal column it runs in.
    private(set) var bindings: [String: TerminalRef] = [:]
    private var sessions: [String: AgentSession] = [:]
    /// Last `agents` list sent per project, so Terminal hears only changes.
    private var sentAgents: [UUID: [TerminalAgent]] = [:]
    private var storeObserver: AnyCancellable?
    /// Project Settings from Terminal (ADR-021) - the registry service applies them.
    var onUpdateProject: (SwitchStationProject) -> Void = { _ in }
    var onRemoveProject: (UUID) -> Void = { _ in }
    /// Agents whose column went away with its shell (window / column closed, Workspace quit): they are gone
    /// but sent no SessionEnd - the store drops them, as SessionEnd would.
    var onSessionsEnded: ([String]) -> Void = { _ in }
    /// ADR-054 (AgentSession registry): columns whose terminal runtime is gone, a column newly bound to a session,
    /// Workspace's typed resume and Mission hand-off, and the SwitchStation Session ID sent with `agents`.
    var onTerminalsEnded: ([UUID]) -> Void = { _ in }
    var onSessionsLost: ([String]) -> Void = { _ in }
    /// Columns of every open workspace (to trust a hook's terminal hint only for a live column).
    var openColumns: Set<UUID> { Set(workspaces.values.flatMap { $0.terminals.map(\.id) }) }
    var onBound: ([String: TerminalRef]) -> Void = { _ in }
    var onResumeIntent: (UUID, String, String) -> Void = { _, _, _ in }
    /// Column → the Mission it coordinates (from the snapshot's badge), so the Mission binds to the AgentSession.
    /// Sent on every rebind: a column whose agent was not known yet binds on a later pass (duplicates are no-ops).
    var onMissionColumns: ([UUID: String]) -> Void = { _ in }
    var agentSessionID: (ProviderID, String) -> SwitchStationSessionID? = { _, _ in nil }
    /// Root of an open workspace, for projects not in the registry.
    func workspaceRoot(projectID: UUID) -> String? { workspaces[projectID]?.rootPath }

    /// The AgentSession registry changed: re-send `agents` so Workspace gets the ids.
    func agentSessionsChanged() { sendAgents() }

    // MARK: Control Center (U24, ADR-055)

    /// Answers a Control Center action (the hub decides; the bridge only carries it).
    var onControl: (ControlRequest) -> ControlOutcome = { _ in .failed(.unavailable) }
    /// Builds the current list; called when something changed and after Workspace says hello.
    var controlSessions: () -> [ControlSession] = { [] }
    private var sentControl: [ControlSession]?
    /// Things waiting for the owner (U24 Attention), shown on the Rail's Hub tile (T-CC-06).
    @Published private(set) var attentionCount = 0
    /// Local Protocol v2 with Workspace (ADR-073, Batch 122): `.incompatible(peerOutdated: true)` = Workspace needs
    /// an update (menu bar line, ABOUT row, `.pen` 122a `j9xrl` / `teOtL`).
    @Published private(set) var protocolStatus: LocalProtocol.Status = .unknown
    var workspaceOutdated: Bool { protocolStatus == .incompatible(peerOutdated: true) }
    /// ADR-085: the newer Rail Workspace found (U05 / U10 / U02 §4upd). Cleared whenever Workspace goes away.
    let update = RailUpdateModel()

    static var handshake: LocalProtocol.Handshake {
        LocalProtocol.Handshake(product: .rail,
                                appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
    }

    /// Missions waiting on the owner, from the Workspace snapshots' badges.
    private var missionNeeds: [ControlAttention.MissionNeed] {
        workspaces.values.flatMap { w in
            w.terminals.compactMap { t in
                t.mission.flatMap { [.decision, .acceptance].contains($0.need) ? ControlAttention.MissionNeed(projectID: w.projectID, missionID: $0.mission) : nil }
            }
        }
    }

    /// Sends the session list to Workspace when it differs from the last one sent.
    func publishControlSessions() {
        let list = controlSessions()
        let count = ControlAttention.count(sessions: list, missions: missionNeeds)
        if count != attentionCount { attentionCount = count }
        guard IPCSender.isListening(at: IPCPaths.terminal) else { sentControl = nil; return }
        let fitting = ControlSession.fittingOneMessage(list)
        guard fitting != sentControl else { return }
        // Remembered only once delivered, so a failed send is retried on the next publish.
        if case .success = IPCSender.send(CoreToTerminal.controlSessions(fitting), to: IPCPaths.terminal) {
            sentControl = fitting
        } else {
            AppLog.write("control sessions send failed (\(fitting.count))")
        }
    }

    /// Rail Hub tile with a count (T-CC-06): open the Hub on Attention.
    func openHub(section: String) {
        if IPCSender.isListening(at: IPCPaths.terminal) {
            // `openHub` first: an older Workspace that does not know sections still shows the Hub.
            send(.openHub)
            send(.openHubSection(section))
            activateRunningTerminal()
        } else {
            launch(arguments: ["--hub"])
        }
    }

    /// The Rail as Terminal needs it for zooming beside it (T-UX-04); set once the Rail exists.
    var railBand: () -> RailBand? = { nil }

    /// T-UX-04: the Rail turned on / off or changed display mode.
    func railChanged() {
        guard let band = railBand(), IPCSender.isListening(at: IPCPaths.terminal) else { return }
        send(.rail(band))
    }

    func projectUpdated(_ project: SwitchStationProject) {
        guard IPCSender.isListening(at: IPCPaths.terminal) else { return }
        send(.projectUpdated(project))
        rebind()
    }

    func projectRemoved(_ id: UUID) {
        guard IPCSender.isListening(at: IPCPaths.terminal) else { return }
        send(.projectRemoved(id: id))
    }

    func observe(_ store: SessionStore) {
        storeObserver = store.$sessions.sink { [weak self] sessions in
            guard let self else { return }
            self.sessions = sessions
            // Ended or removed sessions drop their pids.
            self.ancestry = self.ancestry.filter { sessions[$0.key] != nil }
            self.rebind()
        }
    }

    /// Every hook event: remember where the agent's process sits (pids only, no content).
    func note(sessionID: String, ancestry chain: [Int32]) {
        lastEvent[sessionID] = Date()
        lastActivity[sessionID] = Date()
        guard !chain.isEmpty, ancestry[sessionID] != chain else { return }
        ancestry[sessionID] = chain
        rebind()
    }

    private func rebind() {
        let open = Array(workspaces.values)
        var next: [String: TerminalRef] = [:]
        for (id, chain) in ancestry where sessions[id] != nil {
            if let ref = TerminalRef.resolve(ancestry: chain, in: open) { next[id] = ref }
        }
        bindByProcess(into: &next, open: open)
        // A column the next Workspace may take over (Session Host, ADR-056 §6) keeps its session bound meanwhile:
        // ending it here would drop the agent the new Workspace attaches to (smoke 2026-11-18).
        for (id, ref) in bindings where next[id] == nil && sessions[id] != nil && kept.pending(ref.terminalID) { next[id] = ref }
        let lost = TerminalRef.lost(before: bindings, after: next).filter { sessions[$0] != nil }
        let bound = next.filter { bindings[$0.key] != $0.value }
        bindings = next
        if !bound.isEmpty { onBound(bound) }
        if !lost.isEmpty { onSessionsLost(lost) }
        refreshMissionBadges()
        sendAgents()
        if !lost.isEmpty {
            AppLog.write("terminal column gone - ending \(lost.count) session(s)")
            onSessionsEnded(lost)
        }
    }

    /// Sessions bound by their column's agent process (Codex, ADR-020 Am. 1), and the last outcome logged.
    private var processFallback: [String: TerminalRef] = [:]
    private var processNoted: [String: ColumnProcessFallback.Outcome] = [:]
    /// When each session's latest hook event came: the focused column counts only right after one.
    private var lastEvent: [String: Date] = [:]
    /// Latest hook event of each session, for `TerminalAgent.settling` (subagents keep sending after Stop).
    private var lastActivity: [String: Date] = [:]
    static let focusWindow: TimeInterval = 2

    /// Providers that run hooks under a shared daemon (Codex 0.164+ app-server, ADR-079): `anc` never reaches the
    /// column. A session of theirs left unbound goes to the one column of its project running the agent's process
    /// (pid / name only).
    private func bindByProcess(into next: inout [String: TerminalRef], open: [WorkspaceSnapshot]) {
        let waiting = sessions.values.filter { $0.provider.capabilities.hooksShareDaemon && next[$0.id] == nil }
        guard !waiting.isEmpty, !open.isEmpty else {
            processFallback = [:]
            processNoted = processNoted.filter { sessions[$0.key] != nil }
            lastEvent = lastEvent.filter { sessions[$0.key] != nil }
            return
        }
        var refByShell: [Int32: (TerminalRef, String)] = [:]
        var focused: Set<TerminalRef> = []
        for workspace in open {
            if let id = workspace.focusedTerminalID { focused.insert(TerminalRef(projectID: workspace.projectID, terminalID: id)) }
            let root = Self.realPath(workspace.rootPath)
            for terminal in workspace.terminals where terminal.state != .exited {
                if let pid = terminal.shellPID, pid > 1 {
                    refByShell[pid] = (TerminalRef(projectID: workspace.projectID, terminalID: terminal.id), root)
                }
            }
        }
        let table = ProcessTable.snapshot()
        var runningByProvider: [ProviderID: [ColumnProcessFallback.Candidate]] = [:]
        for provider in Set(waiting.map(\.provider)) {
            let shells = provider.capabilities.agentProcessNames.reduce(into: Set<Int32>()) {
                $0.formUnion(ProcessTable.shells(running: $1, among: Set(refByShell.keys), in: table))
            }
            runningByProvider[provider] = shells.compactMap { refByShell[$0] }
                .map { ColumnProcessFallback.Candidate(ref: $0.0, root: $0.1) }
        }
        var kept: [String: TerminalRef] = [:]
        let now = Date()
        // Sticky ones first, so a new session never takes a column that keeps its own.
        let ordered = waiting.sorted { (processFallback[$0.id] != nil ? 0 : 1, $0.id) < (processFallback[$1.id] != nil ? 0 : 1, $1.id) }
        for session in ordered {
            let occupied = Set(next.filter { $0.key != session.id && sessions[$0.key]?.provider == session.provider }.values)
            let recent = lastEvent[session.id].map { now.timeIntervalSince($0) < Self.focusWindow } ?? false
            let outcome = ColumnProcessFallback.resolve(cwd: (session.cwd ?? session.scopeRoot).map(Self.realPath),
                                                        previous: processFallback[session.id],
                                                        running: runningByProvider[session.provider] ?? [],
                                                        focused: recent ? focused : [], occupied: occupied)
            if case .bound(let ref) = outcome {
                next[session.id] = ref
                kept[session.id] = ref
            }
            if processNoted[session.id] != outcome {
                processNoted[session.id] = outcome
                let p = session.provider.rawValue
                switch outcome {
                case .bound: AppLog.write("\(p) s=\(SessionTag.short(session.id)) bound by column process")
                case .ambiguous(let n): AppLog.write("\(p) s=\(SessionTag.short(session.id)) not bound - \(n) columns run \(p)")
                case .none: break
                }
            }
        }
        processFallback = kept
        processNoted = processNoted.filter { sessions[$0.key] != nil }
        lastEvent = lastEvent.filter { sessions[$0.key] != nil || now.timeIntervalSince($0.value) < Self.focusWindow }
    }

    /// "/tmp/x" → "/private/tmp/x", as Codex reports its cwd. Unchanged when the path does not exist.
    private nonisolated static func realPath(_ path: String) -> String {
        guard let resolved = Darwin.realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func sendAgents() {
        var byProject: [UUID: [UUID: (TerminalAgent, Int)]] = [:]
        for (id, ref) in bindings {
            guard let session = sessions[id] else { continue }
            let state = session.state.terminalAgentState
            let agent = TerminalAgent(terminalID: ref.terminalID, provider: session.provider.rawValue, state: state,
                                      sessionID: session.sourceSessionId,
                                      agentSessionID: agentSessionID(session.provider, session.sourceSessionId),
                                      settling: session.settling(lastActivity: lastActivity[id]))
            // Two sessions in one column (an old one never ended): the more urgent one shows.
            let rank = TerminalAgent.urgency(state)
            if let current = byProject[ref.projectID]?[ref.terminalID], current.1 >= rank { continue }
            byProject[ref.projectID, default: [:]][ref.terminalID] = (agent, rank)
        }
        for projectID in Set(byProject.keys).union(sentAgents.keys) where workspaces[projectID] != nil {
            let list = (byProject[projectID] ?? [:]).values.map(\.0).sorted { $0.terminalID.uuidString < $1.terminalID.uuidString }
            guard sentAgents[projectID] != list else { continue }
            sentAgents[projectID] = list
            send(.agents(projectID: projectID, agents: list))
        }
        sentAgents = sentAgents.filter { workspaces[$0.key] != nil }
    }

    /// Sessions running in the columns of the open Workspace window titled `title` (its project's name). A session's
    /// captured window can point at whichever Workspace window had focus when it started (an agent resumed while its
    /// window was still opening, owner 2026-11-26); the column binding is exact.
    func sessionIDs(inWindowTitled title: String, name: (String) -> String) -> Set<String> {
        let projects = Set(workspaces.values.filter { !$0.detached && name($0.rootPath) == title }.map(\.projectID))
        guard !projects.isEmpty else { return [] }
        return Set(bindings.filter { projects.contains($0.value.projectID) }.map(\.key))
    }

    /// ADR-070: the session's Workspace column is held only by the Session Host (its window is closed).
    func isDetached(sessionID: String) -> Bool {
        guard let ref = bindings[sessionID] else { return false }
        return workspaces[ref.projectID]?.detached == true
    }

    /// Rail "Stop Project…" (ADR-070 R-LIFE-3): Workspace ends every terminal of the project at `root`. False when
    /// Workspace has nothing open there or is not listening.
    @discardableResult
    func stopProject(root: String) -> Bool {
        let ids = Set(workspaces.values.filter { $0.rootPath == root }.map(\.projectID))
        guard !ids.isEmpty, IPCSender.isListening(at: IPCPaths.terminal) else { return false }
        ids.forEach { send(.stopProject(projectID: $0)) }
        return true
    }

    /// Rail click on a session that runs in a Sidepulse Terminal column (T-AGT-04): that window, that column.
    /// False when the session is not bound or Terminal is not listening - the caller uses AX instead.
    func focus(sessionID: String) -> Bool {
        guard let ref = bindings[sessionID], IPCSender.isListening(at: IPCPaths.terminal) else { return false }
        send(.focusProject(projectID: ref.projectID, terminalID: ref.terminalID))
        activateRunningTerminal()
        return true
    }
    private var listener: IPCListener<TerminalToCore>?
    private var livenessTimer: Timer?

    func start() {
        update.onInstall = { [weak self] version in self?.installRailUpdate(version: version) }
        let listener = IPCListener<TerminalToCore>(path: IPCPaths.core, onMessage: { message in
            Task { @MainActor [weak self] in self?.handle(message) }
        }, onReject: { reason in AppLog.write("terminal ipc reject: \(reason)") })
        do {
            try listener.start()
            self.listener = listener
        } catch {
            AppLog.write("terminal ipc unavailable: \(AppLog.describe(error))")
        }
        // Terminal may already be running with workspaces open. Its answer to `resync` includes its handshake (v2).
        if IPCSender.isListening(at: IPCPaths.terminal) {
            send(.resync)
            send(.handshake(Self.handshake))
        }
        // Terminal killed without "goodbye": drop its workspaces once its socket has stayed gone and no
        // Workspace process is left; a socket that answers again gets a resync (R-APP-006).
        livenessTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.checkLiveness() }
        }
    }

    private var liveness = WorkspaceLiveness()

    /// A Workspace closed these columns: their sessions end once `terminalsKept` (possibly read after this message)
    /// had its chance to say they keep running.
    private func closeColumns(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        kept.closed(ids)
        DispatchQueue.main.asyncAfter(deadline: .now() + KeptTerminals.settle + 0.1) {
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                let gone = self.kept.closedDue(live: Set(self.workspaces.values.flatMap { $0.terminals.map(\.id) }))
                if !gone.isEmpty { self.onTerminalsEnded(gone); self.rebind() }
            }
        }
    }

    private func checkLiveness() {
        lastActivity = lastActivity.filter { sessions[$0.key] != nil }
        sendAgents()   // `settling` ends with time, not with an event
        if !kept.isEmpty {
            let live = Set(workspaces.values.flatMap { $0.terminals.map(\.id) })
            let gone = kept.expired(live: live) + kept.closedDue(live: live)
            if !gone.isEmpty { onTerminalsEnded(gone); rebind() }
        }
        let peer = liveness.helloPID
        let action = liveness.tick(listening: IPCSender.isListening(at: IPCPaths.terminal),
                                   processRunning: { Self.isRunning(peer: peer) },
                                   tracking: !workspaces.isEmpty || hubIsKey)
        switch action {
        case .none: break
        case .clear:
            AppLog.write("terminal gone - clearing \(workspaces.count) workspace(s)")
            closeColumns(workspaces.values.flatMap { $0.terminals.map(\.id) })
            workspaces = [:]
            hubIsKey = false
            update.workspaceGone()
        case .resync:
            AppLog.write("terminal back - resync")
            send(.resync)
        }
    }

    /// A Workspace of this channel is still alive: by bundle id (stable, as before) or the `hello` pid. A dev Rail
    /// checks only the pid (ADR-075: the installed Workspace says nothing about a dev one).
    static func isRunning(peer: Int32?) -> Bool {
        if let peer, peer > 1, kill(peer, 0) == 0 { return true }
        guard SwitchStationPaths.channel == .stable else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    /// A click found the session's Workspace column missing while Workspace listens: ask for every snapshot
    /// and try once more when they had time to arrive (R-APP-006).
    func retryFocusAfterResync(sessionID: String, then done: @escaping (Bool) -> Void) {
        guard IPCSender.isListening(at: IPCPaths.terminal) else { done(false); return }
        send(.resync)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated { done(self?.focus(sessionID: sessionID) ?? false) }
        }
    }

    func stop() {
        livenessTimer?.invalidate()
        listener?.stop()
    }

    private func handle(_ message: TerminalToCore) {
        // ADR-073: while the protocols do not match, only the messages that can fix it are read.
        if protocolStatus.isIncompatible {
            switch message {
            case .hello, .handshake, .goodbye: break
            default: return
            }
        }
        switch message {
        case .railUpdate(let status):
            // ADR-085: version strings only; the Rail never goes online to check them.
            update.receive(status)
            AppLog.write("rail update: \(status.map { "\($0.version) \($0.phase.rawValue)\($0.required ? " required" : "")" } ?? "none")")
        case .handshake(let peer):
            guard peer.product == .workspace else { return }
            protocolStatus = LocalProtocol.negotiate(local: Self.handshake, peer: peer)
            AppLog.write("workspace protocol: \(protocolStatus)")
            if protocolStatus.isIncompatible { update.workspaceGone() } else { update.workspaceHandshake(version: peer.appVersion) }
        case .hello(let pid, _):
            liveness.hello(pid: pid)
            // A Workspace before v2 says only hello: protocol 1 until its handshake (if any) arrives.
            protocolStatus = .compatible(version: 1)
            send(.handshake(Self.handshake))
            sentAgents = [:]
            sentControl = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { [weak self] in self?.publishControlSessions() }
            }
            workspaces = [:]
            hubIsKey = false
            railChanged()
        case .workspace(let snapshot):
            // A window (re)opened: it starts without agents, so send its list again.
            if workspaces[snapshot.projectID] == nil { sentAgents[snapshot.projectID] = nil }
            kept.seen(snapshot.terminals.map(\.id))
            workspaces[snapshot.projectID] = snapshot
        case .workspaceClosed(let projectID, _):
            closeColumns(workspaces[projectID]?.terminals.map(\.id) ?? [])
            workspaces[projectID] = nil
        case .goodbye(let pid):
            switch liveness.goodbye(pid: pid) {
            case .clear:
                closeColumns(workspaces.values.flatMap { $0.terminals.map(\.id) })
                workspaces = [:]
                hubIsKey = false
                update.workspaceGone()
            case .ignore:
                AppLog.write("goodbye ignored: not the Workspace that said hello")
            case .verify:
                AppLog.write("goodbye from an unknown Workspace: checking the socket before dropping anything")
            }
        case .updateProject(let project):
            onUpdateProject(project)
        case .removeProject(let id):
            onRemoveProject(id)
        case .hub(let isKey):
            hubIsKey = isKey
        case .resumeIntent(_, let terminalID, let provider, let sessionID):
            onResumeIntent(terminalID, provider, sessionID)
        case .terminalsKept(let ids):
            kept.keep(ids)
        case .control(let request):
            let outcome = onControl(request)
            if request.action == .focus, case .ready(let projectID, let terminalID) = outcome {
                send(.focusProject(projectID: projectID, terminalID: terminalID))
                activateRunningTerminal()
            }
            send(.controlResult(requestID: request.requestID, outcome))
        }
    }

    private func refreshMissionBadges() {
        var next: [String: MissionBadge] = [:]
        for (session, ref) in bindings {
            if let badge = workspaces[ref.projectID]?.terminals.first(where: { $0.id == ref.terminalID })?.mission { next[session] = badge }
        }
        if next != missionBadges { missionBadges = next }
        var columns: [UUID: String] = [:]
        for workspace in workspaces.values {
            for terminal in workspace.terminals { if let badge = terminal.mission { columns[terminal.id] = badge.mission } }
        }
        if !columns.isEmpty { onMissionColumns(columns) }
    }

    private func publish() {
        var next: [String: TerminalPresence] = [:]
        for snapshot in workspaces.values {
            let running = snapshot.terminals.filter { ![.idle, .exited].contains($0.state) }.count
            let old = next[snapshot.rootPath]
            next[snapshot.rootPath] = TerminalPresence(terminalCount: snapshot.terminals.count + (old?.terminalCount ?? 0),
                                                       runningCount: running + (old?.runningCount ?? 0),
                                                       detached: snapshot.detached && (old?.detached ?? true))
        }
        if next != presence { presence = next }
    }

    // MARK: Rail update (ADR-085)

    /// R-RUP-1: Workspace downloads, verifies and installs the offer it sent, then quits and reopens the Rail.
    /// Without a listening Workspace there is nothing to install it: the download page opens instead (ADR-084).
    private func installRailUpdate(version: String) {
        guard IPCSender.isListening(at: IPCPaths.terminal) else {
            AppLog.write("rail update: Workspace not listening - opening the download page")
            update.workspaceGone()
            NSWorkspace.shared.open(RailBranding.updates)
            return
        }
        AppLog.write("rail update: asking Workspace to install \(version)")
        send(.installRailUpdate(version: version))
    }

    // MARK: Opening (T-IPC-03 / T-IPC-04)

    var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) }
    var isInstalled: Bool { appURL != nil }

    /// Open in Terminal → bring its window forward; otherwise open / restore it, launching Terminal if needed.
    /// `projectID`: the registry ID when registered - Terminal resolves the root itself either way.
    func open(root: String, name: String, projectID: UUID?) {
        if let snapshot = workspaces.values.first(where: { $0.rootPath == root }) {
            send(.focusProject(projectID: snapshot.projectID, terminalID: nil))
        } else if IPCSender.isListening(at: IPCPaths.terminal) {
            send(.openProject(projectID: projectID ?? UUID(), rootPath: root, name: name))
        } else {
            launch(arguments: [root])
            return
        }
        activateRunningTerminal()
    }

    /// T-HUB-08: always ends with the Hub on screen - sent to a running Workspace, or launched with `--hub`.
    func openHub() {
        if IPCSender.isListening(at: IPCPaths.terminal) {
            send(.openHub)
            activateRunningTerminal()
        } else {
            launch(arguments: ["--hub"])
        }
    }

    private func send(_ message: CoreToTerminal) {
        if case .failure(let error) = IPCSender.send(message, to: IPCPaths.terminal) {
            AppLog.write("terminal ipc send failed: \(AppLog.describe(error))")
        }
    }

    private func launch(arguments: [String]) {
        guard let url = appURL else { AppLog.write("SwitchStation Workspace not installed"); return }
        Self.openApplication(at: url, arguments: arguments)
    }

    /// Nonisolated on purpose: LaunchServices calls the completion handler on a background queue, and a
    /// MainActor-isolated closure there traps under Swift 6 (as in QA-05, `WindowSwitcher.bringToFront`).
    private nonisolated static func openApplication(at url: URL, arguments: [String]) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.activates = true
        // ADR-075: a dev Rail hands its channel on, so the Workspace it starts listens on the dev sockets.
        configuration.environment = SwitchStationPaths.channel.launchEnvironment(AgentSessionEnvironment.cleaned())
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { @Sendable _, error in
            if let error { AppLog.write("SwitchStation Workspace launch failed: \(AppLog.describe(error))") }
        }
    }

    /// Same route as window switching (macOS 14 refuses a background `activate()`).
    /// The Workspace that said `hello` on this channel's socket first (ADR-075: a dev Rail never brings the installed
    /// Workspace forward); by bundle id only on the stable channel, for a Workspace older than `hello`.
    private func activateRunningTerminal() {
        let peer = liveness.helloPID.flatMap { NSRunningApplication(processIdentifier: pid_t($0)) }
        let byBundle = SwitchStationPaths.channel == .stable
            ? NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier).first : nil
        guard let app = peer ?? byBundle else { return }
        WindowSwitcher.bringToFront(app)
    }
}
