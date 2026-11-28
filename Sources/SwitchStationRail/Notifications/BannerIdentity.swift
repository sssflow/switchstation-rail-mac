import AppKit
import SwitchStationCore
import SwiftUI
@preconcurrency import UserNotifications

/// Project identity of a banner (ADR-010 Am. 2, U12): title = project name as the Rail shows it,
/// thumbnail = the project's Rail icon, banners grouped per project. Local files only, no network.
@MainActor
struct BannerIdentity {
    let store: SessionStore
    let projectSettings: ProjectSettings
    let icons: ProjectIconStore

    struct Resolved {
        let title: String
        let threadIdentifier: String
        let attachment: UNNotificationAttachment?
    }

    func resolve(for session: AgentSession) -> Resolved {
        let project = ProjectGrouping.projects(sessions: store.visibleSessions.values, pinned: projectSettings.railPinned,
                                                names: projectSettings.projectNames)
            .first { $0.sessions.contains { $0.id == session.id } }
        guard let project, !project.isOther else {
            // "Other" has no project icon: label only, grouped per session as before.
            return Resolved(title: session.label, threadIdentifier: session.id, attachment: nil)
        }
        return Resolved(title: project.name, threadIdentifier: "project:\(project.id)",
                        attachment: attachment(for: icons.source(for: project)))
    }

    /// Renders the Rail tile to a PNG the notification center takes over (it moves the file).
    private func attachment(for source: ProjectIconSource) -> UNNotificationAttachment? {
        let appearance = NSApp.effectiveAppearance
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        var png: Data?
        appearance.performAsCurrentDrawingAppearance {
            let renderer = ImageRenderer(content: ProjectIconView(source: source, size: 64)
                .environmentObject(icons)
                .environment(\.colorScheme, dark ? .dark : .light))
            renderer.scale = 2
            png = renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }
        guard let png else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SwitchStation-banner", isDirectory: true)
        let url = dir.appendingPathComponent("\(UUID().uuidString).png")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: url)
            return try UNNotificationAttachment(identifier: "project-icon", url: url)
        } catch {
            AppLog.write("notify banner icon skipped: \(AppLog.describe(error))")
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }
}
