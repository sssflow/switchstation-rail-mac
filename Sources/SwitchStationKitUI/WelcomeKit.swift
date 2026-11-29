import AppKit
import SwiftUI

/// The Welcome window both apps show once (U28, Batch 12e, `.pen` `WR9mF`): one step at a time - step dots, a UI
/// illustration, heading, text, a detail card, and a footer with a quiet link on the left and the one blue button on
/// the right (R-WEL-1). The apps build their own steps from these pieces; this file holds only the shared chrome.

/// One button or link of a step footer.
public struct WelcomeAction {
    public var title: String
    public var perform: () -> Void
    public init(_ title: String, perform: @escaping () -> Void) {
        self.title = title
        self.perform = perform
    }
}

/// A step: dots, illustration, heading, text, optional detail, footer (R-WEL-1).
public struct WelcomeStepView<Illustration: View, Detail: View>: View {
    let step: Int
    let steps: Int
    let heading: String
    let text: String
    let illustration: Illustration
    let detail: Detail
    /// Left of the footer: a link (Skip for now / Later / Not Now) or, when `hint` is set, plain text.
    let secondary: WelcomeAction?
    let hint: String?
    /// Extra neutral buttons before the blue one (Create New Project…).
    let extra: [WelcomeAction]
    let primary: WelcomeAction

    public init(step: Int, steps: Int, heading: String, text: String, secondary: WelcomeAction? = nil, hint: String? = nil,
                extra: [WelcomeAction] = [], primary: WelcomeAction,
                @ViewBuilder illustration: () -> Illustration, @ViewBuilder detail: () -> Detail) {
        self.step = step
        self.steps = steps
        self.heading = heading
        self.text = text
        self.secondary = secondary
        self.hint = hint
        self.extra = extra
        self.primary = primary
        self.illustration = illustration()
        self.detail = detail()
    }

    public var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                ForEach(1...max(steps, 1), id: \.self) { i in
                    Circle().fill(i == step ? KitTokens.stateWorking : KitTokens.surfaceBorder).frame(width: 7, height: 7)
                }
            }
            .accessibilityLabel("Step \(step) of \(steps)")
            illustration
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            Text(heading)
                .font(KitTokens.font(18, .bold))
                .foregroundStyle(KitTokens.textPrimary)
                .multilineTextAlignment(.center)
            Text(text)
                .font(KitTokens.font(12.5))
                .foregroundStyle(KitTokens.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            detail
            HStack(spacing: 8) {
                if let hint {
                    Text(hint).font(KitTokens.font(11.5)).foregroundStyle(KitTokens.textSecondary)
                } else if let secondary {
                    Button(secondary.title, action: secondary.perform)
                        .buttonStyle(.plain)
                        .font(KitTokens.font(12))
                        .foregroundStyle(KitTokens.textSecondary)
                }
                Spacer(minLength: 8)
                ForEach(Array(extra.enumerated()), id: \.offset) { _, action in
                    Button(action.title, action: action.perform).controlSize(.large)
                }
                Button(primary.title, action: primary.perform)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 8)
        }
        .padding(EdgeInsets(top: 22, leading: 32, bottom: 20, trailing: 32))
        .frame(width: 520)
        .background(KitTokens.surfaceRaised)
    }
}

/// The detail card: rows of a bold label + a grey line, an optional leading view and trailing view.
public struct WelcomeCard<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(KitTokens.surfaceBg))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(KitTokens.surfaceBorder))
    }
}

public struct WelcomeRow<Leading: View, Trailing: View>: View {
    let title: String
    let meta: String?
    let leading: Leading
    let trailing: Trailing
    public init(_ title: String, meta: String? = nil, @ViewBuilder leading: () -> Leading = { EmptyView() },
                @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.meta = meta
        self.leading = leading()
        self.trailing = trailing()
    }
    public var body: some View {
        HStack(spacing: 10) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KitTokens.font(12.5, .semibold)).foregroundStyle(KitTokens.textPrimary)
                if let meta {
                    Text(meta).font(KitTokens.font(11)).foregroundStyle(KitTokens.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

/// The grey rounded panel every illustration sits in (`desktop-bg`).
public struct WelcomePanel<Content: View>: View {
    let height: CGFloat
    let content: Content
    public init(height: CGFloat, @ViewBuilder content: () -> Content) {
        self.height = height
        self.content = content()
    }
    public var body: some View {
        ZStack { content }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 10).fill(WelcomePanel<EmptyView>.desktop))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(KitTokens.surfaceBorder))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
    /// `.pen` `$desktop-bg`.
    public static var desktop: Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.16, green: 0.16, blue: 0.18, alpha: 1) : NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1) })
    }
}

/// R-WEL-3: one scene played through its phases in a loop, a caption that follows the phase and small dots under it.
/// With Reduce Motion the phases sit side by side, still, as in the `.pen` storyboard.
public struct WelcomeStoryboard<Scene: View>: View {
    let captions: [String]
    let seconds: Double
    let scene: (Int) -> Scene
    @State private var phase = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `scene(phase)` draws phase 0..<captions.count; `seconds` is one phase.
    public init(captions: [String], seconds: Double = 1.5, @ViewBuilder scene: @escaping (Int) -> Scene) {
        self.captions = captions
        self.seconds = seconds
        self.scene = scene
    }

    public var body: some View {
        if reduceMotion {
            HStack(alignment: .top, spacing: 10) {
                ForEach(captions.indices, id: \.self) { i in
                    VStack(spacing: 6) {
                        scene(i).frame(height: 132).clipShape(RoundedRectangle(cornerRadius: 8))
                        Text("\(i + 1). \(captions[i])").font(KitTokens.font(10)).foregroundStyle(KitTokens.textSecondary)
                    }
                }
            }
        } else {
            VStack(spacing: 8) {
                scene(phase)
                    .frame(height: 150)
                    .animation(.easeInOut(duration: 0.45), value: phase)
                HStack(spacing: 6) {
                    ForEach(captions.indices, id: \.self) { i in
                        Circle().fill(i == phase ? KitTokens.stateWorking : KitTokens.surfaceBorder).frame(width: 5, height: 5)
                    }
                    Text(captions[phase]).font(KitTokens.font(10.5)).foregroundStyle(KitTokens.textSecondary)
                        .id(phase).transition(.opacity)
                }
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(seconds))
                    withAnimation { phase = (phase + 1) % max(captions.count, 1) }
                }
            }
        }
    }
}

/// The cursor drawn in illustrations, with the click ring when `clicking`.
public struct WelcomeCursor: View {
    let clicking: Bool
    public init(clicking: Bool = false) { self.clicking = clicking }
    public var body: some View {
        ZStack(alignment: .topLeading) {
            Circle().stroke(KitTokens.stateWorking, lineWidth: 2).frame(width: 24, height: 24)
                .offset(x: -9, y: -9).opacity(clicking ? 1 : 0).scaleEffect(clicking ? 1 : 0.4)
            Image(systemName: "cursorarrow").font(.system(size: 15, weight: .regular))
                .foregroundStyle(.black).shadow(color: .white, radius: 0.5)
        }
    }
}

/// Hosts a Welcome flow in its own window, centred, closable (R-WEL-2 / 4). `onClose` runs however it closes.
@MainActor
public final class WelcomeWindowController: NSWindowController, NSWindowDelegate {
    private let onClose: () -> Void

    public init<Content: View>(title: String, content: Content, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let hosting = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: hosting)
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    public func present() {
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) { onClose() }
}
