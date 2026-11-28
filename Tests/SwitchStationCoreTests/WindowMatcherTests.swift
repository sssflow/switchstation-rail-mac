import CoreGraphics
import Foundation
import Testing
@testable import SwitchStationCore

/// WIN-05 fallback matching + WIN-03/WIN-06 binding bookkeeping.
@Suite("WindowMatcher")
struct WindowMatcherTests {
    typealias C = WindowMatcher.Candidate
    let a = CGRect(x: 0, y: 39, width: 1725, height: 1057)
    let b = CGRect(x: 75, y: 39, width: 1725, height: 1056)

    @Test func exactTitleWins() {
        let m = WindowMatcher.bestMatch(capturedTitle: "proj-b", capturedFrame: a,
                                        candidates: [C(title: "proj-a", frame: a), C(title: "proj-b", frame: b)])
        #expect(m == .title(index: 1))
    }

    @Test func duplicateTitlesBrokenByFrame() {
        let m = WindowMatcher.bestMatch(capturedTitle: "same", capturedFrame: b,
                                        candidates: [C(title: "same", frame: a), C(title: "same", frame: b)])
        #expect(m == .title(index: 1))
    }

    @Test func titleChangedFallsBackToFrame() {
        // Editor title changes when the active file changes; frame is the next best signal.
        let m = WindowMatcher.bestMatch(capturedTitle: "old.swift — proj", capturedFrame: b.offsetBy(dx: 10, dy: 0),
                                        candidates: [C(title: "x — proj-a", frame: a), C(title: "new.swift — proj", frame: b)])
        #expect(m == .frame(index: 1))
    }

    @Test func nothingCloseEnoughIsNotFound() {
        let far = CGRect(x: 900, y: 500, width: 600, height: 400)
        let m = WindowMatcher.bestMatch(capturedTitle: "gone", capturedFrame: a, candidates: [C(title: "other", frame: far)])
        #expect(m == nil)
        #expect(WindowMatcher.bestMatch(capturedTitle: "gone", capturedFrame: nil, candidates: [C(title: "x", frame: a)]) == nil)
        #expect(WindowMatcher.bestMatch(capturedTitle: "gone", capturedFrame: a, candidates: []) == nil)
    }

    @Test func emptyTitleIgnored() {
        let m = WindowMatcher.bestMatch(capturedTitle: "", capturedFrame: a, candidates: [C(title: "", frame: b.offsetBy(dx: 500, dy: 0))])
        #expect(m == nil)
    }
}

@Suite("Binding issues") @MainActor
struct BindingIssueTests {
    @Test func freshPromptBindingClearsIssue() {
        let store = SessionStore(reducer: SessionReducer(labelDeriver: Fixture.noGit))
        store.apply(Fixture.event(.promptSubmitted), binding: Fixture.binding("A"))
        store.setBindingIssue(.windowNotFound, for: Fixture.id())
        store.apply(Fixture.event(.stop))
        #expect(store.sessions[Fixture.id()]?.bindingIssue == .windowNotFound)
        store.apply(Fixture.event(.promptSubmitted), binding: Fixture.binding("A2"))
        #expect(store.sessions[Fixture.id()]?.bindingIssue == nil)
    }

    @Test func switchIssueDoesNotChangeState() {
        let store = SessionStore(reducer: SessionReducer(labelDeriver: Fixture.noGit))
        store.apply(Fixture.event(.stop))
        store.setBindingIssue(.accessibilityUnavailable, for: Fixture.id())
        #expect(store.sessions[Fixture.id()]?.state == .needsFeedback)
    }

    // MARK: blind binding (bound while AX was off)

    @Test func projectNameFindsTheEditorWindow() {
        let c = [WindowMatcher.Candidate(title: "main.swift — other — Visual Studio Code", frame: nil),
                 WindowMatcher.Candidate(title: "README.md — demo — Visual Studio Code", frame: nil)]
        #expect(WindowMatcher.byProjectName("demo", candidates: c) == 1)
        #expect(WindowMatcher.byProjectName("Demo", candidates: c) == 1)
        #expect(WindowMatcher.byProjectName("dem", candidates: c) == nil)  // whole part only
    }

    @Test func projectNameAmbiguousOrMissing() {
        let two = [WindowMatcher.Candidate(title: "demo — Code", frame: nil),
                   WindowMatcher.Candidate(title: "demo - Cursor", frame: nil)]
        #expect(WindowMatcher.byProjectName("demo", candidates: two) == nil)
        #expect(WindowMatcher.byProjectName("x", candidates: two) == nil)
        let one = [WindowMatcher.Candidate(title: "anything", frame: nil)]
        #expect(WindowMatcher.byProjectName("x", candidates: one) == 0)
        #expect(WindowMatcher.byProjectName(nil, candidates: []) == nil)
    }

    @Test func captureKeepsFocusedWindowThatNamesTheProject() {
        let c = [WindowMatcher.Candidate(title: "a.md — video-studio — Cursor", frame: nil),
                 WindowMatcher.Candidate(title: "b.md — at-content-hub--codex — Cursor", frame: nil)]
        #expect(WindowMatcher.captureIndex(focused: 0, projectName: "video-studio", candidates: c) == 0)
    }

    @Test func capturePrefersTheProjectWindowOverASiblingInFocus() {
        // A video-studio prompt arrives while the at-content-hub window of the same editor is focused.
        let c = [WindowMatcher.Candidate(title: "a.md — video-studio — Cursor", frame: nil),
                 WindowMatcher.Candidate(title: "b.md — at-content-hub--codex — Cursor", frame: nil)]
        #expect(WindowMatcher.captureIndex(focused: 1, projectName: "video-studio", candidates: c) == 0)
        #expect(WindowMatcher.captureIndex(focused: 1, projectName: "Video-Studio", candidates: c) == 0)
    }

    @Test func captureFallsBackToFocusedWhenTitlesDoNotTell() {
        let terminals = [WindowMatcher.Candidate(title: "zsh", frame: nil),
                         WindowMatcher.Candidate(title: "claude", frame: nil)]
        #expect(WindowMatcher.captureIndex(focused: 1, projectName: "demo", candidates: terminals) == 1)
        let ambiguous = [WindowMatcher.Candidate(title: "demo — Cursor", frame: nil),
                         WindowMatcher.Candidate(title: "demo - Cursor", frame: nil),
                         WindowMatcher.Candidate(title: "other — Cursor", frame: nil)]
        #expect(WindowMatcher.captureIndex(focused: 2, projectName: "demo", candidates: ambiguous) == 2)
        #expect(WindowMatcher.captureIndex(focused: 0, projectName: nil, candidates: ambiguous) == 0)
        #expect(WindowMatcher.captureIndex(focused: nil, projectName: "other", candidates: ambiguous) == 2)
    }
}
