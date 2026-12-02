import AppKit
import SwitchStationCore
import SwiftUI

/// U10 · Settings (PRJ-11, ADR-004 amendments 1 + 2; NOTIFICATIONS - ADR-010). One instance; reopening
/// brings it forward; closing never quits the app (U10 R3). Pen frames `LOA8p` / `v8gYk` / `eP3hD` /
/// `V1jVZ` / `G16fvS`; ABOUT `F74v4D` (Batch 121a, ADR-071: no license, plan or upgrade on the Rail).
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: ProjectSettings
    private let notifications: NotificationSettings
    private let permission: NotificationPermissionService
    private let speech: SpeechAnnouncer
    private let workspaceInstalled: () -> Bool
    /// ADR-085 (U10 §4upd `Ig3yz`): a newer Rail Workspace can install.
    private let update: RailUpdateModel
    /// "Open" on the Workspace row: the Hub (Workspace launches if needed).
    var openWorkspace: () -> Void = {}
    /// 122a `teOtL` (ADR-073): Workspace speaks a protocol this Rail no longer serves.
    var workspaceOutdated: () -> Bool = { false }
    private var window: NSWindow?
    private var previousApp: NSRunningApplication?

    init(settings: ProjectSettings, notifications: NotificationSettings, permission: NotificationPermissionService,
         speech: SpeechAnnouncer, workspaceInstalled: @escaping () -> Bool, update: RailUpdateModel) {
        self.update = update
        self.settings = settings
        self.notifications = notifications
        self.permission = permission
        self.speech = speech
        self.workspaceInstalled = workspaceInstalled
    }

    func show() {
        permission.refresh()
        if window == nil {
            previousApp = NSWorkspace.shared.frontmostApplication
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
            window.title = "\(RailBranding.appName) Settings"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: SettingsView(
                settings: settings, notifications: notifications, permission: permission, speech: speech,
                workspaceInstalled: workspaceInstalled(), workspaceOutdated: workspaceOutdated(), update: update,
                openWorkspace: { [weak self] in self?.openWorkspace() }))
            window.delegate = self
            window.center()
            self.window = window
        }
        // An accessory app clicked from a non-activating panel is not active; cooperative
        // activation (`activate()`) can be declined, leaving the window without keyboard focus.
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    #if DEBUG
    /// Opens Settings scrolled to the end (ABOUT) and writes its content as a PNG, for design checks.
    func writeSnapshot(to url: URL) {
        show()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let view = self?.window?.contentView else { return }
                if let scroll = view.firstDescendant(of: NSScrollView.self), let doc = scroll.documentView {
                    doc.scroll(NSPoint(x: 0, y: doc.isFlipped ? doc.bounds.maxY : 0))
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    MainActor.assumeIsolated {
                        view.layoutSubtreeIfNeeded()
                        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: url)
                        AppLog.write("snapshot written \(url.lastPathComponent)")
                    }
                }
            }
        }
    }
    #endif

    func windowWillClose(_ notification: Notification) {
        window = nil
        if let app = previousApp, app != NSRunningApplication.current { app.activate() }
        previousApp = nil
    }
}

#if DEBUG
private extension NSView {
    func firstDescendant<T: NSView>(of type: T.Type) -> T? {
        for sub in subviews {
            if let match = sub as? T ?? sub.firstDescendant(of: type) { return match }
        }
        return nil
    }
}
#endif

private struct SettingsContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 600
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct SettingsView: View {
    @ObservedObject var settings: ProjectSettings
    @ObservedObject var notifications: NotificationSettings
    @ObservedObject var permission: NotificationPermissionService
    let speech: SpeechAnnouncer
    let workspaceInstalled: Bool
    let workspaceOutdated: Bool
    @ObservedObject var update: RailUpdateModel
    let openWorkspace: () -> Void
    @State private var contentHeight: CGFloat = 600


    /// Settings can outgrow small screens: the content scrolls, the window stays within the visible screen height.
    private var maxHeight: CGFloat { max(420, (NSScreen.main?.visibleFrame.height ?? 900) - 120) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                content.background(GeometryReader { g in
                    Color.clear.preference(key: SettingsContentHeight.self, value: g.size.height)
                })
            }
            .frame(width: 440, height: min(contentHeight, maxHeight))
            .background(RailTokens.surfaceBg)
            .onPreferenceChange(SettingsContentHeight.self) { h in MainActor.assumeIsolated { contentHeight = h } }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("RAIL") {
                row("Group sessions by", "Also switchable from the Rail header and the menu bar.") {
                    ModeSwitch(mode: settings.displayMode, fontSize: 12,
                               padding: EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10)) {
                        settings.displayMode = $0
                    }
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                row("Keep Rail open after switching",
                    "Leave the Rail expanded after a click takes you to a session's window.") {
                    Toggle("", isOn: $settings.keepRailOpenAfterSwitch).toggleStyle(.switch).labelsHidden()
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                row("Animate working indicator",
                    "Working dots pulse slowly. Off automatically when Reduce Motion is on.") {
                    Toggle("", isOn: $settings.animateWorkingIndicator).toggleStyle(.switch).labelsHidden()
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                // FS-04 (ADR-016, U10 §4h `o6HVK`).
                row("Show Rail in full-screen apps",
                    "Hide the Rail over videos and other full-screen apps. Agent apps only keeps it over terminals and editors running a session.") {
                    Picker("", selection: $settings.fullScreenRail) {
                        ForEach(FullScreenRailMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                // MOVE-04 (ADR-011, U10 `UwDiy`): same action as the menu bar item.
                row("Rail position",
                    "Drag the Rail up or down along the screen edge. Reset puts it back at the default height.") {
                    Button("Reset") { settings.resetRailPosition() }
                        .disabled(settings.isRailAtDefaultPosition)
                }
            }
            section("PROJECT MODE") {
                row("Open directly if the project has one window",
                    settings.projectDirectOpen
                        ? "One window → click goes straight to it. Two or more windows → the session list opens."
                        : "Clicking a project always opens its session list first.") {
                    Toggle("", isOn: $settings.projectDirectOpen).toggleStyle(.switch).labelsHidden()
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                row("Show counts in Project view", "Waiting / Done / Working counts above the project icons.") {
                    Toggle("", isOn: $settings.showProjectDockCounts).toggleStyle(.switch).labelsHidden()
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                // PRJ-15 (ADR-018, U10 §4i `IKQiu`).
                row("Hide inactive projects",
                    "Pinned projects with no sessions stay hidden until a session starts in them.") {
                    Toggle("", isOn: $settings.hideInactiveProjects).toggleStyle(.switch).labelsHidden()
                }
            }
            section("NOTIFICATIONS") {
                row("Show notifications", help: { bannerHelp }) {
                    Toggle("", isOn: $notifications.bannerNotificationsEnabled).toggleStyle(.switch).labelsHidden()
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                row("Speak announcements",
                    "Read a short phrase aloud with the system voice. Works without notification permission.") {
                    Toggle("", isOn: $notifications.voiceEnabled).toggleStyle(.switch).labelsHidden()
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                // R-APP-043 (`.pen` A5): the Hub's yellow number, off by default.
                row("Show waiting count on Hub",
                    "The yellow number on the Hub icon of the Rail. Off: no number there; the counts at the top of the Rail still show what waits.") {
                    Toggle("", isOn: $notifications.showHubAttentionCount).toggleStyle(.switch).labelsHidden()
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                // ADR-087 (`.pen` B4 / B5): Off / Chosen projects / All projects; All asks first.
                row("Pop up when needed", help: { popUpHelp }) {
                    Picker("", selection: popUpBinding) {
                        Text("Off").tag(PopUpMode.off)
                        Text("Chosen").tag(PopUpMode.chosen)
                        Text("All").tag(PopUpMode.all)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
                // ADR-010 Am. 1: the event checkboxes drive banner and voice alike.
                Text("Notify and speak when")
                    .font(RailTokens.font(RailTokens.fsMeta, .semibold))
                    .foregroundStyle(RailTokens.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 10, leading: 12, bottom: 0, trailing: 12))
                PhraseRow(title: "When done", kind: .done, isOn: $notifications.announceOnDone,
                          text: $notifications.doneSpokenText, voiceEnabled: notifications.voiceEnabled, speech: speech)
                PhraseRow(title: "When waiting for you", kind: .waiting, isOn: $notifications.announceOnWaiting,
                          text: $notifications.waitingSpokenText, voiceEnabled: notifications.voiceEnabled, speech: speech)
                Text("Use {project} for the project name. Leave empty for the default.")
                    .font(RailTokens.font(RailTokens.fsMeta))
                    .foregroundStyle(RailTokens.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 2, leading: 32, bottom: 10, trailing: 12))
            }
            // ADR-080 Am. 1 (U06 SF-9, `SwV6n`).
            section("SUPER FOCUS") {
                row("Bring the session forward",
                    "When the focused project's agent is done or waiting for you, its window comes to the front over every app. No banner for it; voice still speaks.") {
                    Toggle("", isOn: $notifications.superFocusBringForward).toggleStyle(.switch).labelsHidden()
                }
            }
            aboutSection
        }
        .padding(EdgeInsets(top: 4, leading: 20, bottom: 20, trailing: 20))
        .frame(width: 440)
        // U10 R10: switching the banner on before macOS was ever asked shows the system prompt.
        .onChange(of: notifications.bannerNotificationsEnabled) { _, on in
            if on, permission.status == .notDetermined { Task { await permission.request() } }
        }
    }

    /// ADR-087: what it does, and which projects are chosen.
    private var popUpHelp: Text {
        let n = notifications.popUpProjects.count
        let which: String = switch notifications.popUpMode {
        case .off: "Off."
        case .all: "Every project."
        case .chosen: n == 0 ? "No project chosen yet: right-click a project › Pop Up When Needed." : "\(n) project\(n == 1 ? "" : "s") chosen, from the project's right-click menu."
        }
        return Text("Brings the session's window to the front instead of a banner when an agent is done or waiting for you. Voice still speaks. Never while you type. " + which)
    }

    /// Choosing All asks first (`.pen` B5): windows would come to the front often.
    private var popUpBinding: Binding<PopUpMode> {
        Binding(get: { notifications.popUpMode }, set: { mode in
            guard mode == .all, notifications.popUpMode != .all else { notifications.popUpMode = mode; return }
            let alert = NSAlert()
            alert.messageText = "Pop up for all projects?"
            alert.informativeText = "Every time any agent is done or waiting for you, its window comes to the front. With several projects running that is often. Not recommended: choose the projects that matter instead."
            alert.addButton(withTitle: "Use All Projects")
            alert.addButton(withTitle: "Keep Chosen")
            if alert.runModal() == .alertFirstButtonReturn { notifications.popUpMode = .all }
        })
    }

    /// U10 R10: "Banner when an agent is done." or the permission warning with its link.
    @ViewBuilder
    private var bannerHelp: some View {
        if notifications.bannerNotificationsEnabled, permission.isAvailable, permission.status != .authorized {
            HStack(spacing: 4) {
                Text("Permission required ·").foregroundStyle(RailTokens.stateWarning)
                Button(action: permission.resolve) {
                    Text("Open Notification Settings…")
                        .font(RailTokens.font(RailTokens.fsMeta, .semibold))
                        .foregroundStyle(RailTokens.stateWorking)
                }
                .buttonStyle(.plain)
            }
            .font(RailTokens.font(RailTokens.fsMeta))
        } else {
            Text("Banner for the events checked below.")
                .font(RailTokens.font(RailTokens.fsMeta)).foregroundStyle(RailTokens.textSecondary)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(RailTokens.font(RailTokens.fsMeta, .bold))
                .tracking(0.5)
                .foregroundStyle(RailTokens.textTertiary)
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 8).fill(RailTokens.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
        }
    }

    // MARK: ABOUT (Batch 121a `F74v4D`, ADR-071)

    /// The SwitchStation family (links), then one Rail card: version + Check for Updates, open source + GitHub
    /// (from the public release, Batch 126), Get the Guide (Rail only, ADR-081 / 082 Am. 1). Every link opens the browser: the Rail
    /// itself never connects to the internet (TT21.6).
    private let origin = BuildIdentity.origin

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ABOUT").font(RailTokens.font(RailTokens.fsMeta, .bold)).tracking(0.5).foregroundStyle(RailTokens.textTertiary)
            Text("The SwitchStation family").font(RailTokens.font(RailTokens.fsBody, .semibold)).foregroundStyle(RailTokens.textPrimary)
            VStack(spacing: 0) {
                familyRow(NSApp.applicationIconImage, RailBranding.Family.rail.name, RailBranding.Family.rail.line, link: "Website", arrow: "arrow.up.right") {
                    NSWorkspace.shared.open(RailBranding.website)
                }
                divider
                if workspaceOutdated {
                    familyRow(RailBranding.workspaceIcon, RailBranding.Family.workspace.name, RailBranding.Family.workspace.line,
                              link: "Update needed", arrow: "arrow.up.right", warning: true) {
                        NSWorkspace.shared.open(RailBranding.download)
                    }
                } else {
                    familyRow(RailBranding.workspaceIcon, RailBranding.Family.workspace.name, RailBranding.Family.workspace.line,
                              link: workspaceInstalled ? "Open" : "Get", arrow: workspaceInstalled ? "chevron.right" : "arrow.up.right") {
                        if workspaceInstalled { openWorkspace() } else { NSWorkspace.shared.open(RailBranding.download) }
                    }
                }
                divider
                familyRow(RailBranding.remoteIcon, RailBranding.Family.remote.name, RailBranding.Family.remote.line, link: RailBranding.Family.remoteLinkTitle,
                          arrow: "arrow.up.right") {
                    NSWorkspace.shared.open(RailBranding.Family.remoteLink)
                }
            }
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 8).fill(RailTokens.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
            VStack(spacing: 0) {
                if let newer = update.state.aboutOffer {
                    // U10 §4upd: Workspace installs it (R-RUP-1); the Rail never downloads anything itself.
                    row("\(RailBranding.appName) \(RailBranding.version)", "\(newer) available · installs through Workspace") {
                        Button("Update to \(newer)") { update.install() }
                            .buttonStyle(.borderedProminent)
                            .tint(RailTokens.stateWorking)
                    }
                } else {
                    row("\(RailBranding.appName) \(RailBranding.version)", "Build \(RailBranding.build) · Free, no limits") {
                        Button("Check for Updates…") { NSWorkspace.shared.open(RailBranding.updates) }
                    }
                }
                // Batch 124 (U10 `HDt59` / `jM2IK`, rules `kSl9B`): where this build comes from; a dev build shows the
                // Batch 123 dev row instead (`VJdwT`). Display only.
                divider
                row(origin.title(), origin.detail(publisher: RailBranding.publisher)) {
                    if let commit = origin.commit, let url = RailBranding.commitURL(commit) {
                        Button("View Commit") { NSWorkspace.shared.open(url) }
                    }
                }
                if RailBranding.isPublicSource {
                    divider
                    row("Open source · Apache-2.0", "Never connects to the internet. Read the code on GitHub.") {
                        Button("View on GitHub") { NSWorkspace.shared.open(RailBranding.github) }
                    }
                } else {
                    divider
                    row("Rail never connects to the internet", "Every feature, unlimited sessions and projects.") { EmptyView() }
                }
                if let guide = RailBranding.guide {
                    divider
                    row("Enjoying Rail?", "Read Stop Babysitting Your Agents - pay what you want, including $0.") {
                        Button { NSWorkspace.shared.open(guide) } label: { Label("Get the Guide", systemImage: "book") }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(RailTokens.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
            HStack(spacing: 4) {
                linkText("Privacy") { NSWorkspace.shared.open(RailBranding.privacy) }
                Text("·").foregroundStyle(RailTokens.textTertiary)
                linkText("Report an Issue") { NSWorkspace.shared.open(RailBranding.reportIssue) }
            }
            .font(RailTokens.font(RailTokens.fsMeta))
        }
    }

    private var divider: some View { Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1) }

    private func familyRow(_ icon: NSImage?, _ name: String, _ line: String, link: String, arrow: String,
                           warning: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if let icon { Image(nsImage: icon).resizable() } else { RoundedRectangle(cornerRadius: 6).fill(RailTokens.surfaceBorder) }
                }
                .frame(width: 24, height: 24)
                Text(name).font(RailTokens.font(12, .semibold)).foregroundStyle(RailTokens.textPrimary)
                Text(line).font(RailTokens.font(11)).foregroundStyle(RailTokens.textSecondary).lineLimit(1)
                Spacer(minLength: 8)
                Text(link).font(RailTokens.font(11, .medium)).foregroundStyle(warning ? RailTokens.stateWarning : RailTokens.stateWorking)
                Image(systemName: arrow).font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(warning ? RailTokens.stateWarning : RailTokens.stateWorking)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func linkText(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).foregroundStyle(RailTokens.textSecondary) }.buttonStyle(.plain)
    }

    private func row<Control: View>(_ label: String, _ help: String, @ViewBuilder control: () -> Control) -> some View {
        row(label, help: {
            Text(help).font(RailTokens.font(RailTokens.fsMeta)).foregroundStyle(RailTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }, control: control)
    }

    private func row<Help: View, Control: View>(_ label: String, @ViewBuilder help: () -> Help,
                                                @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(RailTokens.font(RailTokens.fsBody)).foregroundStyle(RailTokens.textPrimary)
                help()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
    }
}

/// U10 R12 · one event: checkbox + label (banner and voice, ADR-010 Am. 1), then the spoken phrase
/// field · Play · Reset (`VwFhO` / `S6bQZ`). With Voice off only the field line dims; it stays
/// editable and Play always speaks.
private struct PhraseRow: View {
    let title: String
    let kind: AnnouncementKind
    @Binding var isOn: Bool
    @Binding var text: String
    let voiceEnabled: Bool
    let speech: SpeechAnnouncer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Text(title).font(RailTokens.font(12)).foregroundStyle(RailTokens.textPrimary)
            }
            .toggleStyle(.checkbox)
            HStack(spacing: 4) {
                TextField("", text: Binding(get: { text }, set: { text = SpokenText.clamp($0) }),
                          prompt: Text(SpokenText.defaultText(kind)).foregroundStyle(RailTokens.textTertiary))
                    .textFieldStyle(.plain)
                    .font(RailTokens.font(12))
                    .foregroundStyle(RailTokens.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 5).fill(RailTokens.surfaceBg))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
                iconButton("play", help: "Play") {
                    // Preview names this app in place of a project (U10 R12).
                    speech.preview(SpokenText.render(template: text, kind: kind, label: "SwitchStation"))
                }
                iconButton("arrow.counterclockwise", help: "Reset to default") { text = "" }
            }
            .padding(.leading, 20)
            .opacity(voiceEnabled ? 1 : 0.45)
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(RailTokens.textSecondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverFillStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

extension FullScreenRailMode {
    /// U10 §4h popup labels.
    var title: String {
        switch self {
        case .agentApps: "Agent apps only"
        case .always: "Always"
        case .never: "Never"
        }
    }
}
