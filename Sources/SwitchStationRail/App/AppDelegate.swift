import AppKit
import SwitchStationCore
import SwitchStationKit
import SwitchStationKitUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var environment: AppEnvironment!
    private var rail: RailPanelController?
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Batch 12b (U05 §4rel): from the disk image or Downloads, offer to move first - hooks must point at a path
        // that stays. Nothing below runs when the app moves or quits.
        guard MoveToApplications.check(appName: RailBranding.appName, shortName: "Rail",
                                       reason: "Agent hooks need a fixed place, so Rail sets them up only from the Applications folder.")
        else { return }
        // RB-09 / BRAND-12: before anything touches the support directory or preferences. Sidepulse's
        // folder and preferences first (the newer ones), then pre-rebrand Attention Rail if still nothing.
        // A dev build (ADR-075) starts empty in SwitchStationDev: it never copies the installed apps' old data.
        if SwitchStationPaths.channel == .stable {
            let renamed = SupportMigration.run()
            let supportMigration = LegacyMigration.migrateSupportDirectory()
            let importedSidepulse = LegacyMigration.importDefaults(legacyDomain: LegacyMigration.sidepulseDefaultsDomain,
                                                                  marker: LegacyMigration.importedSidepulseMarkerKey)
            let importedDefaults = LegacyMigration.importDefaults()
            AppLog.rotateIfNeeded()
            if renamed != .alreadyPresent || importedSidepulse != nil {
                AppLog.write("rename migration: support=\(renamed) defaults=\(importedSidepulse.map(String.init) ?? "done")")
            }
            if supportMigration != .alreadyPresent || importedDefaults != nil {
                AppLog.write("legacy migration: support=\(supportMigration) defaults=\(importedDefaults.map(String.init) ?? "done")")
            }
        } else {
            AppLog.rotateIfNeeded()
            AppLog.write("development build: data in \(SwitchStationPaths.folderName)")
        }
        environment = AppEnvironment()
        AppLog.write("=== launch ax=\(environment.accessibility.isTrusted) v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev") policy=\(NSApp.activationPolicy().rawValue)")

        var trackingAvailable = true
        do {
            try environment.receiver.start()
        } catch SocketError.alreadyRunning {
            // ADR-075 §4: the running Rail keeps its socket; this one says so and quits.
            AppLog.write("another SwitchStation Rail instance owns the socket - quitting")
            Self.showAlreadyRunning()
            NSApp.terminate(nil)
            return
        } catch {
            // Tracking is unavailable, but the app stays up (no crash); the menu says so (U05 §5).
            trackingAvailable = false
            AppLog.write("socket start failed: \(AppLog.describe(error))")
        }

        environment.agentSessions.start()
        environment.terminal.start()
        environment.dispatcher.startLivenessChecks()

        let rail = RailPanelController(environment: environment)
        self.rail = rail
        // T-UX-04: Workspace zooms its windows beside the Rail.
        environment.terminal.railBand = { [weak rail] in
            rail.map { RailBand(visible: $0.isVisible, collapsedWidth: Double($0.collapsedWidth)) }
        }
        menuBar = MenuBarController(environment: environment, rail: rail, trackingAvailable: trackingAvailable)
        rail.openIntegrations = { [weak self] in self?.menuBar?.openIntegrationsWindow() }
        if environment.preferences.railVisible { rail.show() }
        // U28 R-WEL-2: the Welcome opens once, after Move to Applications and the normal setup above.
        environment.welcome.showIfFirstLaunch()
        // ADR-080 SF-7: a Super Focus that ended while the Rail was closed shows its recap now.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.environment?.superFocus.resumeAfterLaunch() }
        }
        #if DEBUG
        installDebugHooks(rail: rail)
        #endif
    }

    #if DEBUG
    /// Dev-only local hooks (distributed notifications, no network): a maintainer snapshot script posts
    /// `com.sssflow.switchstation.rail.debug.snapshot`. Any process in the login session can post it, so the
    /// target must be a `.png` path that is not a symlink (a debug build never overwrites another kind of file).
    private func installDebugHooks(rail: RailPanelController) {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.sssflow.switchstation.rail.debug.snapshot"), object: nil, queue: .main) { note in
            // object = "<absolute png path>|<light|dark|system>|<expanded|collapsed>[-animated][|state|project]"
            let parts = (note.object as? String)?.split(separator: "|").map(String.init) ?? []
            guard parts.count >= 3, Self.isSafeSnapshotPath(parts[0]) else { return }
            MainActor.assumeIsolated {
                if parts.count > 3, let mode = RailDisplayMode(rawValue: parts[3]) { rail.setDisplayMode(mode) }
                rail.setExpanded(parts[2].hasPrefix("expanded"), animated: parts[2].hasSuffix("-animated"))
                let appearance: NSAppearance.Name? = parts[1] == "dark" ? .darkAqua : parts[1] == "light" ? .aqua : nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    MainActor.assumeIsolated { rail.writeSnapshot(to: URL(fileURLWithPath: parts[0]), appearance: appearance) }
                }
            }
        }
        // `…debug.superfocus`: "start|<project key>|<minutes>" or "end" (ADR-080 design checks, no clicks needed).
        center.addObserver(forName: .init("com.sssflow.switchstation.rail.debug.superfocus"), object: nil, queue: .main) { [weak self] note in
            let parts = (note.object as? String)?.split(separator: "|").map(String.init) ?? []
            MainActor.assumeIsolated {
                guard let focus = self?.environment?.superFocus else { return }
                if parts.first == "end" { focus.end(.stopped); return }
                guard parts.count == 3, parts[0] == "start", let minutes = Int(parts[2]),
                      let project = focus.projects().first(where: { $0.key == parts[1] }) else { return }
                focus.start(project, minutes: minutes)
            }
        }
        // `…debug.welcome`: "<absolute png path>|<step>" opens the Welcome at that step and snapshots it (U28 checks).
        center.addObserver(forName: .init("com.sssflow.switchstation.rail.debug.welcome"), object: nil, queue: .main) { [weak self] note in
            let parts = (note.object as? String)?.split(separator: "|").map(String.init) ?? []
            guard parts.count == 2, Self.isSafeSnapshotPath(parts[0]), let step = Int(parts[1]) else { return }
            MainActor.assumeIsolated {
                self?.environment?.welcome.writeSnapshot(step: step, to: URL(fileURLWithPath: parts[0]))
            }
        }
        // `…debug.railupdate`: "clear" or "<available|installing|failed>|<version>|<required 0/1>|<message>|<workspace
        // version>" stands in for Workspace's `railUpdate` + handshake (ADR-085 design checks, no Workspace needed).
        center.addObserver(forName: .init("com.sssflow.switchstation.rail.debug.railupdate"), object: nil, queue: .main) { [weak self] note in
            let parts = (note.object as? String)?.components(separatedBy: "|") ?? []
            MainActor.assumeIsolated {
                guard let update = self?.environment?.terminal.update else { return }
                if parts.first == "clear" { update.workspaceGone(); return }
                guard parts.count >= 3, let phase = RailUpdateStatus.Phase(rawValue: parts[0]) else { return }
                if parts.count > 4, !parts[4].isEmpty { update.workspaceHandshake(version: parts[4]) }
                let message = parts.count > 3 && !parts[3].isEmpty ? parts[3] : nil
                update.receive(RailUpdateStatus(version: parts[1], phase: phase, required: parts[2] == "1", message: message))
            }
        }
        // `…debug.railupdate.snapshot`: "<absolute png path>|<statusitem|settings>" (U05 dot, U10 ABOUT row).
        center.addObserver(forName: .init("com.sssflow.switchstation.rail.debug.railupdate.snapshot"), object: nil, queue: .main) { [weak self] note in
            let parts = (note.object as? String)?.split(separator: "|").map(String.init) ?? []
            guard parts.count == 2, Self.isSafeSnapshotPath(parts[0]) else { return }
            let url = URL(fileURLWithPath: parts[0])
            MainActor.assumeIsolated {
                switch parts[1] {
                case "statusitem": self?.menuBar?.writeStatusItemSnapshot(to: url)
                case "settings": self?.environment?.settingsWindow.writeSnapshot(to: url)
                default: break
                }
            }
        }
        // `…debug.integrations`: open the Integrations window, as the menu item does (design checks of U04).
        center.addObserver(forName: .init("com.sssflow.switchstation.rail.debug.integrations"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuBar?.showIntegrations() }
        }
    }

    /// Absolute, ends in `.png`, no `..`, and if something is already there it is a regular file (not a link).
    nonisolated static func isSafeSnapshotPath(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.lowercased().hasSuffix(".png"),
              !path.split(separator: "/").contains("..") else { return false }
        var info = stat()
        if lstat(path, &info) != 0 { return errno == ENOENT }
        return (info.st_mode & S_IFMT) == S_IFREG
    }
    #endif

    /// "SwitchStation Rail is already running" (TT21.5). A dev build names its channel: a dev Rail runs beside the
    /// installed one, so the one already running here is another dev Rail.
    private static func showAlreadyRunning() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "\(RailBranding.appName) is already running"
        alert.informativeText = SwitchStationPaths.channel.aboutLine.map { "\($0). Quit the other development Rail first." }
            ?? "Find it in the menu bar."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    func applicationWillTerminate(_ notification: Notification) {
        environment?.receiver.stop()
        environment?.terminal.stop()
        environment?.agentSessions.stop()
        AppLog.write("=== terminate")
    }
}
