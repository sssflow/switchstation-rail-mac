import Foundation
import Testing
@testable import SwitchStationCore

@Suite("Codex column fallback (ADR-020 Am. 1)")
struct ColumnProcessFallbackTests {
    private let project = UUID()
    private func ref(_ n: Int) -> TerminalRef {
        TerminalRef(projectID: project, terminalID: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(n)")!)
    }

    @Test func codexBelowAShellMarksThatShell() {
        // zsh 10 → node 11 → codex 12; zsh 20 → vim 21; daemon codex 30 under launchd.
        let processes: [ProcessTable.Entry] = [
            .init(pid: 10, parent: 5, name: "zsh"), .init(pid: 11, parent: 10, name: "node"),
            .init(pid: 12, parent: 11, name: "codex"), .init(pid: 20, parent: 5, name: "zsh"),
            .init(pid: 21, parent: 20, name: "vim"), .init(pid: 30, parent: 1, name: "codex"),
        ]
        #expect(ProcessTable.shells(running: "codex", among: [10, 20], in: processes) == [10])
        #expect(ProcessTable.shells(running: "codex", among: [], in: processes).isEmpty)
    }

    @Test func liveTableHasThisProcess() {
        let table = ProcessTable.snapshot()
        #expect(table.contains { $0.pid == getpid() && $0.parent == getppid() })
    }

    @Test func oneColumnInTheProjectBinds() {
        let running = [ColumnProcessFallback.Candidate(ref: ref(1), root: "/p/app"),
                       .init(ref: ref(2), root: "/p/other")]
        #expect(ColumnProcessFallback.resolve(cwd: "/p/app/src", previous: nil, running: running) == .bound(ref(1)))
        #expect(ColumnProcessFallback.resolve(cwd: "/p/apps", previous: nil, running: running) == .none)
        #expect(ColumnProcessFallback.resolve(cwd: nil, previous: nil, running: running) == .none)
    }

    @Test func twoColumnsAreNotGuessed() {
        let running = [ColumnProcessFallback.Candidate(ref: ref(1), root: "/p/app"), .init(ref: ref(2), root: "/p/app")]
        #expect(ColumnProcessFallback.resolve(cwd: "/p/app", previous: nil, running: running) == .ambiguous(2))
    }

    @Test func focusedColumnTakesANewSession() {
        let both = [ColumnProcessFallback.Candidate(ref: ref(1), root: "/p/app"), .init(ref: ref(2), root: "/p/app")]
        #expect(ColumnProcessFallback.resolve(cwd: "/p/app", previous: nil, running: both, focused: [ref(2)]) == .bound(ref(2)))
        // Another project's focused column says nothing about this one.
        #expect(ColumnProcessFallback.resolve(cwd: "/p/app", previous: nil, running: both, focused: [ref(3)]) == .ambiguous(2))
    }

    @Test func theOnlyFreeColumnTakesANewSession() {
        let three = [ColumnProcessFallback.Candidate(ref: ref(1), root: "/p/app"), .init(ref: ref(2), root: "/p/app"),
                     .init(ref: ref(3), root: "/p/app")]
        #expect(ColumnProcessFallback.resolve(cwd: "/p/app", previous: nil, running: three, occupied: [ref(1), ref(3)]) == .bound(ref(2)))
        #expect(ColumnProcessFallback.resolve(cwd: "/p/app", previous: nil, running: three, occupied: [ref(1)]) == .ambiguous(3))
    }

    @Test func boundColumnStaysWhileItRunsCodex() {
        let both = [ColumnProcessFallback.Candidate(ref: ref(1), root: "/p/app"), .init(ref: ref(2), root: "/p/app")]
        #expect(ColumnProcessFallback.resolve(cwd: "/p/app", previous: ref(1), running: both) == .bound(ref(1)))
        // Codex left column 1: no longer kept, and column 2 alone takes it.
        let onlyTwo = [ColumnProcessFallback.Candidate(ref: ref(2), root: "/p/app")]
        #expect(ColumnProcessFallback.resolve(cwd: "/p/app", previous: ref(1), running: onlyTwo) == .bound(ref(2)))
        #expect(ColumnProcessFallback.resolve(cwd: "/p/app", previous: ref(1), running: []) == .none)
    }

    @Test func rootContainment() {
        #expect(ColumnProcessFallback.contains(root: "/a/b", path: "/a/b"))
        #expect(ColumnProcessFallback.contains(root: "/a/b/", path: "/a/b/c"))
        #expect(!ColumnProcessFallback.contains(root: "/a/b", path: "/a/bc"))
        #expect(ColumnProcessFallback.contains(root: "/", path: "/x"))
    }
}
