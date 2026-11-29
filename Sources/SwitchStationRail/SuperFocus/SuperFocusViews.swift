import SwiftUI
import SwitchStationCore

/// What the Rail views need to know about a running Super Focus (ADR-080, U06 §4sf). Changes only on start / end,
/// so the Rail does not re-render every second; the countdown observes `SuperFocusClock` on its own.
struct SuperFocusMute: Equatable {
    var focus: SuperFocus?
    /// Sessions outside the focused project (state mode rows).
    var mutedSessionIDs: Set<String> = []

    var isActive: Bool { focus != nil }
    func mutes(projectKey key: String?) -> Bool { focus?.mutes(projectKey: key) ?? false }
    func isFocused(projectKey key: String?) -> Bool { focus != nil && key == focus?.projectKey }
}

private struct SuperFocusMuteKey: EnvironmentKey {
    static let defaultValue = SuperFocusMute()
}

extension EnvironmentValues {
    var superFocusMute: SuperFocusMute {
        get { self[SuperFocusMuteKey.self] }
        set { self[SuperFocusMuteKey.self] = newValue }
    }
}

extension View {
    /// SF-2 / SF-3: grey and faded, still live. No hit-testing change: clicks go to the panel controller, which asks
    /// "Leave Super Focus?" first.
    func superFocusMuted(_ muted: Bool, opacity: Double = 0.35) -> some View {
        modifier(SuperFocusMutedModifier(muted: muted, opacity: opacity))
    }
}

private struct SuperFocusMutedModifier: ViewModifier {
    let muted: Bool
    let opacity: Double
    @Environment(\.workingPulseEnabled) private var pulse

    func body(content: Content) -> some View {
        content
            .environment(\.workingPulseEnabled, pulse && !muted)  // no pulse for grey projects
            .grayscale(muted ? 1 : 0)
            .opacity(muted ? opacity : 1)
    }
}

/// "18:42" from the shared clock.
struct SuperFocusCountdown: View {
    let focus: SuperFocus
    @EnvironmentObject private var clock: SuperFocusClock
    var size: CGFloat = 9

    var body: some View {
        Text(focus.countdown(at: clock.now))
            .font(RailTokens.font(size, .semibold))
            .monospacedDigit()
            .foregroundStyle(RailTokens.stateWorking)
    }
}

/// SF-2 (`jLBg2`): top of the collapsed Rail - crosshair + countdown; hover names the focus, click ends it.
struct SuperFocusCap: View {
    let focus: SuperFocus
    let width: CGFloat
    let end: () -> Void

    var body: some View {
        Button(action: end) {
            VStack(spacing: 2) {
                Image(systemName: "scope")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(RailTokens.stateWorking)
                SuperFocusCountdown(focus: focus)
            }
            .padding(.top, 7)
            .padding(.bottom, 6)
            .frame(width: width)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .railTooltip("Super Focus · \(focus.projectName)\nClick to end")
        .help("Super Focus · \(focus.projectName) - click to end")
        .accessibilityLabel("Super Focus on \(focus.projectName). End Super Focus")
    }
}

/// Red stop button (SF-3 `sbXKW`, SF-4 `wCDY1`): a square in a circle, like a player's stop.
struct SuperFocusStopButton: View {
    var size: CGFloat = 20
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(RailTokens.stateNeedsFeedback.opacity(0.15))
                Circle().strokeBorder(RailTokens.stateNeedsFeedback, lineWidth: 1)
                RoundedRectangle(cornerRadius: 1.5).fill(RailTokens.stateNeedsFeedback)
                    .frame(width: (size * 0.36).rounded(), height: (size * 0.36).rounded())
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("End Super Focus")
        .accessibilityLabel("End Super Focus")
    }
}

/// SF-3 (`nsd4k`): strip under the expanded Rail's header.
struct SuperFocusStrip: View {
    let focus: SuperFocus
    let end: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "scope")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(RailTokens.stateWorking)
            Text("Super Focus · \(focus.projectName)")
                .font(RailTokens.font(12, .semibold))
                .foregroundStyle(RailTokens.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            SuperFocusCountdown(focus: focus, size: 12)
            SuperFocusStopButton(action: end)
        }
        .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
        .background(RailTokens.stateWorking.opacity(0.1))
        .overlay(alignment: .bottom) { Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1) }
    }
}

/// SF-5 (`SBAMM`): asked before a click leaves the focus.
struct LeaveSuperFocusView: View {
    let focus: SuperFocus
    let stay: () -> Void
    let switchProject: () -> Void
    @EnvironmentObject private var clock: SuperFocusClock

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Leave Super Focus?")
                    .font(RailTokens.font(13, .semibold))
                    .foregroundStyle(RailTokens.textPrimary)
                Text("\(focus.countdown(at: clock.now)) left on \(focus.projectName).")
                    .font(RailTokens.font(RailTokens.fsMeta))
                    .foregroundStyle(RailTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                PanelButton(title: "Switch Project", style: .destructive, action: switchProject)
                PanelButton(title: "Stay Focused", style: .primary, action: stay)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .frame(width: 220)
        .panelChrome()
        .onExitCommand(perform: stay)
    }
}

/// SF-6 (`F3dl1`): recap when the focus ends.
struct SuperFocusRecapView: View {
    let recap: SuperFocusRecap
    let close: () -> Void
    let focusAgain: () -> Void
    let review: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "scope")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(RailTokens.stateWorking)
                Text("While you were focused")
                    .font(RailTokens.font(13, .semibold))
                    .foregroundStyle(RailTokens.textPrimary)
                Spacer(minLength: 4)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(RailTokens.textTertiary)
                        .frame(width: 16, height: 16).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            Text(recap.subtitle)
                .font(RailTokens.font(RailTokens.fsMeta))
                .foregroundStyle(RailTokens.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                if recap.nothingNeedsYou {
                    Text("Nothing needs you")
                        .font(RailTokens.font(12))
                        .foregroundStyle(RailTokens.textPrimary)
                }
                ForEach(Array(recap.lines.enumerated()), id: \.offset) { _, line in
                    HStack(spacing: 8) {
                        Circle().fill(RailTokens.stateColor(line.state)).frame(width: 8, height: 8)
                        Text(line.text).font(RailTokens.font(12)).foregroundStyle(RailTokens.textPrimary)
                    }
                }
            }
            HStack(spacing: 8) {
                PanelButton(title: "Focus 25 min more", style: .secondary, action: focusAgain)
                PanelButton(title: "Review now", style: .primary, action: review)
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(width: 262)
        .panelChrome()
    }
}

struct PanelButton: View {
    enum Style { case primary, secondary, destructive }
    let title: String
    let style: Style
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(RailTokens.font(12, .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: 6).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(stroke, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var foreground: Color {
        switch style {
        case .primary: .white
        case .secondary: RailTokens.textPrimary
        case .destructive: RailTokens.stateNeedsFeedback
        }
    }

    private var fill: Color {
        switch style {
        case .primary: RailTokens.stateWorking
        case .secondary: RailTokens.surfaceHover
        case .destructive: RailTokens.stateNeedsFeedback.opacity(0.15)
        }
    }

    private var stroke: Color {
        switch style {
        case .primary: RailTokens.stateWorking
        case .secondary: RailTokens.surfaceBorder
        case .destructive: RailTokens.stateNeedsFeedback
        }
    }
}

extension View {
    /// Raised card used by the Super Focus panels.
    func panelChrome() -> some View {
        background(RoundedRectangle(cornerRadius: 10).fill(RailTokens.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
    }
}

/// SF-4 (`I7AJy`): menu bar item - "◎ Super Focus" + red stop button, then "<project> · mm:ss left".
struct SuperFocusMenuItemView: View {
    let focus: SuperFocus
    let end: () -> Void
    @EnvironmentObject private var clock: SuperFocusClock

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Image(systemName: "scope")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(RailTokens.stateWorking)
                Text("Super Focus")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                SuperFocusStopButton(size: 18, action: end)
            }
            Text("\(focus.projectName) · \(focus.countdown(at: clock.now)) left")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 18)
        }
        .padding(EdgeInsets(top: 3, leading: 14, bottom: 4, trailing: 12))
        .frame(width: 250, alignment: .leading)
    }
}
