import AppKit

// Agent app: LSUIElement=true in Info.plist (no Dock, no Cmd+Tab). The accessory policy is also
// set here so `swift run Sidepulse` (no bundle) behaves the same during development.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
