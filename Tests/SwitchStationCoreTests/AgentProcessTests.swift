import Testing
import Darwin
@testable import SwitchStationCore

@Suite("Agent process (R-APP-007)")
struct AgentProcessTests {
    typealias Info = AgentProcess.Info

    @Test func agentIsTheNearestNonShellAncestorSkippingExitedPids() {
        let table: [Int32: Info] = [
            20: Info(pid: 20, name: "claude", hasTerminal: false),
            30: Info(pid: 30, name: "Python", hasTerminal: false),
        ]
        // 10 = the hook's shell, already gone.
        #expect(AgentProcess.agent(in: [10, 20, 30], info: { table[$0] })?.pid == 20)
        let withShell: [Int32: Info] = [10: Info(pid: 10, name: "sh", hasTerminal: true), 20: Info(pid: 20, name: "node", hasTerminal: true)]
        #expect(AgentProcess.agent(in: [10, 20], info: { withShell[$0] })?.name == "node")
        #expect(AgentProcess.agent(in: [], info: { table[$0] }) == nil)
    }

    @Test func headlessOnlyForClaudeWithoutHostAndTerminal() {
        let noTTY = Info(pid: 20, name: "claude", hasTerminal: false)
        let tty = Info(pid: 20, name: "claude", hasTerminal: true)
        #expect(AgentProcess.isHeadless(provider: .claude, chain: [10, 20], hostPID: nil, agent: noTTY))
        // A terminal app above it, or a tty (tmux), or an old hook without a chain: not headless.
        #expect(!AgentProcess.isHeadless(provider: .claude, chain: [10, 20, 99], hostPID: 99, agent: noTTY))
        #expect(!AgentProcess.isHeadless(provider: .claude, chain: [10, 20], hostPID: nil, agent: tty))
        #expect(!AgentProcess.isHeadless(provider: .claude, chain: [], hostPID: nil, agent: nil))
        #expect(!AgentProcess.isHeadless(provider: .codex, chain: [10, 20], hostPID: nil, agent: noTTY))
    }

    @Test func deadSessionsAreTheOnesWhoseProcessIsGoneOrReused() {
        var l = AgentLiveness()
        l.note(session: "a", agent: Info(pid: 20, name: "claude", hasTerminal: false))
        l.note(session: "b", agent: Info(pid: 21, name: "claude", hasTerminal: true))
        l.note(session: "c", agent: Info(pid: 22, name: "claude", hasTerminal: true))
        l.note(session: "d", agent: nil)
        let now: [Int32: Info] = [21: Info(pid: 21, name: "claude", hasTerminal: true),
                                  22: Info(pid: 22, name: "mdworker", hasTerminal: false)]
        #expect(l.dead(open: ["a", "b", "c", "d"], current: { now[$0] }) == ["a", "c"])
        #expect(l.dead(open: ["a", "b", "c"], current: { now[$0] }) == [])
    }

    @Test func closedSessionsAreForgotten() {
        var l = AgentLiveness()
        l.note(session: "a", agent: Info(pid: 20, name: "claude", hasTerminal: false))
        #expect(l.dead(open: [], current: { _ in nil }) == [])
        #expect(l.agents.isEmpty)
        l.note(session: "b", agent: Info(pid: 20, name: "claude", hasTerminal: false))
        l.forget("b")
        #expect(l.dead(open: ["b"], current: { _ in nil }) == [])
    }

    @Test func infoReadsThisProcess() {
        let me = AgentProcess.info(getpid())
        #expect(me?.pid == getpid())
        #expect(me?.name.isEmpty == false)
        #expect(AgentProcess.info(1) == nil)
    }
}
