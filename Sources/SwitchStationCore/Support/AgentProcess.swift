import Darwin

/// The agent process behind a session (R-APP-007). A headless `claude -p` killed mid-run never sends
/// SessionEnd, and with no terminal app above it the Rail used to bind it to whatever app was in front.
/// Only pids, `p_comm` names and whether a controlling terminal exists are read; no arguments.
public enum AgentProcess {
    public struct Info: Equatable, Sendable {
        public let pid: Int32
        public let name: String
        public let hasTerminal: Bool

        public init(pid: Int32, name: String, hasTerminal: Bool) {
            self.pid = pid
            self.name = name
            self.hasTerminal = hasTerminal
        }
    }

    /// Hooks run through a shell; the agent is the nearest ancestor that is not one.
    public static let shellNames: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "env"]

    /// The agent in the hook's ancestry (nearest first). The hook and its shell have usually exited by the
    /// time the Rail reads the packet, so missing pids are skipped. nil when nothing is found.
    public static func agent(in chain: [Int32], info: (Int32) -> Info?) -> Info? {
        for pid in chain.prefix(4) {
            guard let entry = info(pid) else { continue }
            if !shellNames.contains(entry.name) { return entry }
        }
        return nil
    }

    /// A session with a process chain but no terminal app above it and no controlling terminal
    /// (`claude -p` from a script): there is no window to bind, so the front app must not be guessed.
    /// Providers whose hooks run under a shared daemon (Codex) are left out: that daemon has no terminal either
    /// (ADR-079).
    public static func isHeadless(provider: ProviderID, chain: [Int32], hostPID: Int32?, agent: Info?) -> Bool {
        guard !provider.capabilities.hooksShareDaemon, !chain.isEmpty, hostPID == nil, let agent else { return false }
        return !agent.hasTerminal
    }

    /// `KERN_PROC_PID`: name and controlling terminal of one process; nil when it no longer exists.
    public static func info(_ pid: Int32) -> Info? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard pid > 1, sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0,
              info.kp_proc.p_pid == pid else { return nil }
        var comm = info.kp_proc.p_comm
        let name = withUnsafeBytes(of: &comm) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
        return Info(pid: pid, name: name, hasTerminal: info.kp_eproc.e_tdev != -1)
    }
}

/// Sessions whose agent process is gone (R-APP-007). Keyed by session id; a pid reused by another
/// program counts as gone (the name differs).
public struct AgentLiveness: Equatable, Sendable {
    public private(set) var agents: [String: AgentProcess.Info] = [:]

    public init() {}

    public mutating func note(session: String, agent: AgentProcess.Info?) {
        guard let agent else { return }
        agents[session] = agent
    }

    public mutating func forget(_ session: String) {
        agents[session] = nil
    }

    /// Drops sessions no longer in `open`, then returns (and forgets) those whose process is gone.
    public mutating func dead(open: Set<String>, current: (Int32) -> AgentProcess.Info?) -> [String] {
        agents = agents.filter { open.contains($0.key) }
        let gone = agents.filter { _, agent in current(agent.pid)?.name != agent.name }.map(\.key).sorted()
        for id in gone { agents[id] = nil }
        return gone
    }
}
