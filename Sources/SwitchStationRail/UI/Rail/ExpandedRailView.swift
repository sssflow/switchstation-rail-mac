import SwitchStationCore
import SwiftUI

/// U02 / U08 · Expanded Rail shell: header (mode switch + collapse), then a list that scrolls once
/// the Rail reaches `layout.maxHeight` - 80% of the usable screen height, floor 520 (U02 R1, ADR-017). Pen frames `KV5xo` / `JDlmH` / `e4qze` / `gN2eK`.
struct ExpandedRailView<List: View>: View {
    let mode: RailDisplayMode
    let accessibilityTrusted: Bool
    let actions: RailActions
    @ObservedObject var layout: RailLayoutModel
    /// ADR-085 (U02 §4upd): the required-update banner.
    @ObservedObject var update: RailUpdateModel
    @ViewBuilder let list: () -> List
    @Environment(\.superFocusMute) private var superFocus

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                RailHeader(mode: mode, setMode: actions.setDisplayMode,
                           collapse: actions.collapse)
                // ADR-080 SF-3 (`nsd4k`): the focus strip, part of the fixed header.
                if let focus = superFocus.focus {
                    SuperFocusStrip(focus: focus, end: actions.endSuperFocus)
                }
            }
            .measure(.header, into: layout)
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    // U02 §4upd `P486ld`: stacks with the Accessibility banner; blocks nothing.
                    if let banner = update.state.banner(railVersion: RailBranding.version) {
                        RailUpdateBanner(banner: banner, install: update.install)
                    }
                    if !accessibilityTrusted {
                        AccessibilityBanner(open: actions.openAccessibilitySettings)
                    }
                    list()
                }
                .measure(.list, into: layout)
            }
            .scrollIndicators(.automatic)
            .frame(height: layout.scrollHeight)
            StateLegendBar()
        }
        .frame(width: RailTokens.expandedWidth)
        .railChrome()
    }
}

/// State mode list (HUD-04, HUD-08); drag order inside each section (POL-03).
struct StateSectionsList: View {
    let sections: [SessionSection]
    let accessibilityTrusted: Bool
    let actions: RailActions

    var body: some View {
        if sections.isEmpty {
            EmptyRailState()
        }
        ForEach(Array(sections.enumerated()), id: \.element.state) { index, section in
            if index > 0 { RailDivider() }
            SectionHeader(state: section.state, count: section.count)
            ReorderableSessionRows(sessions: section.sessions, accessibilityTrusted: accessibilityTrusted,
                                   actions: actions)
                .padding(.horizontal, 8)
        }
    }
}

/// 1 pt divider between sections / projects.
struct RailDivider: View {
    var body: some View {
        Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1)
            .padding(EdgeInsets(top: 6, leading: 12, bottom: 0, trailing: 12))
    }
}

/// `component.rail-header` (`g2CKtL`) with the State | Project switch (`d0jYp`, PRJ-02).
private struct RailHeader: View {
    let mode: RailDisplayMode
    let setMode: (RailDisplayMode) -> Void
    let collapse: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text("SWITCHSTATION")
                .font(RailTokens.font(RailTokens.fsCaption, .bold))
                .tracking(0.8)
                .foregroundStyle(RailTokens.textTertiary)
            Spacer(minLength: 0)
            ModeSwitch(mode: mode, fontSize: RailTokens.fsMeta, padding: EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8),
                       select: setMode)
            Button(action: collapse) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(RailTokens.textSecondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HoverFillStyle())
            .help("Collapse")
            .accessibilityLabel("Collapse Rail")
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 8, trailing: 8))
        // MOVE-02 (ADR-011): the header is the grab area for moving the Rail (`RailPanel.dragZone`).
        .contentShape(Rectangle())
        .onHover { inside in inside ? NSCursor.openHand.push() : NSCursor.pop() }
    }
}

/// `component.section-header` (`cGpu2`).
struct SectionHeader: View {
    let state: SessionState
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(RailTokens.stateColor(state)).frame(width: 6, height: 6)
            Text(RailPresentation.sectionTitle(state))
                .font(RailTokens.font(RailTokens.fsCaption, .semibold))
                .tracking(0.6)
                .foregroundStyle(RailTokens.textSecondary)
            Spacer(minLength: 0)
            Text(RailPresentation.countText(count))
                .font(RailTokens.font(RailTokens.fsMeta, .semibold))
                .foregroundStyle(RailTokens.textSecondary)
                .monospacedDigit()
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 4, trailing: 12))
    }
}

/// HUD-08 (`JDlmH`).
struct EmptyRailState: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 15))
                .foregroundStyle(RailTokens.textTertiary)
                .frame(width: 18, height: 18)
            Text("No active agent sessions.")
                .font(RailTokens.font(RailTokens.fsBody, .semibold))
                .foregroundStyle(RailTokens.textPrimary)
            Text("Start Claude Code or Codex after installing integrations.")
                .font(RailTokens.font(RailTokens.fsMeta))
                .foregroundStyle(RailTokens.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(EdgeInsets(top: 28, leading: 24, bottom: 32, trailing: 24))
    }
}

/// U02 §4upd (ADR-085, `P486ld` right): Rail below Workspace's minimum version. `notice-info` fill and border.
private struct RailUpdateBanner: View {
    let banner: RailUpdateState.Banner
    let install: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(RailTokens.stateWorking)
                .frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(RailTokens.font(12, .semibold))
                    .foregroundStyle(RailTokens.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(banner.detail)
                    .font(RailTokens.font(RailTokens.fsMeta))
                    .foregroundStyle(RailTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if banner.canInstall {
                    Button(action: install) {
                        Text("Update Rail…")
                            .font(RailTokens.font(RailTokens.fsMeta, .semibold))
                            .foregroundStyle(RailTokens.stateWorking)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
        .background(RoundedRectangle(cornerRadius: RailTokens.radiusRow).fill(RailTokens.noticeInfoBg))
        .overlay(RoundedRectangle(cornerRadius: RailTokens.radiusRow).strokeBorder(RailTokens.noticeInfoBorder, lineWidth: 1))
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 6, trailing: 8))
    }
}

/// WIN-06 banner (`e4qze` › "AX Banner"). Disappears as soon as trust is granted (U02 R4).
private struct AccessibilityBanner: View {
    let open: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(RailTokens.stateWarning)
                .frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text("Window access unavailable")
                    .font(RailTokens.font(12, .semibold))
                    .foregroundStyle(RailTokens.textPrimary)
                // U02 §4rel (Batch 12b): an entry left by an older build stays on in System Settings but no
                // longer counts for a build with a new signature.
                Text("Rows open the app only. Grant Accessibility to return to the exact window.\nAlready on but this stays? In the list, select \(RailBranding.appName) and click the − button below the list to remove it. Then click Open Accessibility Settings… here and turn Rail on again.")
                    .font(RailTokens.font(RailTokens.fsMeta))
                    .foregroundStyle(RailTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: open) {
                    Text("Open Accessibility Settings…")
                        .font(RailTokens.font(RailTokens.fsMeta, .semibold))
                        .foregroundStyle(RailTokens.stateWorking)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
        .background(RoundedRectangle(cornerRadius: RailTokens.radiusRow).fill(RailTokens.warningBannerFill))
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 6, trailing: 8))
    }
}

/// Small icon button: `$surface-hover` on hover, `$surface-border` when pressed.
struct HoverFillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverFillBody(configuration: configuration)
    }

    private struct HoverFillBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 5).fill(
                    configuration.isPressed ? RailTokens.surfaceBorder : hovered ? RailTokens.surfaceHover : .clear))
                .onHover { hovered = $0 }
        }
    }
}

/// Segmented State | Project control (`Mode Switch` `d0jYp`; Settings `Segmented` `sb1Rw`).
struct ModeSwitch: View {
    let mode: RailDisplayMode
    var fontSize: CGFloat = RailTokens.fsMeta
    var padding = EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8)
    let select: (RailDisplayMode) -> Void

    var body: some View {
        HStack(spacing: 2) {
            segment(.state, "State")
            segment(.project, "Project")
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 6).fill(RailTokens.surfaceHover))
    }

    private func segment(_ value: RailDisplayMode, _ title: String) -> some View {
        let selected = mode == value
        return Button { select(value) } label: {
            Text(title)
                .font(RailTokens.font(fontSize, selected ? .semibold : .medium))
                .foregroundStyle(selected ? RailTokens.textPrimary : RailTokens.textSecondary)
                .padding(padding)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(selected ? RailTokens.surfaceRaised : .clear)
                        .shadow(color: selected ? .black.opacity(0.1) : .clear, radius: 0.5, y: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
