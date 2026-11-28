import AppKit
import SwiftUI
import SwitchStationCore

/// Hover reports from Rail icons (U06 §4k, R-APP-012). `frame` is the icon cell in the hosting view's
/// global SwiftUI coordinates; the controller turns it into screen coordinates.
struct RailTooltipHover: Sendable {
    var began: @MainActor @Sendable (String, CGRect) -> Void = { _, _ in }
    var ended: @MainActor @Sendable (String) -> Void = { _ in }
}

private struct RailTooltipHoverKey: EnvironmentKey {
    static let defaultValue = RailTooltipHover()
}

extension EnvironmentValues {
    var railTooltip: RailTooltipHover {
        get { self[RailTooltipHoverKey.self] }
        set { self[RailTooltipHoverKey.self] = newValue }
    }
}

private struct RailTooltipModifier: ViewModifier {
    let label: String
    @Environment(\.railTooltip) private var tooltip
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { frame = proxy.frame(in: .global) }
                    .onChange(of: proxy.frame(in: .global)) { _, new in frame = new }
            })
            .onHover { inside in inside ? tooltip.began(label, frame) : tooltip.ended(label) }
    }
}

extension View {
    /// R-TIP-1..5: the Rail's own tooltip with `label` (the full project name) beside this icon.
    func railTooltip(_ label: String) -> some View {
        modifier(RailTooltipModifier(label: label))
    }
}

/// The chip (`component.rail-tooltip`, same as the Hub tooltip `FeWj3`).
private struct RailTooltipChip: View {
    let label: String

    var body: some View {
        // A second line (e.g. "Running in background · 2 terminals") shows under the project name, secondary.
        let lines = label.split(separator: "\n", maxSplits: 1).map(String.init)
        VStack(alignment: .leading, spacing: 2) {
            Text(lines.first ?? label)
                .font(.system(size: 11, weight: lines.count > 1 ? .semibold : .regular))
                .foregroundStyle(RailTokens.textPrimary)
            if lines.count > 1 {
                Text(lines[1]).font(.system(size: 10)).foregroundStyle(RailTokens.textSecondary)
            }
        }
            .lineLimit(1)
            .fixedSize()
            .padding(.vertical, 3)
            .padding(.horizontal, 7)
            .background(RoundedRectangle(cornerRadius: 5).fill(RailTokens.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
            .padding(6) // room for the shadow inside the panel
    }
}

/// Shows the chip in its own non-activating panel beside the Rail, so it appears while another app is
/// active (R-TIP-6). Never logs the label.
@MainActor
final class RailTooltipController {
    private let panel: RailPanel = {
        let panel = RailPanel()
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        return panel
    }()
    private var state = RailTooltip()
    private var timer: DispatchWorkItem?
    /// Icon cell in screen coordinates, per label, from the latest hover.
    private var anchors: [String: CGRect] = [:]
    /// Hosting-view global frame → screen rect (the Rail panel's own conversion).
    private let toScreen: (CGRect) -> CGRect

    init(toScreen: @escaping (CGRect) -> CGRect) {
        self.toScreen = toScreen
    }

    var hover: RailTooltipHover {
        RailTooltipHover(began: { [weak self] label, frame in
            guard let self else { return }
            self.anchors[label] = self.toScreen(frame)
            self.run(self.state.hoverBegan(label))
        }, ended: { [weak self] label in
            guard let self else { return }
            self.run(self.state.hoverEnded(label))
        })
    }

    /// R-TIP-3: press on the Rail, popover, menu, Rail move.
    func suppress() {
        run(state.suppress())
    }

    private func run(_ command: RailTooltip.Command) {
        switch command {
        case .none:
            break
        case .schedule(let delay):
            timer?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { guard let self else { return }; self.run(self.state.timerFired()) }
            }
            timer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        case .show(let label):
            timer?.cancel()
            show(label)
        case .hide:
            timer?.cancel()
            panel.orderOut(nil)
        }
    }

    private func show(_ label: String) {
        guard let icon = anchors[label] else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(icon) }?.visibleFrame
            ?? NSScreen.main?.visibleFrame ?? icon
        let hosting = NSHostingView(rootView: RailTooltipChip(label: label))
        let size = hosting.fittingSize
        // The chip sits 6 pt inside the panel (shadow room): place the chip, then grow by that margin.
        let chip = CGSize(width: size.width - 12, height: size.height - 12)
        let origin = RailTooltip.origin(icon: icon, size: chip, screen: screen)
        panel.contentView = hosting
        panel.setFrame(CGRect(x: origin.x - 6, y: origin.y - 6, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }
}
