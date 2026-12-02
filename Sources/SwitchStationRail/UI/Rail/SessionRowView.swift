import SwitchStationCore
import SwitchStationKit
import SwiftUI

/// U03 · Session Row (HUD-05/06/07, POL-03). `component.session-row` (`SDfLE`).
struct SessionRowView: View {
    let session: AgentSession
    let accessibilityTrusted: Bool
    let actions: RailActions
    /// Project mode (U07 R2, U08 R3): "Agent · Host App" over the captured window title.
    var title: String? = nil
    var subtitle: String? = nil
    /// Drag handle (POL-03); `nil` in the project popover (U07 R6), which cannot reorder.
    var reorder: RowReorder? = nil

    @State private var hovered = false
    @State private var pressed = false
    @Environment(\.activeFocus) private var focus
    @Environment(\.missionBadges) private var missions

    private var isActive: Bool { focus.sessionIDs.contains(session.id) }

    var body: some View {
        ZStack {
            // Whole-row hit target (R5); the drag handle sits above it and only drags.
            Button { actions.switchTo(session.id) } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(PressTrackingStyle(pressed: $pressed))

            HStack(alignment: .top, spacing: 9) {
                if let reorder {
                    // POL-06: only while the row is hovered (or being dragged); keeps its slot.
                    DragHandle(sessionID: session.id, reorder: reorder)
                        .opacity(hovered || reorder.isDragging ? 1 : 0)
                }
                rowBody.allowsHitTesting(false)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
        }
        .background(
            RoundedRectangle(cornerRadius: RailTokens.radiusRow)
                .fill(pressed ? RailTokens.surfaceBorder : hovered ? RailTokens.surfaceHover
                      : isActive ? RailTokens.surfaceRaised : .clear)
        )
        .overlay(alignment: .leading) { if isActive { ActiveMarker().offset(x: -2) } }
        .onHover { hovered = $0 }
        .contextMenu {
            Button(RailPresentation.markReviewedTitle) { actions.markDone(session.id) }
                .disabled(!RailPresentation.canMarkReviewed(session))
            Button(RailPresentation.canMarkNotWorking(session) ? RailPresentation.notWorkingTitle : RailPresentation.stillWorkingTitle) { actions.markStillWorking(session.id) }
                .disabled(!RailPresentation.canMarkStillWorking(session) && !RailPresentation.canMarkNotWorking(session))
            Button("Remove Session") { actions.remove(session.id) }
        }
    }

    private var rowBody: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title ?? session.label)
                .font(RailTokens.font(RailTokens.fsBody, .semibold))
                .foregroundStyle(RailTokens.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Text(subtitle ?? RailPresentation.metaLine(session))
                .font(RailTokens.font(RailTokens.fsMeta))
                .foregroundStyle(RailTokens.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            stateLine.padding(.top, 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var stateLine: some View {
        let issue = RailPresentation.rowIssue(session, accessibilityTrusted: accessibilityTrusted)
        // U02 R-MSN-14: the Coordinator's row names its Mission and what it needs (id + verb only).
        let mission = issue == nil ? missions[session.id] : nil
        HStack(spacing: 5) {
            RowStateDot(session: session, issue: issue, needsOwner: mission?.needsOwner == true)
            Text(issue.map(RailPresentation.issueText) ?? mission?.text ?? RailPresentation.stateText(session))
                .font(RailTokens.font(RailTokens.fsMeta))
                .foregroundStyle(issue == nil ? RailTokens.textSecondary : RailTokens.stateWarning)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

/// Line-3 dot (U03 R14/R15): pulses for WORKING and for DONE with background tasks; the latter
/// turns into a hollow ring when the pulse is off, so it still reads apart from a plain Done.
private struct RowStateDot: View {
    let session: AgentSession
    let issue: BindingIssue?
    var needsOwner = false
    @Environment(\.workingPulseEnabled) private var pulseEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = issue != nil ? RailTokens.stateWarning : needsOwner ? RailTokens.stateColor(.needsInput) : RailTokens.stateColor(session.state)
        let background = issue == nil && RailPresentation.isDoneWithBackground(session)
        Group {
            if background && (!pulseEnabled || reduceMotion) {
                Circle().strokeBorder(color, lineWidth: 1.5)
            } else {
                Circle().fill(color)
            }
        }
        .frame(width: 6, height: 6)
        .workingPulse(active: issue == nil && RailPresentation.dotPulses(session))
    }
}

/// Drag callbacks from `ReorderableSessionRows`; positions are in its named coordinate space.
struct RowReorder {
    let space: String
    let isDragging: Bool
    let changed: (String, CGFloat) -> Void
    let ended: () -> Void
}

/// `component.drag-handle` (`qeAJo`): 2 × 3 dots; drag to reorder within the group (U03 R9).
private struct DragHandle: View {
    let sessionID: String
    let reorder: RowReorder
    @State private var hovered = false

    var body: some View {
        VStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2.5) {
                    Circle().frame(width: 2.5, height: 2.5)
                    Circle().frame(width: 2.5, height: 2.5)
                }
            }
        }
        .foregroundStyle(hovered ? RailTokens.textSecondary : RailTokens.textTertiary)
        .frame(width: 12, height: 16)
        .contentShape(Rectangle())
        .onHover { inside in
            hovered = inside
            inside ? NSCursor.openHand.push() : NSCursor.pop()
        }
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named(reorder.space))
                .onChanged { reorder.changed(sessionID, $0.location.y) }
                .onEnded { _ in reorder.ended() }
        )
        .accessibilityLabel("Reorder")
    }
}

/// Plain button that reports its pressed state so the whole row can show `$surface-border`.
private struct PressTrackingStyle: ButtonStyle {
    @Binding var pressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, isPressed in pressed = isPressed }
    }
}
