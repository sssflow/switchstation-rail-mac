import AppKit
import SwitchStationKit

/// "Move <App> to Applications?" at launch (Batch 12b, ADR-084; U05 §4rel `xCzBJ` / U14 §7rel `B3mD3u`, failure
/// `rgJAS`). Call first thing in `applicationDidFinishLaunching`, before hooks, permissions or windows: `true` = go
/// on; `false` = the app is quitting (moved and relaunched, or the user chose Quit) and must set nothing up.
@MainActor
public enum MoveToApplications {
    /// `appName`: "SwitchStation Rail". `shortName`: "Rail" (body text). `reason`: the app's own sentence (R-REL-2).
    public static func check(appName: String, shortName: String, reason: String) -> Bool {
        let bundle = Bundle.main.bundleURL
        let place = AppLocation.of(bundlePath: bundle.path)
        guard place.needsMove else { return true }

        NSApp.activate(ignoringOtherApps: true)
        let ask = NSAlert()
        ask.icon = NSApp.applicationIconImage
        ask.messageText = "Move \(appName) to Applications?"
        ask.informativeText = "\(shortName) is running from \(place.runningFrom). \(reason)"
        ask.addButton(withTitle: "Move to Applications")
        ask.addButton(withTitle: "Quit")
        guard ask.runModal() == .alertFirstButtonReturn else { quit(); return false }

        do {
            try move(bundle, appName: appName)
        } catch {
            let failed = NSAlert()
            failed.icon = badged(NSApp.applicationIconImage)
            failed.messageText = "Couldn't move \(appName)"
            failed.informativeText = "Drag it into the Applications folder in Finder, then open it from there."
            failed.addButton(withTitle: "Quit")
            failed.runModal()
        }
        quit()
        return false
    }

    enum MoveError: Error { case olderCopyRunning, copyFailed }

    /// R-REL-3: older copy to the Trash, copy, drop the quarantine flag (or the copy is translocated again), then
    /// open the copy once this process has exited.
    static func move(_ bundle: URL, appName: String) throws {
        let fm = FileManager.default
        let target = URL(fileURLWithPath: "/Applications/\(appName).app")
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
            throw MoveError.olderCopyRunning
        }
        if fm.fileExists(atPath: target.path) { try fm.trashItem(at: target, resultingItemURL: nil) }
        do { try fm.copyItem(at: bundle, to: target) } catch { throw MoveError.copyFailed }
        run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", target.path], wait: true)
        // Opened by a detached shell after this process is gone, so the new copy never meets this one.
        run("/bin/sh", ["-c", "while kill -0 \(me) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", target.path], wait: false)
    }

    private static func run(_ tool: String, _ args: [String], wait: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try? p.run()
        if wait { p.waitUntilExit() }
    }

    private static func quit() {
        // Terminate after the current launch callback returns.
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    /// The app icon with a warning badge at the bottom right (`rgJAS`).
    static func badged(_ icon: NSImage) -> NSImage {
        let size = NSSize(width: 128, height: 128)
        return NSImage(size: size, flipped: false) { rect in
            icon.draw(in: rect)
            let badge = NSRect(x: rect.maxX - 56, y: 0, width: 56, height: 56)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: badge).fill()
            let config = NSImage.SymbolConfiguration(pointSize: 30, weight: .semibold)
                .applying(.init(paletteColors: [.systemOrange]))
            if let symbol = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let s = symbol.size
                symbol.draw(in: NSRect(x: badge.midX - s.width / 2, y: badge.midY - s.height / 2, width: s.width, height: s.height))
            }
            return true
        }
    }
}
