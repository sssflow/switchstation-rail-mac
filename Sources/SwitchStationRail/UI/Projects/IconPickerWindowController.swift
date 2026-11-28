import AppKit
import SwitchStationCore
import SwitchStationKitUI
import SwiftUI
import UniformTypeIdentifiers

/// U09 · "Change Icon…" (PRJ-08, ICON-02). A small regular window (it needs keyboard focus for the
/// symbol search); focus goes back to the previous app when it closes. Pen frames `k4jbuK` / `hagho`.
@MainActor
final class IconPickerWindowController: NSObject, NSWindowDelegate {
    private let environment: AppEnvironment
    private var window: NSWindow?
    private var previousApp: NSRunningApplication?

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func show(for project: Project) {
        guard let key = project.key else { return }
        close()
        previousApp = NSWorkspace.shared.frontmostApplication
        let icons = environment.icons
        let view = ProjectIconPicker(
            name: project.name, subtitle: ProjectIdentity.abbreviatedPath(key), colorKey: key,
            initial: environment.projectSettings.iconOverrides[key],
            hasDetectedLogo: icons.hasDetectedLogo(key),
            automatic: icons.automaticSource(for: project), current: icons.source(for: project),
            image: { icons.image(at: $0) },
            done: { [weak self] choice in self?.apply(choice, key: key) },
            cancel: { [weak self] in self?.close() }
        )

        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.contentViewController = NSHostingController(rootView: view)
        window.delegate = self
        window.center()
        self.window = window
        // An accessory app clicked from a non-activating panel is not active; cooperative
        // activation (`activate()`) can be declined, leaving the window without keyboard focus.
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func apply(_ choice: IconPickerResult, key: String) {
        switch choice {
        case .glyph(let glyph, let background):
            environment.icons.choose(glyph, background: background, for: key)
        case .image(let url):
            do { try environment.icons.chooseImage(url, for: key) } catch {
                AppLog.write("icon image copy failed: \(AppLog.describe(error))")
            }
        case .unchanged:
            break
        }
        close()
    }

    func close() {
        window?.delegate = nil
        window?.close()
        window = nil
        if let app = previousApp, app != NSRunningApplication.current { app.activate() }
        previousApp = nil
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

