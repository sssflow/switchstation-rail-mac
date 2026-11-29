import AppKit
import Combine
import SwiftUI
import SwitchStationCore
import SwitchStationKitUI

/// U28 Rail Welcome (Batch 12e, T-REL-05): seven steps, shown once on first launch and again from the menu bar
/// (Welcome to Rail…). Closing the window at any step counts as skipping the rest: nothing is asked (R-WEL-4).
/// No network, no analytics (R-WEL-5).
@MainActor
final class RailWelcome {
    private let environment: AppEnvironment
    private var controller: WelcomeWindowController?

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    /// First launch: open once, until the window has been closed in any way (R-WEL-2).
    func showIfFirstLaunch() {
        guard !environment.preferences.welcomeShown else { return }
        show()
    }

    #if DEBUG
    /// Design checks (debug builds only): open the Welcome at `step` and write the window's content to `url`.
    func writeSnapshot(step: Int, to url: URL) {
        show()
        model?.step = min(max(step, 1), RailWelcomeModel.steps)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated {
                guard let view = self?.controller?.window?.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
        }
    }
    #endif

    private weak var model: RailWelcomeModel?

    func show() {
        if let controller {
            controller.present()
            return
        }
        let model = RailWelcomeModel(environment: environment)
        let controller = WelcomeWindowController(title: "Welcome to \(RailBranding.appName)",
                                                 content: RailWelcomeView(model: model)) { [weak self] in
            MainActor.assumeIsolated {
                self?.environment.preferences.welcomeShown = true
                self?.controller = nil
                AppLog.write("welcome closed at step \(model.step)")
            }
        }
        model.finish = { [weak controller] in controller?.close() }
        self.model = model
        self.controller = controller
        controller.present()
        AppLog.write("welcome shown")
    }
}

/// One agent row of R4 Connect.
enum WelcomeAgentState: Equatable {
    case notFound
    case available
    /// `justAdded`: connected from this window (meta says the hook was added and a backup kept).
    case connected(justAdded: Bool)
    case failed(String)
}

@MainActor
final class RailWelcomeModel: ObservableObject {
    static let steps = 7

    @Published var step = 1
    @Published private(set) var agents: [ProviderID: WelcomeAgentState] = [:]
    @Published private(set) var accessibilityAllowed: Bool
    @Published private(set) var notificationStatus: NotificationPermissionService.Status
    var finish: () -> Void = {}

    private let environment: AppEnvironment
    private var cancellables: Set<AnyCancellable> = []

    init(environment: AppEnvironment) {
        self.environment = environment
        accessibilityAllowed = environment.accessibility.refresh()
        notificationStatus = environment.notificationPermission.status
        refreshAgents()
        environment.accessibility.$isTrusted.removeDuplicates()
            .sink { [weak self] in self?.accessibilityAllowed = $0 }
            .store(in: &cancellables)
        environment.notificationPermission.$status.removeDuplicates()
            .sink { [weak self] in self?.notificationStatus = $0 }
            .store(in: &cancellables)
        // R5: back from System Settings, check again; R4: a hook added elsewhere shows up too.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.environment.accessibility.refresh()
                    self.environment.notificationPermission.refresh()
                    self.refreshAgents()
                }
            }
            .store(in: &cancellables)
    }

    func next() {
        if step < Self.steps { step += 1 } else { finish() }
    }

    // MARK: R4 Connect

    var providers: [ProviderID] { ProviderID.allCases }

    /// An agent counts as present when its home folder exists (`~/.claude`, `~/.codex`, `~/.gemini`).
    func isPresent(_ provider: ProviderID) -> Bool {
        let service = environment.integrations
        let folder = provider.adapter.hookConfig.relativePath.split(separator: "/").first.map(String.init) ?? ""
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: service.home.appendingPathComponent(folder).path,
                                              isDirectory: &isDirectory) && isDirectory.boolValue
    }

    func refreshAgents() {
        environment.integrations.refresh()
        var next: [ProviderID: WelcomeAgentState] = [:]
        for provider in providers {
            let previous = agents[provider]
            switch environment.integrations.status(provider) {
            case .installed:
                next[provider] = .connected(justAdded: previous == .connected(justAdded: true))
            case _ where !isPresent(provider):
                next[provider] = .notFound
            default:
                // Keep a failure on screen until the user tries again.
                if case .failed = previous { next[provider] = previous } else { next[provider] = .available }
            }
        }
        if next != agents { agents = next }
    }

    /// The same install as the Integrations window (backup first).
    func connect(_ provider: ProviderID) {
        let service = environment.integrations
        service.install(provider)
        switch service.outcome {
        case .installed(provider, _):
            agents[provider] = .connected(justAdded: true)
        case .configInvalid(provider, let path):
            agents[provider] = .failed("\(path) is not valid JSON. Fix it, then try again.")
        case .writeFailed(provider, let path, let reason):
            agents[provider] = .failed("Could not write \(path): \(reason)")
        default:
            agents[provider] = .failed("Could not add the hook.")
        }
        service.clearOutcome()
    }

    func meta(_ provider: ProviderID) -> String {
        let state = agents[provider] ?? .notFound
        if state == .notFound { return "Not found on this Mac" }
        var parts = ["Found", "\(provider.supportLevel.title) support"]
        switch state {
        case .connected(true): parts.append("hook added, backup kept")
        case .connected(false): parts.append("hook already added")
        case .failed(let reason): return reason
        default: break
        }
        if provider.adapter.hookApprovalStep != nil {
            parts.append("\(provider.integrationName) asks you to approve the hook once")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: R5 Accessibility

    func openAccessibilitySettings() {
        environment.accessibility.requestAccess()
    }

    // MARK: R6 Notifications

    func allowNotifications() {
        Task {
            let status = await environment.notificationPermission.request()
            if status == .authorized { environment.notificationSettings.bannerNotificationsEnabled = true }
            AppLog.write("welcome notifications → \(status.rawValue)")
            next()
        }
    }

    /// Not Now: banners stay off, so no prompt surprises the user later; they turn on again in Settings.
    func notificationsNotNow() {
        environment.notificationSettings.bannerNotificationsEnabled = false
        next()
    }
}
