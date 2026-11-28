import AppKit
import Combine
import CoreGraphics
import SwitchStationCore

/// ADR-016 (FS-02): publishes whether the Rail should step aside for a full-screen app on the main
/// screen, from the window server's owner / layer / bounds / alpha - never titles, so no Screen
/// Recording permission and nothing about the app's content.
@MainActor
final class FullScreenWatcher: ObservableObject {
    @Published private(set) var suppressRail = false

    private let store: SessionStore
    private let settings: ProjectSettings
    private var cancellables: Set<AnyCancellable> = []
    private var checkScheduled = false

    init(store: SessionStore, settings: ProjectSettings) {
        self.store = store
        self.settings = settings
        let workspace = NSWorkspace.shared.notificationCenter
        // The Space animation is still running when these arrive: check now and once it has settled.
        workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.didActivateApplicationNotification))
            .sink { [weak self] _ in self?.recheckSoon() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.recheckSoon() }
            .store(in: &cancellables)
        settings.$fullScreenRail.dropFirst()
            .sink { [weak self] _ in self?.scheduleCheck() }
            .store(in: &cancellables)
        store.objectWillChange
            .sink { [weak self] _ in self?.scheduleCheck() }
            .store(in: &cancellables)
        check()
    }

    private func recheckSoon() {
        scheduleCheck()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { self?.check(diagnose: true) }
        }
    }

    /// Coalesces bursts (session updates) into one check after the change has been applied.
    private func scheduleCheck() {
        guard !checkScheduled else { return }
        checkScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.checkScheduled = false
                self?.check()
            }
        }
    }

    private func check(diagnose: Bool = false) {
        let mode = settings.fullScreenRail
        let owner = mode == .always ? nil : Self.fullScreenOwner(diagnose: diagnose)
        let isAgentHost = owner.map { pid in
            FullScreenPolicy.isAgentHost(pid: pid, bundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                                         sessions: store.sessions.values)
        }
        let suppress = !FullScreenPolicy.shouldShowRail(mode: mode, fullScreenIsAgentHost: isAgentHost)
        guard suppress != suppressRail else { return }
        suppressRail = suppress
        AppLog.write("rail \(suppress ? "hidden" : "shown") for full-screen (mode=\(mode.rawValue) agentHost=\(isAgentHost.map(String.init) ?? "none"))")
    }

    /// Desktop windows that only an ordinary Space shows: Finder's desktop and the macOS 14+ wallpaper.
    /// (The Dock keeps its desktop-level window in full-screen Spaces too, so it does not count.)
    private static let desktopIconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
    private static let wallpaperBundleID = "com.apple.wallpaper.agent"

    /// The Rail lives on the main screen (Tech Spec §6); CG and AppKit share its origin.
    private static func fullScreenOwner(diagnose: Bool) -> Int32? {
        guard let screen = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let frame = CGRect(origin: .zero, size: screen.frame.size)
        var desktopVisible = false
        let windows = list.compactMap { info -> FullScreenPolicy.Window? in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw) else { return nil }
            if layer < 0 {
                if FullScreenPolicy.covers(bounds, screenFrame: frame),
                   layer == desktopIconLevel || NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == wallpaperBundleID {
                    desktopVisible = true
                }
                return nil
            }
            return FullScreenPolicy.Window(pid: pid, layer: layer, bounds: bounds,
                                           alpha: info[kCGWindowAlpha as String] as? Double ?? 1)
        }
        let owner = FullScreenPolicy.fullScreenOwner(windows: windows, screenFrame: frame, inFullScreenSpace: !desktopVisible,
                                                     frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                                     excludingPID: ProcessInfo.processInfo.processIdentifier)
        if diagnose { AppLog.debug("full-screen check desktop=\(desktopVisible) owner=\(owner != nil)") }
        return owner
    }
}
