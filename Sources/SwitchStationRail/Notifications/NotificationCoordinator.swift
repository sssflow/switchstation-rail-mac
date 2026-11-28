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
    private let actions: SessionActions
    private let identity: BannerIdentity
    private var cancellables: Set<AnyCancellable> = []
    /// Banner click waiting for our own activation (see `route`).
    private var pendingClickID: String?

    init(settings: NotificationSettings, permission: NotificationPermissionService, speech: SpeechAnnouncer,
         focus: FocusTracker, actions: SessionActions, identity: BannerIdentity) {
        self.settings = settings
        self.permission = permission
        self.speech = speech
        self.focus = focus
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
        let windowActive = focus.isWindowFocused(session)
        let announcements = NotificationPolicy.announcements(for: transition, channels: settings.channels,
                                                             windowActive: windowActive)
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
            // The first banner asks for permission in context (decision recorded in REPORT).
            var status = await permission.currentStatus()
            if status == .notDetermined { status = await permission.request() }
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
