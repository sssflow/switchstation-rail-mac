import SwitchStationCore
import SwiftUI

/// Rows of one group (a state section, or one project in U08) that can be reordered by dragging
/// their handle (POL-03). The drop is a slot between rows, shown as a 2 pt `$state-working` line
/// like the dock (U06 R4); the order itself lives in `SessionStore` (`manualRank`).
struct ReorderableSessionRows: View {
    let sessions: [AgentSession]
    let accessibilityTrusted: Bool
    let actions: RailActions
    /// Project mode rows: "Agent · Host App" over the window title (U08 R3).
    var projectTitles = false

    @State private var frames: [String: CGRect] = [:]
    @State private var drag: (id: String, slot: Int)?
    @Environment(\.superFocusMute) private var superFocus

    private static let space = "sessionRows"
    private var ids: [String] { sessions.map(\.id) }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(sessions) { session in
                SessionRowView(session: session, accessibilityTrusted: accessibilityTrusted, actions: actions,
                               title: projectTitles ? RailPresentation.projectRowTitle(session) : nil,
                               subtitle: projectTitles ? RailPresentation.projectRowSubtitle(session) : nil,
                               reorder: reorder(for: session.id))
                    .opacity(drag?.id == session.id ? 0.5 : 1)
                    // ADR-080 SF-3: rows of other projects stay live, grey and faded.
                    .superFocusMuted(superFocus.mutedSessionIDs.contains(session.id), opacity: 0.32)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: RowFramesKey.self,
                                               value: [session.id: proxy.frame(in: .named(Self.space))])
                    })
            }
        }
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(RowFramesKey.self) { value in
            MainActor.assumeIsolated { frames = value }
        }
        .overlay(alignment: .topLeading) { dropIndicator }
    }

    private func reorder(for id: String) -> RowReorder {
        RowReorder(space: Self.space, isDragging: drag?.id == id,
                   changed: { id, y in drag = (id, slot(forY: y)) },
                   ended: {
                       if let drag { actions.move(drag.id, drag.slot, ids) }
                       drag = nil
                   })
    }

    /// Slot 0…count: number of rows whose middle is above the pointer.
    private func slot(forY y: CGFloat) -> Int {
        ids.filter { (frames[$0]?.midY ?? .infinity) < y }.count
    }

    @ViewBuilder private var dropIndicator: some View {
        if let drag, let from = ids.firstIndex(of: drag.id), drag.slot != from, drag.slot != from + 1 {
            let y = drag.slot < ids.count ? frames[ids[drag.slot]]?.minY : frames[ids[ids.count - 1]]?.maxY
            if let y {
                Capsule()
                    .fill(RailTokens.stateWorking)
                    .frame(height: 2)
                    .padding(.horizontal, 6)
                    .offset(y: y - 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct RowFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// `component.state-legend` (`mKXe2`): what the three colours mean, at the bottom of the expanded
/// Rail in both modes (U02 R10, POL-02). The legend itself is static; the Quick Toggles on its right
/// (P1-NOT-11, U02 R12) are the only controls. Height stays 24 pt.
struct StateLegendBar: View {

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                ForEach(RailPresentation.legendStates, id: \.self) { state in
                    HStack(spacing: 4) {
                        Circle().fill(RailTokens.stateColor(state)).frame(width: 6, height: 6)
                        Text(RailPresentation.stateText(state))
                            .font(RailTokens.font(RailTokens.fsCaption))
                            .foregroundStyle(RailTokens.textTertiary)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            RailQuickToggles()
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: RailTokens.legendHeight)
        .overlay(alignment: .top) { Rectangle().fill(RailTokens.surfaceBorder).frame(height: 1) }
    }
}
