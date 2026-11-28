import Foundation
import Testing
@testable import SwitchStationCore

/// P1-NOT-03 / P1-NOT-06 / P1-NOT-10 DoD (delivery.md II.3, ADR-010 + Am. 1).
@Suite("NotificationPolicy") @MainActor
struct NotificationPolicyTests {
    let clock = TestClock()
    let store: SessionStore
    let bannerOnly = NotificationChannels(banner: true, voice: false)
    let both = NotificationChannels(banner: true, voice: true)

    init() {
        let clock = self.clock
        store = SessionStore(reducer: SessionReducer(labelDeriver: Fixture.noGit), clock: { clock.now })
    }

    /// Applies the event and returns what it announces.
    private func announce(_ event: AgentEvent, _ channels: NotificationChannels? = nil,
                          windowActive: Bool = false) -> [Announcement] {
        NotificationPolicy.announcements(for: store.applyTransition(event), channels: channels ?? bannerOnly,
                                         windowActive: windowActive)
    }

    // MARK: P1-NOT-03 trigger (banner)

    @Test func workingToDoneNotifiesOnce() {
        #expect(announce(Fixture.event(.promptSubmitted)).isEmpty)
        let result = announce(Fixture.event(.stop))
        #expect(result == [Announcement(channel: .banner, kind: .done, sessionId: Fixture.id())])
    }

    @Test func duplicateStopNotifiesOnce() {
        store.apply(Fixture.event(.promptSubmitted))
        #expect(announce(Fixture.event(.stop)).count == 1)
        #expect(announce(Fixture.event(.stop)).isEmpty)
    }

    @Test func sessionFirstSeenViaStopNotifies() {
        #expect(announce(Fixture.event(.stop)).count == 1)
    }

    @Test func idleToDoneNotifies() {
        store.apply(Fixture.event(.sessionStart))
        #expect(announce(Fixture.event(.stop)).count == 1)
    }

    @Test func markDoneNeverNotifiesButNextStopDoes() {
        store.apply(Fixture.event(.promptSubmitted))
        store.apply(Fixture.event(.stop))
        let before = store.sessions[Fixture.id()]
        store.markDone(Fixture.id())
        let reviewed = SessionTransition(before: before, after: store.sessions[Fixture.id()], outcome: .updated)
        #expect(NotificationPolicy.kind(for: reviewed) == nil)
        #expect(announce(Fixture.event(.stop)).count == 1)
    }

    @Test func sessionStartMidTurnDoesNotNotify() {
        store.apply(Fixture.event(.promptSubmitted))
        #expect(announce(Fixture.event(.sessionStart)).isEmpty)
        #expect(store.sessions[Fixture.id()]?.state == .working)
    }

    @Test func outOfOrderEventDoesNotNotify() {
        store.apply(Fixture.event(.promptSubmitted, ms: 2_000))
        #expect(announce(Fixture.event(.stop, ms: 1_000)).isEmpty)
    }

    @Test func idleWorkingAndRemovalDoNotNotify() {
        #expect(announce(Fixture.event(.sessionStart)).isEmpty)
        #expect(announce(Fixture.event(.promptSubmitted)).isEmpty)
        #expect(announce(Fixture.event(.sessionEnd)).isEmpty)
    }

    /// ADR-009 Am. 1: the turn ended, so Done is announced even with background tasks running;
    /// a later Stop without them in the same state announces nothing more.
    @Test func stopWithBackgroundTasksNotifiesDone() {
        store.apply(Fixture.event(.promptSubmitted))
        #expect(announce(Fixture.event(.stop, bg: 1)).count == 1)
        #expect(announce(Fixture.event(.stop, bg: 0)).isEmpty)
    }

    @Test func bannerAlsoForWaiting() {
        store.apply(Fixture.event(.promptSubmitted))
        #expect(announce(Fixture.event(.inputRequested))
            == [Announcement(channel: .banner, kind: .waiting, sessionId: Fixture.id())])
        #expect(announce(Fixture.event(.inputRequested)).isEmpty)
    }

    // MARK: P1-NOT-07 active window

    @Test func activeWindowSuppressesBothChannels() {
        store.apply(Fixture.event(.promptSubmitted))
        #expect(announce(Fixture.event(.stop), both, windowActive: true).isEmpty)
    }

    // MARK: P1-NOT-10 voice

    @Test func voiceAnnouncesDoneAndWaiting() {
        store.apply(Fixture.event(.promptSubmitted))
        #expect(announce(Fixture.event(.inputRequested), both).map(\.channel) == [.banner, .voice])
        #expect(announce(Fixture.event(.toolCompleted), both).isEmpty)
        let done = announce(Fixture.event(.stop), both)
        #expect(done.map(\.channel) == [.banner, .voice])
        #expect(done.allSatisfy { $0.kind == .done })
    }

    @Test func waitingRepeatDoesNotSpeakAgain() {
        store.apply(Fixture.event(.promptSubmitted))
        #expect(announce(Fixture.event(.inputRequested), both).count == 2)
        #expect(announce(Fixture.event(.inputRequested), both).isEmpty)
    }

    @Test func sessionFirstSeenViaPermissionRequestAnnounces() {
        let voiceOnly = NotificationChannels(banner: false, voice: true)
        #expect(announce(Fixture.event(.inputRequested), voiceOnly)
            == [Announcement(channel: .voice, kind: .waiting, sessionId: Fixture.id())])
    }

    @Test func voiceOffSpeaksNothing() {
        store.apply(Fixture.event(.promptSubmitted))
        let off = NotificationChannels(banner: false, voice: false)
        #expect(announce(Fixture.event(.inputRequested), off).isEmpty)
        #expect(announce(Fixture.event(.stop), off).isEmpty)
    }

    /// ADR-010 Am. 1: each event checkbox mutes only its own event, on both channels.
    @Test func perEventSwitchesOnlyAffectTheirOwnEvent() {
        store.apply(Fixture.event(.promptSubmitted))
        let noDone = NotificationChannels(banner: true, voice: true, announceOnDone: false, announceOnWaiting: true)
        #expect(announce(Fixture.event(.inputRequested), noDone).map(\.kind) == [.waiting, .waiting])
        #expect(announce(Fixture.event(.stop), noDone).isEmpty)

        store.apply(Fixture.event(.promptSubmitted, "s2"))
        let noWaiting = NotificationChannels(banner: true, voice: true, announceOnDone: true, announceOnWaiting: false)
        #expect(announce(Fixture.event(.inputRequested, "s2"), noWaiting).isEmpty)
        #expect(announce(Fixture.event(.stop, "s2"), noWaiting).map(\.channel) == [.banner, .voice])
    }

    // MARK: SpokenText

    @Test func renderReplacesProjectPlaceholder() {
        #expect(SpokenText.render(template: "{project} is done", kind: .done, label: "rail") == "rail is done")
    }

    @Test func emptyTemplateUsesDefault() {
        #expect(SpokenText.render(template: "", kind: .done, label: "rail") == "I finished")
        #expect(SpokenText.render(template: "   \n", kind: .waiting, label: "rail") == "I need your input")
        #expect(SpokenText.render(template: "{project}", kind: .done, label: "") == "I finished")
    }

    @Test func renderCollapsesWhitespaceAndCutsAt80() {
        #expect(SpokenText.render(template: "  hello \n  {project}  ", kind: .done, label: "x") == "hello x")
        let long = String(repeating: "a", count: 120)
        #expect(SpokenText.render(template: long, kind: .done, label: "").count == 80)
        #expect(SpokenText.clamp(long).count == 80)
        #expect(SpokenText.clamp("short") == "short")
    }

    // MARK: preferences

    @Test func notificationPreferencesDefaultsAndPersistence() throws {
        let suite = "NotificationPolicyTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.bannerNotificationsEnabled)
        #expect(!prefs.voiceEnabled)
        #expect(prefs.announceOnDone && prefs.announceOnWaiting)
        #expect(prefs.doneSpokenText.isEmpty && prefs.waitingSpokenText.isEmpty)

        let settings = NotificationSettings(preferences: prefs)
        settings.voiceEnabled = true
        settings.bannerNotificationsEnabled = false
        settings.doneSpokenText = "{project} done"
        let reloaded = NotificationSettings(preferences: AppPreferences(defaults: defaults))
        #expect(reloaded.voiceEnabled && !reloaded.bannerNotificationsEnabled)
        #expect(reloaded.spokenText(.done, label: "rail") == "rail done")
        #expect(reloaded.spokenText(.waiting, label: "rail") == "I need your input")
    }
}
