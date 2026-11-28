import AppKit
import SwitchStationCore
import SwiftUI

/// U17 · FIT-04 toast (`component.fit-toast` `tn7uH`): left of the Rail, centred on it, gone after ~2.5 s.
/// Click-through and never key, so it cannot take focus (U17 R5).
@MainActor
final class FitToastController {
    private static let visibleFor: TimeInterval = 2.5
    private let panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        return panel
    }()
    private var hideWork: DispatchWorkItem?

    /// - Parameter railFrame: the Rail panel's frame (screen coordinates).
    func show(_ toast: FitToastView, besideRail railFrame: CGRect) {
        let host = NSHostingView(rootView: toast)
        let size = host.fittingSize
        host.frame = CGRect(origin: .zero, size: size)
        panel.contentView = host
        let origin = CGPoint(x: railFrame.minX - WindowFitter.toastGap - size.width,
                             y: (railFrame.midY - size.height / 2).rounded())
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { [panel] in $0.duration = 0.15; panel.animator().alphaValue = 1 }

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.hide() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleFor, execute: work)
    }

    private func hide() {
        let panel = panel
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 0 } completionHandler: {
            MainActor.assumeIsolated { if panel.alphaValue < 0.01 { panel.orderOut(nil) } }
        }
    }
}

/// `component.fit-toast`: icon · title · optional "· N skipped" (U17 R6, R6a).
struct FitToastView: View {
    enum Icon {
        case fitted, clear, warning
        var symbol: String {
            switch self {
            case .fitted: "rectangle.righthalf.inset.filled.arrow.right"
            case .clear: "checkmark"
            case .warning: "exclamationmark.circle"
            }
        }
        var color: Color {
            switch self {
            case .fitted: RailTokens.stateWorking
            case .clear: RailTokens.textSecondary
            case .warning: RailTokens.stateWarning
            }
        }
    }

    let icon: Icon
    let title: String
    var detail: String?

    /// Fit All Windows (R6).
    init(_ result: FitResult) {
        icon = result.isAllClear ? .clear : .fitted
        title = result.title
        detail = result.detail
    }

    /// Fit Front Window (R6a).
    init(_ result: FrontFitResult) {
        switch result {
        case .fitted: icon = .fitted
        case .alreadyClear: icon = .clear
        case .couldNotFit: icon = .warning
        }
        title = result.title
    }

    var body: some View {
        HStack(spacing: RailTokens.sp2) {
            Image(systemName: icon.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(icon.color)
                .frame(width: 14, height: 14)
            Text(title)
                .font(RailTokens.font(RailTokens.fsBody, .medium))
                .foregroundStyle(RailTokens.textPrimary)
            if let detail {
                Text(detail)
                    .font(RailTokens.font(RailTokens.fsBody))
                    .foregroundStyle(RailTokens.textSecondary)
            }
        }
        .fixedSize()
        .padding(.vertical, RailTokens.sp2)
        .padding(.horizontal, RailTokens.sp3)
        .background(RailTokens.surfaceRaised, in: RoundedRectangle(cornerRadius: RailTokens.radiusRail))
        .overlay(RoundedRectangle(cornerRadius: RailTokens.radiusRail).strokeBorder(RailTokens.surfaceBorder, lineWidth: 1))
    }
}
