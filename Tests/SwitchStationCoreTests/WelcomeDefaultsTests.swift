import Foundation
import Testing
@testable import SwitchStationCore

/// U28 R2 (Batch 12e): new installs start in Project mode; existing installs keep what they showed. R-WEL-2 flag.
@Suite("Welcome defaults")
struct WelcomeDefaultsTests {
    func freshDefaults() -> UserDefaults {
        let name = "ar-welcome-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func newInstallGetsProjectAndKeepsIt() {
        let d = freshDefaults()
        let p = AppPreferences(defaults: d)
        #expect(p.settleDisplayModeDefault() == .project)
        #expect(p.displayMode == .project)
        // Decided once: the next launch finds a stored value and changes nothing.
        let again = AppPreferences(defaults: d)
        #expect(again.settleDisplayModeDefault() == nil)
        #expect(again.displayMode == .project)
    }

    @Test func existingInstallKeepsState() {
        let d = freshDefaults()
        d.set(true, forKey: "railVisible")
        let p = AppPreferences(defaults: d)
        #expect(p.settleDisplayModeDefault() == .state)
        #expect(d.string(forKey: "displayMode") == "state")
    }

    @Test func storedChoiceIsNeverTouched() {
        let d = freshDefaults()
        let p = AppPreferences(defaults: d)
        p.displayMode = .state
        #expect(p.settleDisplayModeDefault() == nil)
        #expect(p.displayMode == .state)
        p.displayMode = .project
        d.set(false, forKey: "voiceEnabled")
        #expect(p.settleDisplayModeDefault() == nil)
        #expect(p.displayMode == .project)
    }

    @Test func pureRule() {
        #expect(AppPreferences.initialDisplayMode(stored: nil, presentKeys: []) == .project)
        // Migration markers and the Welcome flag alone do not make an install "existing".
        #expect(AppPreferences.initialDisplayMode(stored: nil,
                                                  presentKeys: ["importedLegacyDefaults", "welcomeShown"]) == .project)
        #expect(AppPreferences.initialDisplayMode(stored: nil, presentKeys: ["pinnedProjects"]) == .state)
        #expect(AppPreferences.initialDisplayMode(stored: nil, presentKeys: ["superFocusBringForward"]) == .state)
        #expect(AppPreferences.initialDisplayMode(stored: "garbage", presentKeys: []) == .project)
        #expect(AppPreferences.initialDisplayMode(stored: "state", presentKeys: []) == nil)
        #expect(AppPreferences.initialDisplayMode(stored: "project", presentKeys: ["railVisible"]) == nil)
    }

    @Test func welcomeFlag() {
        let d = freshDefaults()
        let p = AppPreferences(defaults: d)
        #expect(!p.welcomeShown)
        p.welcomeShown = true
        #expect(AppPreferences(defaults: d).welcomeShown)
    }
}
