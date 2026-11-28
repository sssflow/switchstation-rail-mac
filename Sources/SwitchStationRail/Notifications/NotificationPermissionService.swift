import AppKit
@preconcurrency import UserNotifications

/// P1-NOT-01: notification authorization - status, request, denied state, route to System Settings.
/// A denial never affects the rest of the app; voice works without any permission (ADR-010).
@MainActor
final class NotificationPermissionService: ObservableObject {
    enum Status: String {
        case authorized
        case notDetermined
        case denied
    }

    @Published private(set) var status: Status = .notDetermined

    /// `UNUserNotificationCenter` needs a bundle; a bare `swift run` binary has none and would crash.
    let isAvailable = Bundle.main.bundleIdentifier != nil

    var center: UNUserNotificationCenter? { isAvailable ? .current() : nil }

    init() {
        refresh()
    }

    /// Re-reads the system setting (it can change in System Settings at any time).
    func refresh() {
        Task { _ = await currentStatus() }
    }

    @discardableResult
    func currentStatus() async -> Status {
        guard let center else { return status }
        let next = Self.map(await center.notificationSettings().authorizationStatus)
        if next != status { status = next }
        return next
    }

    /// Shows the system prompt (first time only). Returns the resulting status.
    @discardableResult
    func request() async -> Status {
        guard let center else { return status }
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            AppLog.write("notification permission request failed: \(AppLog.describe(error))")
        }
        return await currentStatus()
    }

    /// Bell warning / "Open Notification Settings…": ask if never asked, else open System Settings.
    func resolve() {
        Task {
            if await currentStatus() == .notDetermined {
                await request()
            } else {
                openSystemSettings()
            }
        }
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func map(_ status: UNAuthorizationStatus) -> Status {
        switch status {
        case .authorized, .provisional, .ephemeral: .authorized
        case .notDetermined: .notDetermined
        case .denied: .denied
        @unknown default: .denied
        }
    }
}
