import AppKit
import ApplicationServices
import Combine

/// Accessibility trust status (WIN-01, FR-012). Observable so the menu/rail update without restart.
@MainActor
final class AccessibilityService: ObservableObject {
    @Published private(set) var isTrusted: Bool = AXIsProcessTrusted()
    /// Lives for the app's lifetime (owned by AppEnvironment), so the observer is never removed.
    private var observer: NSObjectProtocol?

    init() {
        // Posted by the system when any app's Accessibility permission changes. The trust value is
        // updated slightly after the notification, so re-check after a short delay.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { _ = self?.refresh() }
            }
        }
    }

    @discardableResult
    func refresh() -> Bool {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted {
            isTrusted = trusted
            AppLog.write("accessibility trusted=\(trusted)")
        }
        return trusted
    }

    /// Shows the system prompt (adds the app to the list) and opens the right Settings pane.
    func requestAccess() {
        // Literal value of kAXTrustedCheckOptionPrompt (the global is not concurrency-safe in Swift 6).
        let key = "AXTrustedCheckOptionPrompt"
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        openSettings()
    }

    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
