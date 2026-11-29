import AppKit
import SwiftUI
import SwitchStationKit
import SwitchStationKitUI

/// U28 Rail illustrations (R1..R7): simple shapes approximating the approved frames. Sample data only (api-server,
/// website, SD / TW / AP); nothing here reads the user's projects or sessions.

// MARK: shared pieces

enum WelcomeSample {
    static let sd = ProjectIconSource.monogram(letters: "SD", colorIndex: 1)
    static let tw = ProjectIconSource.monogram(letters: "TW", colorIndex: 3)
    static let ap = ProjectIconSource.monogram(letters: "AP", colorIndex: 5)
    static let dock = [sd, tw, ap]
    static let mono = Font.system(size: 12, design: .monospaced)
}

/// A project tile with an optional state dot (top right) and session count (bottom right).
struct WelcomeTile: View {
    let source: ProjectIconSource
    var size: CGFloat = 22
    var dot: Color?
    var count: Int?
    var dimmed = false

    var body: some View {
        ProjectIconTile(source: source, size: size)
            .saturation(dimmed ? 0 : 1)
            .opacity(dimmed ? 0.35 : 1)
            .overlay(alignment: .topTrailing) {
                if let dot {
                    Circle().fill(dot).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(KitTokens.surfaceRaised, lineWidth: 1.5))
                        .offset(x: 3, y: -3)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let count {
                    Text("\(count)").font(.system(size: 8, weight: .semibold)).foregroundStyle(KitTokens.textPrimary)
                        .frame(width: 12, height: 12)
                        .background(Circle().fill(KitTokens.surfaceRaised))
                        .overlay(Circle().stroke(KitTokens.surfaceBorder))
                        .offset(x: 4, y: 4)
                }
            }
    }
}

/// The project dock at the right edge of an illustration: SD / TW / AP stacked in a white strip.
struct WelcomeDock<Top: View>: View {
    var tile: CGFloat = 20
    var dimmed: Set<String> = []
    var highlighted: String?
    @ViewBuilder var top: () -> Top

    var body: some View {
        VStack(spacing: 8) {
            top()
            ForEach(WelcomeSample.dock.map(\.letters), id: \.self) { letters in
                let source = WelcomeSample.dock.first { $0.letters == letters }!
                WelcomeTile(source: source, size: tile, dimmed: dimmed.contains(source.letters))
                    .overlay(RoundedRectangle(cornerRadius: tile * 0.3)
                        .stroke(KitTokens.stateWorking, lineWidth: highlighted == source.letters ? 2 : 0).padding(-2))
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(KitTokens.surfaceRaised))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(KitTokens.surfaceBorder))
    }
}

extension WelcomeDock where Top == EmptyView {
    init(tile: CGFloat = 20, dimmed: Set<String> = [], highlighted: String? = nil) {
        self.init(tile: tile, dimmed: dimmed, highlighted: highlighted, top: { EmptyView() })
    }
}

extension ProjectIconSource {
    var letters: String {
        if case .monogram(let letters, _) = self { return letters }
        return ""
    }
}

/// A white card with a title line, used for terminals and small windows in the scenes.
struct WelcomeWindowCard<Content: View>: View {
    var dark = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) { content() }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8).fill(dark ? Color(white: 0.11) : KitTokens.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(KitTokens.surfaceBorder.opacity(dark ? 0 : 1)))
    }
}

/// Cursor that moves in and clicks, in a loop (R-WEL-3). With Reduce Motion it sits still on its target, ring shown.
struct WelcomeClickingCursor: View {
    /// Where the cursor starts, relative to its resting point.
    var from = CGSize(width: -60, height: 30)
    @State private var arrived = false
    @State private var clicking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WelcomeCursor(clicking: reduceMotion || clicking)
            .offset(reduceMotion || arrived ? .zero : from)
            .task {
                guard !reduceMotion else { return }
                while !Task.isCancelled {
                    arrived = false
                    clicking = false
                    try? await Task.sleep(for: .seconds(0.6))
                    withAnimation(.easeInOut(duration: 0.8)) { arrived = true }
                    try? await Task.sleep(for: .seconds(1.0))
                    withAnimation(.easeOut(duration: 0.25)) { clicking = true }
                    try? await Task.sleep(for: .seconds(1.8))
                }
            }
    }
}

/// A storyboard scene (R2, R3): drawn on a fixed canvas and scaled down to fit, so the same drawing works as the one
/// animated scene and as the three small still frames shown with Reduce Motion (R-WEL-3).
struct WelcomeSceneCanvas<Content: View>: View {
    static var size: CGSize { CGSize(width: 300, height: 140) }
    @ViewBuilder var content: () -> Content
    var body: some View {
        GeometryReader { geo in
            let scale = min(1, geo.size.width / Self.size.width, geo.size.height / Self.size.height)
            // Wider than the canvas: the scene stretches so the dock stays at the right edge.
            content()
                .frame(width: geo.size.width / scale, height: Self.size.height, alignment: .topTrailing)
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(WelcomePanel<EmptyView>.desktop))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(KitTokens.surfaceBorder))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private let needsInput = Color(nsColor: NSColor(name: nil) {
    $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(srgbRed: 0xF5 / 255, green: 0xB8 / 255, blue: 0x3D / 255, alpha: 1)
        : NSColor(srgbRed: 0xD9 / 255, green: 0x9A / 255, blue: 0x06 / 255, alpha: 1)
})
private let doneGrey = KitTokens.textTertiary

// MARK: R1 - terminal + rail at the edge

struct WelcomeOverviewScene: View {
    var body: some View {
        WelcomePanel(height: 210) {
            HStack(spacing: 0) {
                WelcomeWindowCard {
                    Text("api-server - zsh").font(KitTokens.font(10.5)).foregroundStyle(KitTokens.textTertiary)
                    Text("$ claude").font(WelcomeSample.mono).foregroundStyle(KitTokens.textPrimary)
                    Text("> Run the tests and fix what fails").font(WelcomeSample.mono).foregroundStyle(KitTokens.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(width: 300, height: 106)
                .padding(.leading, 24)
                Spacer(minLength: 0)
                VStack(spacing: 6) {
                    countLine(needsInput, 1)
                    countLine(KitTokens.stateNeedsFeedback, 3)
                    countLine(KitTokens.stateWorking, 3)
                    Rectangle().fill(KitTokens.surfaceBorder).frame(width: 22, height: 1).padding(.vertical, 2)
                    WelcomeTile(source: WelcomeSample.sd, size: 26, dot: needsInput, count: 2)
                    WelcomeTile(source: WelcomeSample.tw, size: 26, dot: KitTokens.stateWorking)
                }
                .padding(.vertical, 10)
                .frame(width: 44)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Rectangle().fill(KitTokens.surfaceRaised))
                .overlay(alignment: .leading) { Rectangle().fill(KitTokens.surfaceBorder).frame(width: 1) }
            }
        }
    }

    private func countLine(_ color: Color, _ n: Int) -> some View {
        VStack(spacing: 2) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("\(n)").font(KitTokens.font(12, .semibold)).foregroundStyle(KitTokens.textPrimary)
        }
    }
}

// MARK: R2 - point, click, the window opens

struct WelcomeProjectsScene: View {
    let phase: Int
    var body: some View {
        WelcomeSceneCanvas {
            ZStack(alignment: .topTrailing) {
                if phase == 2 {
                    WelcomeWindowCard(dark: true) {
                        HStack(spacing: 4) {
                            ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 6, height: 6) }
                            Text("TW · website").font(KitTokens.font(10, .semibold)).foregroundStyle(.white.opacity(0.85))
                        }
                        Text("$ codex").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.green)
                        Text("Working…").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.white.opacity(0.7))
                    }
                    .frame(width: 190, height: 106)
                    .padding(.top, 14)
                    .padding(.trailing, 50)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                WelcomeDock(highlighted: phase == 1 ? "TW" : nil)
                    .padding(.top, 14)
                    .padding(.trailing, 10)
                if phase < 2 {
                    WelcomeCursor(clicking: phase == 1)
                        .padding(.top, 50)
                        .padding(.trailing, phase == 1 ? 14 : 110)
                }
            }
        }
    }
}

// MARK: R3 - Super Focus: menu, others go quiet, recap

struct WelcomeSuperFocusScene: View {
    let phase: Int
    var body: some View {
        WelcomeSceneCanvas {
            ZStack(alignment: .topTrailing) {
                switch phase {
                case 0: menu
                case 1: quiet
                default: recap
                }
                if phase == 1 {
                    WelcomeDock(dimmed: ["SD", "AP"], highlighted: "TW") {
                        VStack(spacing: 1) {
                            Image(systemName: "scope").font(.system(size: 10, weight: .semibold))
                            Text("24:59").font(.system(size: 8, weight: .semibold).monospacedDigit())
                        }
                        .foregroundStyle(KitTokens.stateWorking)
                    }
                    .padding(.top, 10).padding(.trailing, 10)
                } else {
                    WelcomeDock().padding(.top, 14).padding(.trailing, 10)
                }
            }
        }
    }

    private var menu: some View {
        HStack(alignment: .top, spacing: -40) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Open").padding(.horizontal, 8)
                HStack(spacing: 4) {
                    Image(systemName: "scope")
                    Text("Super Focus").fontWeight(.semibold)
                    Image(systemName: "chevron.right").font(.system(size: 7))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(KitTokens.stateWorking))
                Text("Pin").padding(.horizontal, 8)
            }
            .font(KitTokens.font(11))
            .foregroundStyle(KitTokens.textPrimary)
            .padding(6)
            .frame(width: 140, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(KitTokens.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(KitTokens.surfaceBorder))
            VStack(alignment: .leading, spacing: 5) {
                Text("15 minutes")
                Text("25 minutes").fontWeight(.semibold)
                Text("45 minutes")
            }
            .font(KitTokens.font(10.5))
            .foregroundStyle(KitTokens.textPrimary)
            .padding(8)
            .frame(width: 100, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(KitTokens.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(KitTokens.surfaceBorder))
            .overlay(alignment: .trailing) { WelcomeCursor().offset(x: -4, y: 6) }
            .padding(.top, 50)
        }
        .padding(.top, 12)
        .padding(.trailing, 54)
    }

    private var quiet: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("TW in front").font(KitTokens.font(12, .semibold)).foregroundStyle(KitTokens.textPrimary)
            Text("SD, AP grey: no banner, no voice").font(KitTokens.font(11)).foregroundStyle(KitTokens.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.leading, 20)
        .padding(.trailing, 50)
    }

    private var recap: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("While you were focused").font(KitTokens.font(11.5, .semibold)).foregroundStyle(KitTokens.textPrimary)
            Text("25 min on TW").font(KitTokens.font(10)).foregroundStyle(KitTokens.textSecondary)
            recapLine(KitTokens.stateNeedsFeedback, "1 needs you")
            recapLine(doneGrey, "2 finished")
            Text("Review now").font(KitTokens.font(10, .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(KitTokens.stateWorking))
                .padding(.top, 2)
        }
        .padding(12)
        .frame(width: 190, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(KitTokens.surfaceRaised))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(KitTokens.surfaceBorder))
        .padding(.top, 14)
        .padding(.trailing, 50)
        .transition(.opacity)
    }

    private func recapLine(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(KitTokens.font(10.5)).foregroundStyle(KitTokens.textPrimary)
        }
    }
}

// MARK: R4 - hook → Rail

struct WelcomeConnectScene: View {
    var body: some View {
        WelcomePanel(height: 150) {
            HStack(spacing: 14) {
                WelcomeWindowCard(dark: true) {
                    Text("~/api-server").font(WelcomeSample.mono).foregroundStyle(.white.opacity(0.7))
                    Text("$ claude").font(WelcomeSample.mono).foregroundStyle(.green)
                    Text("hook → Rail").font(WelcomeSample.mono).foregroundStyle(.white.opacity(0.7))
                }
                .frame(width: 190, height: 90)
                Image(systemName: "arrow.right").font(.system(size: 16, weight: .light)).foregroundStyle(KitTokens.textSecondary)
                HStack(spacing: 10) {
                    Circle().fill(KitTokens.stateWorking).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("api-server").font(KitTokens.font(12, .semibold)).foregroundStyle(KitTokens.textPrimary)
                        Text("Claude Code · Working").font(KitTokens.font(10.5)).foregroundStyle(KitTokens.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(width: 170)
                .background(RoundedRectangle(cornerRadius: 7).fill(KitTokens.surfaceRaised))
            }
        }
    }
}

// MARK: R5 - System Settings › Accessibility list

struct WelcomeAccessibilityScene: View {
    let allowed: Bool
    var body: some View {
        WelcomePanel(height: 160) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Privacy & Security › Accessibility").font(KitTokens.font(10.5)).foregroundStyle(KitTokens.textTertiary)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                row(icon: AnyView(terminalIcon), name: "Terminal", bold: false, highlighted: false) { toggle(on: true) }
                row(icon: AnyView(appIcon), name: "SwitchStation Rail", bold: true, highlighted: true) {
                    toggle(on: true).overlay(alignment: .topLeading) {
                        if !allowed { WelcomeClickingCursor(from: CGSize(width: -80, height: 24)).offset(x: 20, y: 8) }
                    }
                }
                HStack(spacing: 3) {
                    ForEach(["+", "−"], id: \.self) { sign in
                        Text(sign).font(KitTokens.font(11, .semibold)).foregroundStyle(KitTokens.textPrimary)
                            .frame(width: 20, height: 16)
                            .background(RoundedRectangle(cornerRadius: 4).fill(KitTokens.surfaceRaised))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(KitTokens.surfaceBorder))
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .frame(width: 380)
            .background(RoundedRectangle(cornerRadius: 8).fill(KitTokens.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(KitTokens.surfaceBorder))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func row<T: View>(icon: AnyView, name: String, bold: Bool, highlighted: Bool,
                              @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 10) {
            icon.frame(width: 22, height: 22)
            Text(name).font(KitTokens.font(12, bold ? .semibold : .regular)).foregroundStyle(KitTokens.textPrimary)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(highlighted ? KitTokens.stateWorking.opacity(0.08) : .clear)
    }

    private func toggle(on: Bool) -> some View {
        Capsule().fill(on ? KitTokens.stateWorking : KitTokens.surfaceBorder).frame(width: 30, height: 17)
            .overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).frame(width: 13, height: 13).padding(2) }
    }

    private var terminalIcon: some View {
        RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.15))
            .overlay(Image(systemName: "terminal").font(.system(size: 10)).foregroundStyle(.white))
    }

    private var appIcon: some View { Image(nsImage: NSApp.applicationIconImage).resizable() }
}

// MARK: R6 - notification banner

struct WelcomeNotificationScene: View {
    var body: some View {
        WelcomePanel(height: 140) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text("SWITCHSTATION RAIL · now").font(KitTokens.font(9.5, .medium)).foregroundStyle(KitTokens.textTertiary)
                    Text("Claude Code needs you").font(KitTokens.font(12.5, .semibold)).foregroundStyle(KitTokens.textPrimary)
                    Text("api-server · Approve running tests?").font(KitTokens.font(11.5)).foregroundStyle(KitTokens.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: 270)
            .background(RoundedRectangle(cornerRadius: 12).fill(KitTokens.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(KitTokens.surfaceBorder))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
    }
}

// MARK: R7 - celebration: app icon, check badge, confetti, one line of encouragement

struct WelcomeCelebrationScene: View {
    private struct Piece {
        let x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, angle: Double, color: Color
    }

    /// Offsets from the centre, approximating the approved frame.
    private static let confetti: [Piece] = [
        Piece(x: -164, y: -52, w: 7, h: 7, angle: 0, color: KitTokens.stateWorking),
        Piece(x: -145, y: -2, w: 6, h: 6, angle: 0, color: KitTokens.monoColor(5)),
        Piece(x: -186, y: 47, w: 5, h: 5, angle: 0, color: KitTokens.monoColor(3)),
        Piece(x: -124, y: 40, w: 5, h: 10, angle: -25, color: KitTokens.stateNeedsFeedback),
        Piece(x: -150, y: 70, w: 6, h: 6, angle: 0, color: KitTokens.monoColor(2)),
        Piece(x: -40, y: -66, w: 5, h: 8, angle: -40, color: KitTokens.stateNeedsFeedback),
        Piece(x: 150, y: 66, w: 7, h: 7, angle: 0, color: needsInput),
        Piece(x: 78, y: -55, w: 5, h: 10, angle: -50, color: KitTokens.monoColor(2)),
        Piece(x: 100, y: -21, w: 4, h: 9, angle: 50, color: KitTokens.monoColor(1)),
        Piece(x: 171, y: -30, w: 5, h: 10, angle: -15, color: KitTokens.monoColor(3)),
        Piece(x: 195, y: -57, w: 6, h: 6, angle: 0, color: KitTokens.monoColor(5)),
        Piece(x: 129, y: 29, w: 8, h: 8, angle: 0, color: KitTokens.monoColor(1)),
        Piece(x: 185, y: 48, w: 4, h: 8, angle: 70, color: KitTokens.stateWorking),
        Piece(x: -205, y: -20, w: 4, h: 8, angle: 30, color: KitTokens.monoColor(4)),
    ]
    private static let sparkles: [CGPoint] = [
        CGPoint(x: -74, y: -40), CGPoint(x: 68, y: -46), CGPoint(x: 91, y: 9), CGPoint(x: -91, y: 23),
    ]
    private static let checkGreen = Color(nsColor: NSColor(srgbRed: 0x1F / 255, green: 0x9D / 255, blue: 0x55 / 255, alpha: 1))

    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = landed || reduceMotion
        ZStack {
            ForEach(Self.confetti.indices, id: \.self) { i in
                let piece = Self.confetti[i]
                RoundedRectangle(cornerRadius: 1.5).fill(piece.color)
                    .frame(width: piece.w, height: piece.h)
                    .rotationEffect(.degrees(piece.angle + (shown ? 0 : 90)))
                    .offset(x: piece.x * (shown ? 1 : 0.6), y: piece.y + (shown ? 0 : -40))
                    .opacity(shown ? 1 : 0)
            }
            ForEach(Self.sparkles.indices, id: \.self) { i in
                Image(systemName: "sparkle").font(.system(size: 11, weight: .medium)).foregroundStyle(needsInput)
                    .offset(x: Self.sparkles[i].x, y: Self.sparkles[i].y)
                    .opacity(shown ? 1 : 0)
            }
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(KitTokens.stateWorking.opacity(0.09)).frame(width: 112, height: 112)
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                        .overlay(alignment: .bottomTrailing) {
                            Circle().fill(Self.checkGreen).frame(width: 30, height: 30)
                                .overlay(Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white))
                                .overlay(Circle().stroke(KitTokens.surfaceBg, lineWidth: 3))
                                .offset(x: 8, y: 6)
                        }
                }
                // Owner 2026-11-29: one line that sends the user off to build.
                Text("Many agents. One clear mind.")
                    .font(KitTokens.font(14, .bold)).foregroundStyle(KitTokens.textPrimary)
            }
            .offset(y: 4)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 176)
        .background(RoundedRectangle(cornerRadius: 10).fill(KitTokens.surfaceBg))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(KitTokens.surfaceBorder))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .onAppear {
            // Drifts in once when the step appears; no loop (R-WEL-3). Reduce Motion: still.
            guard !reduceMotion, !landed else { return }
            withAnimation(.easeOut(duration: 1.1).delay(0.15)) { landed = true }
        }
    }
}
