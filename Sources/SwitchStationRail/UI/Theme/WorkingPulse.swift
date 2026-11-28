import AppKit
import SwitchStationCore
import SwitchStationKit
import SwiftUI

private struct WorkingPulseEnabledKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ActiveFocusKey: EnvironmentKey {
    static let defaultValue = ActiveSessionResolver.Result.none
}

private struct MissionBadgesKey: EnvironmentKey {
    static let defaultValue: [String: MissionBadge] = [:]
}


extension EnvironmentValues {
    /// ACT-02: sessions / project in the focused window, from `FocusTracker`.
    var activeFocus: ActiveSessionResolver.Result {
        get { self[ActiveFocusKey.self] }
        set { self[ActiveFocusKey.self] = newValue }
    }

    /// T-MIS-23: the Mission each session's column coordinates, from `TerminalBridge`.
    var missionBadges: [String: MissionBadge] {
        get { self[MissionBadgesKey.self] }
        set { self[MissionBadgesKey.self] = newValue }
    }

    /// `ProjectSettings.animateWorkingIndicator`, injected at each hosting root (MOT-01).
    var workingPulseEnabled: Bool {
        get { self[WorkingPulseEnabledKey.self] }
        set { self[WorkingPulseEnabledKey.self] = newValue }
    }
}

/// Slow "breathing" of a WORKING dot (MOT-01): opacity 1.0 ↔ 0.35 over 1.6 s. Items only - the
/// summary counts never pulse (POL-01). Off when the setting is off or macOS Reduce Motion is on.
/// Driven by Core Animation on a layer (`LayerPulse`): the render server runs it, so a pulsing Rail costs
/// no app CPU. A SwiftUI `repeatForever` animation ticked the view graph every frame - ~10 % CPU while
/// any session was WORKING, even with the screen locked (QA 37, PERF-01).
private struct WorkingPulse: ViewModifier {
    let active: Bool
    @Environment(\.workingPulseEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if active && enabled && !reduceMotion {
            LayerPulse(content: content)
        } else {
            content
        }
    }
}

/// Hosts `content` in a layer-backed view whose opacity a repeating `CABasicAnimation` breathes.
private struct LayerPulse<Content: View>: NSViewRepresentable {
    let content: Content

    func makeNSView(context: Context) -> PulseHostView<Content> { PulseHostView(rootView: content) }

    func updateNSView(_ view: PulseHostView<Content>, context: Context) {
        view.host.rootView = content
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PulseHostView<Content>, context: Context) -> CGSize? {
        nsView.host.fittingSize
    }
}

private final class PulseHostView<Content: View>: NSView {
    let host: NSHostingView<Content>
    private static var key: String { "workingPulse" }

    init(rootView: Content) {
        host = NSHostingView(rootView: rootView)
        super.init(frame: .zero)
        wantsLayer = true
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { host.fittingSize }

    /// Decoration only: clicks and drags reach the row / dock item underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// (Re)attach whenever the view lands in a window - Core Animation drops animations of layers that
    /// leave the tree (Rail collapse/expand, popover close).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let layer, window != nil, layer.animation(forKey: Self.key) == nil else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1.0
        pulse.toValue = RailTokens.pulseMinOpacity
        pulse.duration = RailTokens.pulseHalfPeriod
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.isRemovedOnCompletion = false
        layer.add(pulse, forKey: Self.key)
    }
}

extension View {
    /// Applies the working pulse when `state` is WORKING.
    func workingPulse(_ state: SessionState?) -> some View {
        modifier(WorkingPulse(active: state == .working))
    }

    /// Applies the same pulse on any condition, e.g. DONE with background tasks (ADR-009 Am. 1).
    func workingPulse(active: Bool) -> some View {
        modifier(WorkingPulse(active: active))
    }
}

/// `component.active-marker` (`JMDy6`): 3 × 16 pt bar at the left edge of the active item (ACT-02).
struct ActiveMarker: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(RailTokens.textPrimary)
            .frame(width: 3, height: 16)
            .accessibilityHidden(true)
    }
}
