import AppKit
import SwitchStationCore
import Combine
@preconcurrency import UserNotifications

/// P1-NOT-02: consumes session transitions and delivers announcements (Tech Spec P1.2, P1.7a).
/// Owns no session state - `SessionStore` stays the single source of truth.
///
/// SessionStore ──transition──▶ NotificationCoordinator ──▶ banner + voice (Done, Waiting - ADR-010 Am. 1)
@MainActor
final class NotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    private let settings: NotificationSettings
    private let permission: NotificationPermissionService
    private let speech: SpeechAnnouncer
    private let focus: FocusTracker
    private let superFocus: SuperFocusController
    private let actions: SessionActions
    private let identity: BannerIdentity
    private var cancellables: Set<AnyCancellable> = []
    /// Banner click waiting for our own activation (see `route`).
    private var pendingClickID: String?
    /// The first banner may show the system prompt itself. Off once the Welcome has run (U28 R6 made the choice):
    /// without permission the banner is then simply not shown.
    var asksForPermissionInContext: () -> Bool = { true }

    init(settings: NotificationSettings, permission: NotificationPermissionService, speech: SpeechAnnouncer,
         focus: FocusTracker, superFocus: SuperFocusController, actions: SessionActions, identity: BannerIdentity) {
        self.settings = settings
        self.permission = permission
        self.speech = speech
        self.focus = focus
        self.superFocus = superFocus
        self.actions = actions
        self.identity = identity
        super.init()
        permission.center?.delegate = self
        // 🔊 off mid-sentence → silence right away (U02 R14).
        settings.$voiceEnabled.removeDuplicates().filter { !$0 }
            .sink { [speech] _ in speech.stop() }
            .store(in: &cancellables)
    }

    /// Called by the dispatcher after every applied lifecycle event.
    func handle(_ transition: SessionTransition) {
        guard let session = transition.after, NotificationPolicy.kind(for: transition) != nil else { return }
        // ADR-080 SF-3: during Super Focus every other project is silent - no banner, no voice, Waiting included.
        // The state change itself already happened in the store; only its announcement is dropped.
        if superFocus.mutes(session) {
            AppLog.write("notify s=\(SessionTag.short(session.id)) suppressed (super focus)")
            return
        }
        let windowActive = focus.isWindowFocused(session)
        var announcements = NotificationPolicy.announcements(for: transition, channels: settings.channels,
                                                             windowActive: windowActive)
        // ADR-080 Am. 1 (SF-9): in Super Focus the focused project's session comes forward instead of a banner.
        let now = Date()
        let kind = NotificationPolicy.kind(for: transition)
        let hasWindow = session.binding != nil || actions.hostsInWorkspace(session.id)
        var decision = SuperFocusBringForward.decide(
            kind: kind, channels: settings.channels,
            enabled: settings.superFocusBringForward, focusedProject: superFocus.isActive,
            hasWindow: hasWindow, windowActive: windowActive,
            lastBroughtForward: superFocus.lastBroughtForward, now: now)
        // ADR-087 Pop Up When Needed: same rules for a chosen project, only when no Super Focus runs (a focus decides first).
        var popUp = false
        if decision == .announceAsUsual, !superFocus.isActive,
           PopUpWhenNeeded.applies(mode: settings.popUpMode, projectKey: superFocus.projectKey(session), chosen: settings.popUpProjects) {
            decision = SuperFocusBringForward.decide(kind: kind, channels: settings.channels, enabled: true, focusedProject: true,
                                                     hasWindow: hasWindow, windowActive: windowActive,
                                                     lastBroughtForward: superFocus.lastBroughtForward, now: now)
            popUp = decision != .announceAsUsual
        }
        if popUp, decision == .bringForward, let kind, Self.keyboardBusy {
            // ADR-087 §4: never while the owner types - wait for a quiet keyboard, else a banner.
            announcements.removeAll { $0.channel == .banner }
            superFocus.lastBroughtForward = now
            popUpWhenQuiet(session.id, kind: kind, since: now)
            decision = .speakOnly
            AppLog.write("notify s=\(SessionTag.short(session.id)) pop up waits for a quiet keyboard")
        }
        switch decision {
        case .announceAsUsual:
            break
        case .bringForward:
            let result = actions.switchTo(session.id)
            if result == .noBinding || result.isFailure {
                AppLog.write("notify s=\(SessionTag.short(session.id)) bring forward failed (\(result)) → banner")
            } else {
                superFocus.lastBroughtForward = now
                announcements.removeAll { $0.channel == .banner }
                AppLog.write("notify s=\(SessionTag.short(session.id)) brought forward (\(popUp ? "pop up" : "super focus")) \(result)")
            }
        case .speakOnly:
            announcements.removeAll { $0.channel == .banner }
            AppLog.write("notify s=\(SessionTag.short(session.id)) speak only (\(popUp ? "pop up" : "super focus"))")
        }
        if windowActive {
            AppLog.write("notify s=\(SessionTag.short(session.id)) suppressed (window active)")
        }
        for announcement in announcements {
            switch announcement.channel {
            case .banner: postBanner(announcement.kind, for: session)
            case .voice: speech.speak(settings.spokenText(announcement.kind, label: session.label))
            }
            AppLog.write("notify s=\(SessionTag.short(session.id)) \(announcement.kind.rawValue) → \(announcement.channel.rawValue)")
        }
    }

    // MARK: Pop Up When Needed (ADR-087 §4)

    /// A key went down in the last `typingQuiet` seconds (no permission, no key content).
    private static var keyboardBusy: Bool {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < PopUpWhenNeeded.typingQuiet
    }

    /// Brings the session forward once the keyboard has been quiet; past `maxWait` (or if the switch fails) a banner.
    private func popUpWhenQuiet(_ id: String, kind: AnnouncementKind, since start: Date) {
        Task { @MainActor [weak self] in
            while Self.keyboardBusy, Date().timeIntervalSince(start) < PopUpWhenNeeded.maxWait {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard let self, let session = self.actions.session(id) else { return }
            if Self.keyboardBusy {
                self.postBanner(kind, for: session)
                AppLog.write("notify s=\(SessionTag.short(id)) pop up gave up (typing) → banner")
                return
            }
            let result = self.actions.switchTo(id)
            if result == .noBinding || result.isFailure {
                self.postBanner(kind, for: session)
                AppLog.write("notify s=\(SessionTag.short(id)) pop up failed (\(result)) → banner")
            } else {
                AppLog.write("notify s=\(SessionTag.short(id)) brought forward (pop up, after typing) \(result)")
            }
        }
    }

    // MARK: banner (P1-NOT-04, ADR-010 Am. 2 / U12)

    private func postBanner(_ kind: AnnouncementKind, for session: AgentSession) {
        guard let center = permission.center else { return }
        let content = UNMutableNotificationContent()
        // Title = project as on the Rail, thumbnail = its Rail icon, grouped per project (U12).
        let resolved = identity.resolve(for: session)
        content.title = resolved.title
        content.body = kind == .done ? "Ready for feedback." : "Waiting for you."
        content.threadIdentifier = resolved.threadIdentifier
        if let attachment = resolved.attachment { content.attachments = [attachment] }
        // Routing metadata only (Tech Spec P1.5): never prompt, response or code.
        content.userInfo = ["sessionId": session.id, "event": kind == .done ? "needsFeedback" : "needsInput"]
        // Voice on → it already speaks; the banner stays silent (ADR-010).
        content.sound = settings.voiceEnabled ? nil : .default
        // One banner per session: a newer one (Waiting → Done) replaces the older in Notification Center.
        let request = UNNotificationRequest(identifier: "session:\(session.id)", content: content, trigger: nil)
        let tag = SessionTag.short(session.id)
        Task {
            // Before the Welcome existed the first banner asked in context; after it ran (U28 R6) it never asks.
            var status = await permission.currentStatus()
            if status == .notDetermined, asksForPermissionInContext() { status = await permission.request() }
            guard status == .authorized else {
                AppLog.write("notify s=\(tag) banner skipped (permission \(status.rawValue))")
                return
            }
            do {
                try await center.add(request)
            } catch {
                AppLog.write("notify s=\(tag) banner failed: \(AppLog.describe(error))")
            }
        }
    }

    // MARK: UNUserNotificationCenterDelegate (P1-NOT-05)

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["sessionId"] as? String
        Task { @MainActor in self.route(id) }
        completionHandler()
    }

    /// Click → exact window through the existing switch path. State is left as is (click ≠ Mark Done).
    /// A banner click also activates Sidepulse itself; switching before that lands would let our own
    /// activation push the raised window back. So switch once we are active (we can then hand activation
    /// over), with a short fallback in case activation never comes.
    private func route(_ id: String?) {
        guard let id else { return }
        pendingClickID = id
        if NSApp.isActive { switchFromBanner(); return }
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.switchFromBanner() }
    }

    @objc private func appDidBecomeActive() { switchFromBanner() }

    private func switchFromBanner() {
        NotificationCenter.default.removeObserver(self, name: NSApplication.didBecomeActiveNotification, object: nil)
        guard let id = pendingClickID else { return }
        pendingClickID = nil
        let result = actions.switchTo(id)
        if result == .noBinding { AppLog.write("notification click s=\(SessionTag.short(id)): session gone or unbound") }
    }
}
