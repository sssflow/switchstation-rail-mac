import SwitchStationCore
import SwiftUI

/// P1-NOT-11 · Quick Toggles (`y4KBn`) on the right of `component.state-legend` (U02 R12–R15, U08 R9).
/// Same preferences as Settings › NOTIFICATIONS. Clicking never collapses the Rail.
struct RailQuickToggles: View {
    @EnvironmentObject private var notifications: NotificationSettings
    @EnvironmentObject private var permission: NotificationPermissionService

    var body: some View {
        // Banner + voice for everyone: the Rail is free, with no plans (ADR-071).
        HStack(spacing: 2) {
            bell
            speaker
        }
    }

    /// Banner on but not allowed by macOS: warning icon; the click asks / opens System Settings
    /// and the preference stays on (U02 R13).
    private var needsPermission: Bool {
        notifications.bannerNotificationsEnabled && permission.isAvailable && permission.status != .authorized
    }

    private var bell: some View {
        let on = notifications.bannerNotificationsEnabled
        let help = needsPermission ? "Notifications need permission"
            : on ? "Turn off notifications" : "Turn on notifications"
        return toggleButton(symbol: needsPermission ? "bell.badge" : on ? "bell" : "bell.slash",
                            color: needsPermission ? RailTokens.stateWarning : on ? RailTokens.textSecondary : RailTokens.textTertiary,
                            help: help) {
            if needsPermission {
                permission.resolve()
            } else {
                notifications.bannerNotificationsEnabled.toggle()
            }
        }
    }

    private var speaker: some View {
        let on = notifications.voiceEnabled
        return toggleButton(symbol: on ? "speaker.wave.2" : "speaker.slash",
                            color: on ? RailTokens.textSecondary : RailTokens.textTertiary,
                            help: on ? "Turn off voice announcements" : "Turn on voice announcements") {
            notifications.voiceEnabled.toggle()
        }
    }

    private func toggleButton(symbol: String, color: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(color)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverFillStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}
