import SwiftUI
import SwitchStationCore
import SwitchStationKitUI

/// The seven Rail steps (U28 §4, `.pen` row `Gdtrz`: R1 `V5ekl` … R7 `XpIxZ`). Copy as in the approved frames.
struct RailWelcomeView: View {
    @ObservedObject var model: RailWelcomeModel

    var body: some View {
        Group {
            switch model.step {
            case 1: overview
            case 2: projects
            case 3: superFocus
            case 4: connect
            case 5: accessibility
            case 6: notifications
            default: done
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var steps: Int { RailWelcomeModel.steps }

    // MARK: R1

    private var overview: some View {
        WelcomeStepView(step: 1, steps: steps, heading: "Every project, every agent, at a glance",
                        text: "Rail sits at the edge of your screen and shows each AI coding session, grouped by project, so you see which ones are working, waiting for you, or done.",
                        primary: WelcomeAction("Get Started", perform: model.next)) {
            WelcomeOverviewScene()
        } detail: {
            WelcomeCard {
                stateRow(KitTokens.stateNeedsFeedback, "Needs you", "Waiting for your answer or approval")
                stateRow(KitTokens.stateWorking, "Working", "The agent is busy")
                stateRow(KitTokens.textTertiary, "Done", "Finished; click to review")
            }
        }
    }

    private func stateRow(_ color: Color, _ title: String, _ meta: String) -> some View {
        WelcomeRow(title, meta: meta) { Circle().fill(color).frame(width: 8, height: 8) }
    }

    // MARK: R2

    private var projects: some View {
        WelcomeStepView(step: 2, steps: steps, heading: "Your projects, side by side",
                        text: "Rail groups every agent session by the project it runs in. The dot shows the most urgent state, the number how many sessions the project has. New projects appear by themselves as soon as an agent starts in them.",
                        hint: "Prefer a list by state? Switch to State any time.",
                        primary: WelcomeAction("Continue", perform: model.next)) {
            WelcomeStoryboard(captions: ["Point at a project", "Click", "Its window opens"]) { phase in
                WelcomeProjectsScene(phase: phase)
            }
        } detail: {
            WelcomeCard {
                WelcomeRow("Click a project", meta: "Open it where you work: Workspace, Cursor, VS Code or Finder")
                WelcomeRow("Pin a project", meta: "Keep it on the rail in your order, even when nothing runs")
                WelcomeRow("Drag a project", meta: "Put the ones you use most at the top")
            }
        }
    }

    // MARK: R3

    private var superFocus: some View {
        WelcomeStepView(step: 3, steps: steps, heading: "Super Focus: one project, no noise",
                        text: "Pick a project and a time. The other projects go grey and quiet: no banners, no voice, while their dots keep updating. When time is up, Rail tells you what happened meanwhile.",
                        hint: "Free, in every build of Rail.",
                        primary: WelcomeAction("Continue", perform: model.next)) {
            WelcomeStoryboard(captions: ["Right-click › Super Focus", "Others go quiet", "Recap when time is up"],
                              seconds: 1.7) { phase in
                WelcomeSuperFocusScene(phase: phase)
            }
        } detail: {
            WelcomeCard {
                WelcomeRow("Start", meta: "Right-click a project › Super Focus › 15, 25, 45 or 60 minutes")
                WelcomeRow("Leave early", meta: "The red stop button on the rail, or click a grey project")
                WelcomeRow("After", meta: "A recap: what needs you, what finished, what still runs")
            }
        }
    }

    // MARK: R4

    private var connect: some View {
        WelcomeStepView(step: 4, steps: steps, heading: "Connect your agents",
                        text: "Rail adds one small hook to each agent's settings, so it hears when a session starts, waits or finishes. Your settings are backed up first, and you can remove the hook any time in Integrations. Nothing leaves your Mac.",
                        secondary: WelcomeAction("Skip for now", perform: model.next),
                        primary: WelcomeAction("Continue", perform: model.next)) {
            WelcomeConnectScene()
        } detail: {
            WelcomeCard {
                ForEach(model.providers, id: \.self) { provider in
                    WelcomeRow(provider.integrationName, meta: model.meta(provider)) {
                        EmptyView()
                    } trailing: {
                        agentControl(provider)
                    }
                }
            }
        }
    }

    @ViewBuilder private func agentControl(_ provider: ProviderID) -> some View {
        switch model.agents[provider] ?? .notFound {
        case .notFound:
            EmptyView()
        case .available:
            Button("Connect") { model.connect(provider) }.controlSize(.large)
        case .failed:
            Button("Try Again") { model.connect(provider) }.controlSize(.large)
        case .connected:
            ConnectedChip(title: "Connected")
        }
    }

    // MARK: R5

    private var accessibility: some View {
        let allowed = model.accessibilityAllowed
        return WelcomeStepView(step: 5, steps: steps, heading: "Jump back to the right window",
                               text: "Click a session and Rail brings its exact terminal or editor window to the front. To move between windows, macOS asks you to allow Rail in Accessibility. Rail only uses it to find and raise windows.",
                               secondary: allowed ? nil : WelcomeAction("Later", perform: model.next),
                               primary: allowed ? WelcomeAction("Continue", perform: model.next)
                                                : WelcomeAction("Open System Settings", perform: model.openAccessibilitySettings)) {
            WelcomeAccessibilityScene(allowed: allowed)
        } detail: {
            VStack(spacing: 10) {
                if allowed { ConnectedChip(title: "Allowed") }
                WelcomeCard {
                    WelcomeRow("1. Click Open System Settings", meta: "Privacy & Security › Accessibility opens")
                    WelcomeRow("2. Switch on \(RailBranding.appName)", meta: "macOS may ask for your password")
                    WelcomeRow("3. Come back here", meta: "Rail notices by itself")
                }
            }
        }
    }

    // MARK: R6

    private var notifications: some View {
        let authorized = model.notificationStatus == .authorized
        return WelcomeStepView(step: 6, steps: steps, heading: "Get a banner when an agent needs you",
                               text: "When a session waits for your answer or finishes, Rail can show a banner, even when the rail is hidden. macOS asks once; you can change it later in Rail Settings.",
                               secondary: authorized ? nil : WelcomeAction("Not Now", perform: model.notificationsNotNow),
                               primary: authorized ? WelcomeAction("Continue", perform: model.next)
                                                   : WelcomeAction("Allow Notifications", perform: model.allowNotifications)) {
            WelcomeNotificationScene()
        } detail: {
            if authorized { ConnectedChip(title: "Allowed") }
        }
    }

    // MARK: R7

    private var done: some View {
        WelcomeStepView(step: 7, steps: steps, heading: "You're set. Go build something great.",
                        text: "Start a Claude Code or Codex session in any terminal. It appears on the rail within a second.",
                        primary: WelcomeAction("Start Using Rail") { model.finish() }) {
            WelcomeCelebrationScene()
        } detail: {
            WelcomeCard {
                WelcomeRow("Click a row", meta: "Go back to that session's window")
                WelcomeRow("Menu bar icon", meta: "Settings, Integrations, hide or show the rail")
            }
        }
    }
}

/// Green "Connected ✓" / "Allowed ✓" chip (R4, R5).
private struct ConnectedChip: View {
    let title: String
    private let green = Color(nsColor: NSColor(srgbRed: 0x30 / 255, green: 0xA4 / 255, blue: 0x6C / 255, alpha: 1))
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle").font(.system(size: 12, weight: .semibold))
            Text(title).font(KitTokens.font(12.5, .semibold))
        }
        .foregroundStyle(green)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(green.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(green.opacity(0.35)))
    }
}
