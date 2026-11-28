import AppKit
import SwitchStationKitUI
import SwitchStationCore

/// U05 · Menu bar status item and menu (MBR-01..06). App-level controls only - sessions are never
/// listed here (U05 R2). The menu is rebuilt in `menuNeedsUpdate`, so it is always current.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let environment: AppEnvironment
    private let rail: RailPanelController
    private let trackingAvailable: Bool
    private var settingsWindow: SettingsWindowController { environment.settingsWindow }
    private lazy var integrationsWindow = IntegrationsWindowController(service: environment.integrations)
    private let fitToast = FitToastController()

    init(environment: AppEnvironment, rail: RailPanelController, trackingAvailable: Bool) {
        self.environment = environment
        self.rail = rail
        self.trackingAvailable = trackingAvailable
        super.init()
        // MBR-01 / REL-01: monochrome template icon (U11 · mark + 3 dots `MGdAG`/`GcTRw`, 18 pt @1x/@2x - RB-08); follows the
        // light/dark menu bar automatically. Falls back to the SF Symbol when run outside the bundle.
        let image = NSImage(named: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: RailBranding.appName)
        image?.isTemplate = true
        image?.accessibilityDescription = RailBranding.appName
        statusItem.button?.image = image
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let axGranted = environment.accessibility.refresh()
        menu.removeAllItems()

        info(menu, RailBranding.appName)
        // ABOUT-01 (U05 §4l `FceQ0`): first item, like "About …" in every app menu (Workspace too).
        action(menu, "About \(RailBranding.appName)", #selector(showAbout))
        menu.addItem(.separator())
        // T-HUB-09 (ADR-024, U05 `os6bT`): every mode, only when Workspace is installed.
        if HubEntryRules.showsInMenu(workspaceInstalled: environment.terminal.isInstalled) {
            action(menu, "Open Hub", #selector(openHub))
            menu.addItem(.separator())
        }
        action(menu, rail.isVisible ? "Hide Rail" : "Show Rail", #selector(toggleRail))
        // MOVE-04 (ADR-011, U05 `i4nnQk`): disabled at the default position.
        action(menu, "Reset Rail Position", #selector(resetRailPosition)).isEnabled =
            !environment.projectSettings.isRailAtDefaultPosition
        // FIT-01 (ADR-023 + Am. 1, U05 `HSmpi` / `uCdKA`): one shot; nothing to keep clear while the Rail is hidden.
        action(menu, "Fit Front Window Beside Rail", #selector(fitFrontWindowBesideRail)).isEnabled = rail.isVisible
        action(menu, "Fit All Windows Beside Rail", #selector(fitAllWindowsBesideRail)).isEnabled = rail.isVisible
        menu.addItem(.separator())
        if !trackingAvailable {
            info(menu, "Tracking unavailable - another copy may be running")
        }
        // PRJ-02: display mode, ✓ on the current one.
        let mode = environment.projectSettings.displayMode
        action(menu, "By State", #selector(showByState)).state = mode == .state ? .on : .off
        action(menu, "By Project", #selector(showByProject)).state = mode == .project ? .on : .off
        menu.addItem(.separator())
        // PRJ-15 (ADR-018, U05 `rjkeX`): always enabled; only affects project mode.
        action(menu, "Hide Inactive Projects", #selector(toggleHideInactiveProjects)).state =
            environment.projectSettings.hideInactiveProjects ? .on : .off
        menu.addItem(.separator())

        // MBR-03: read from the config files every time the menu opens (never cached).
        environment.integrations.refresh()
        var anyInstalled = false
        for provider in AgentProvider.allCases {
            let status = environment.integrations.status(provider)
            anyInstalled = anyInstalled || status != .notInstalled
            if provider == .codex, status == .installed, environment.integrations.codexAwaitingApproval {
                // U05 4k (T-STB-06): Codex ignores the hooks until they are approved there.
                let item = action(menu, "Codex: Approve hooks in Codex…", #selector(openIntegrations))
                item.image = Self.dotImage(NSColor(red: 0xD9 / 255, green: 0x9A / 255, blue: 0x06 / 255, alpha: 1))
                continue
            }
            info(menu, "\(provider.integrationName): \(status.menuTitle)", dot: status.menuColor)
        }
        // 122a `j9xrl` (ADR-073): Workspace speaks a protocol this Rail no longer serves.
        if environment.terminal.workspaceOutdated {
            let item = action(menu, "Workspace: Update Needed…", #selector(openWorkspaceDownload))
            item.image = Self.dotImage(NSColor(red: 0xE5 / 255, green: 0xA5 / 255, blue: 0x0A / 255, alpha: 1))
        }
        let integrations = action(menu, "Integrations…", #selector(openIntegrations))
        if !anyInstalled {
            // U05 R3: first run - "Integrations…" is the suggested next step.
            integrations.attributedTitle = NSAttributedString(
                string: "Integrations…", attributes: [.font: NSFont.menuFont(ofSize: 0).withWeight(.semibold)])
        }
        menu.addItem(.separator())

        // MBR-04
        info(menu, "Accessibility: \(axGranted ? "Granted" : "Required")",
             dot: axGranted ? .systemGreen : .systemOrange)
        if !axGranted {
            action(menu, "Accessibility Permission…", #selector(requestAccessibility))
        }
        menu.addItem(.separator())

        action(menu, "Reset Sessions", #selector(resetSessions))  // MBR-05
        menu.addItem(.separator())

        // ADR-071 (121a `xND8l`): no license, trial or upgrade line on the Rail.
        let settings = action(menu, "Settings…", #selector(openSettings))  // PRJ-11
        settings.keyEquivalent = ","
        settings.keyEquivalentModifierMask = .command
        menu.addItem(.separator())

        // MBR-06: terminate → AppDelegate closes the socket and removes runtime.sock.
        let quit = NSMenuItem(title: "Quit \(RailBranding.appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    // MARK: actions

    @objc private func openHub() { environment.terminal.openHub() }

    @objc private func showAbout() { AboutPanel.show(website: RailBranding.website) }

    @objc private func toggleRail() {
        let show = !rail.isVisible
        environment.preferences.railVisible = show
        show ? rail.show() : rail.hide()
        AppLog.write("rail \(show ? "shown" : "hidden")")
    }

    @objc private func resetRailPosition() { environment.projectSettings.resetRailPosition() }

    /// FIT-03/04: without Accessibility, ask for it instead of running (U17 R7).
    @objc private func fitFrontWindowBesideRail() {
        guard axForFit() else { return }
        let (result, log) = WindowFitRunner.runFront(collapsedRailWidth: rail.collapsedWidth)
        AppLog.write(log)
        fitToast.show(FitToastView(result), besideRail: rail.frame)
    }

    @objc private func fitAllWindowsBesideRail() {
        guard axForFit() else { return }
        let result = WindowFitRunner.runAll(collapsedRailWidth: rail.collapsedWidth)
        AppLog.write(result.logLine)
        fitToast.show(FitToastView(result), besideRail: rail.frame)
    }

    private func axForFit() -> Bool {
        guard environment.accessibility.refresh() else {
            environment.accessibility.requestAccess()
            return false
        }
        return true
    }

    @objc private func openIntegrations() { integrationsWindow.show() }

    @objc private func openWorkspaceDownload() { NSWorkspace.shared.open(RailBranding.download) }

    @objc private func showByState() { rail.setDisplayMode(.state) }

    @objc private func showByProject() { rail.setDisplayMode(.project) }

    @objc private func toggleHideInactiveProjects() {
        environment.projectSettings.hideInactiveProjects.toggle()
    }

    @objc private func openSettings() { settingsWindow.show() }


    @objc private func requestAccessibility() {
        environment.accessibility.requestAccess()
    }

    @objc private func resetSessions() {
        environment.store.reset()
        AppLog.write("sessions reset")
    }

    // MARK: helpers

    private func info(_ menu: NSMenu, _ title: String, dot: NSColor? = nil) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        if let dot { item.image = Self.dotImage(dot) }
        menu.addItem(item)
    }

    @discardableResult
    private func action(_ menu: NSMenu, _ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }


    /// Status dot (U05 R4). Not a template image, so the color survives in the menu.
    private static func dotImage(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }
}

extension IntegrationStatus {
    /// U05 strings: "Claude Code: Installed" / "Not Installed" / "Needs Repair" / "Config Invalid".
    var menuTitle: String {
        switch self {
        case .notInstalled: "Not Installed"
        case .installed: "Installed"
        case .needsRepair: "Needs Repair"
        case .configInvalid: "Config Invalid"
        }
    }
}

extension NSFont {
    func withWeight(_ weight: NSFont.Weight) -> NSFont {
        NSFont.systemFont(ofSize: pointSize, weight: weight)
    }
}

extension AgentProvider {
    var integrationName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }
}
