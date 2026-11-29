import AppKit
import SwiftUI
import SwitchStationCore

/// The two Super Focus cards beside the Rail (ADR-080): "Leave Super Focus?" (SF-5) and the recap (SF-6).
/// A non-activating panel that may become key (Enter / Esc work) without bringing SwitchStation forward.
@MainActor
final class SuperFocusPanelController {
    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    static let gap: CGFloat = 8
    static let recapAutoClose: TimeInterval = 8

    private let clock: SuperFocusClock
    private let panel: KeyPanel = {
        let panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        return panel
    }()
    private var closeWork: DispatchWorkItem?
    private var outsideMonitor: Any?
    private var onOutside: (() -> Void)?

    init(clock: SuperFocusClock) {
        self.clock = clock
    }

    /// SF-5, next to the clicked icon / row (`anchor` in screen coordinates). A click elsewhere = Stay.
    func showLeave(focus: SuperFocus, anchor: CGRect, stay: @escaping () -> Void, switchProject: @escaping () -> Void) {
        let view = LeaveSuperFocusView(focus: focus,
                                       stay: { [weak self] in self?.close(); stay() },
                                       switchProject: { [weak self] in self?.close(); switchProject() })
        present(view, besideMinX: anchor.minX, midY: anchor.midY, key: true)
        onOutside = { [weak self] in self?.close(); stay() }
    }

    /// SF-6, left of the Rail. "Nothing needs you" closes by itself after 8 s.
    func showRecap(_ recap: SuperFocusRecap, railFrame: CGRect, focusAgain: @escaping () -> Void, review: @escaping () -> Void) {
        let view = SuperFocusRecapView(recap: recap,
                                       close: { [weak self] in self?.close() },
                                       focusAgain: { [weak self] in self?.close(); focusAgain() },
                                       review: { [weak self] in self?.close(); review() })
        present(view, besideMinX: railFrame.minX, midY: railFrame.maxY - min(railFrame.height / 2, 160), key: false)
        onOutside = nil
        if recap.nothingNeedsYou {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.close() } }
            closeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.recapAutoClose, execute: work)
        }
    }

    func close() {
        closeWork?.cancel()
        closeWork = nil
        if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor) }
        outsideMonitor = nil
        onOutside = nil
        panel.orderOut(nil)
    }

    private func present<V: View>(_ view: V, besideMinX minX: CGFloat, midY: CGFloat, key: Bool) {
        close()
        let host = NSHostingView(rootView: view.environmentObject(clock))
        let size = host.fittingSize
        host.frame = CGRect(origin: .zero, size: size)
        panel.contentView = host
        var origin = CGPoint(x: minX - Self.gap - size.width, y: (midY - size.height / 2).rounded())
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: minX - 1, y: midY)) }) ?? NSScreen.main {
            let usable = screen.visibleFrame
            origin.y = min(max(origin.y, usable.minY + 8), usable.maxY - size.height - 8)
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        if key { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.onOutside?() }
        }
    }
}
