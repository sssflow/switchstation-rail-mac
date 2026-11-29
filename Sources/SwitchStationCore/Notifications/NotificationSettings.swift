import Combine
import Foundation

/// Observable view of the notification preferences (ADR-010). The Rail quick toggles (U02/U08) and
/// Settings › NOTIFICATIONS (U10) read and write through this one object, so they stay in sync.
@MainActor
public final class NotificationSettings: ObservableObject {
    private let preferences: AppPreferences

    @Published public var bannerNotificationsEnabled: Bool {
        didSet { preferences.bannerNotificationsEnabled = bannerNotificationsEnabled }
    }
    @Published public var voiceEnabled: Bool {
        didSet { preferences.voiceEnabled = voiceEnabled }
    }
    @Published public var announceOnDone: Bool {
        didSet { preferences.announceOnDone = announceOnDone }
    }
    @Published public var announceOnWaiting: Bool {
        didSet { preferences.announceOnWaiting = announceOnWaiting }
    }
    @Published public var doneSpokenText: String {
        didSet { preferences.doneSpokenText = doneSpokenText }
    }
    @Published public var waitingSpokenText: String {
        didSet { preferences.waitingSpokenText = waitingSpokenText }
    }
    /// Settings › SUPER FOCUS (ADR-080 Am. 1).
    @Published public var superFocusBringForward: Bool {
        didSet { preferences.superFocusBringForward = superFocusBringForward }
    }

    public init(preferences: AppPreferences) {
        self.preferences = preferences
        bannerNotificationsEnabled = preferences.bannerNotificationsEnabled
        voiceEnabled = preferences.voiceEnabled
        announceOnDone = preferences.announceOnDone
        announceOnWaiting = preferences.announceOnWaiting
        doneSpokenText = preferences.doneSpokenText
        waitingSpokenText = preferences.waitingSpokenText
        superFocusBringForward = preferences.superFocusBringForward
    }

    public var channels: NotificationChannels {
        NotificationChannels(banner: bannerNotificationsEnabled, voice: voiceEnabled,
                             announceOnDone: announceOnDone, announceOnWaiting: announceOnWaiting)
    }

    public func template(_ kind: AnnouncementKind) -> String {
        kind == .done ? doneSpokenText : waitingSpokenText
    }

    public func spokenText(_ kind: AnnouncementKind, label: String) -> String {
        SpokenText.render(template: template(kind), kind: kind, label: label)
    }
}
