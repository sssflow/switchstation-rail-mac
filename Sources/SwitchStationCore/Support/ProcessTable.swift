import Darwin

/// Every process of the machine as pid, parent and short name (ADR-020 Am. 1). Only what sysctl gives
/// without entitlements: no arguments, no environment.
public enum ProcessTable {
    public struct Entry: Hashable, Sendable {
        public let pid: Int32
        public let parent: Int32
        /// `p_comm`: the executable's name, cut to 16 characters ("codex", "node", "zsh").
        public let name: String

        public init(pid: Int32, parent: Int32, name: String) {
            self.pid = pid
            self.parent = parent
            self.name = name
        }
    }

    /// `KERN_PROC_ALL`. Empty when sysctl fails.
    public static func snapshot() -> [Entry] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        // Processes may start between the two calls.
        size += size / 8
        let stride = MemoryLayout<kinfo_proc>.stride
        var infos = [kinfo_proc](repeating: kinfo_proc(), count: size / stride)
        guard sysctl(&mib, u_int(mib.count), &infos, &size, nil, 0) == 0 else { return [] }
        return infos.prefix(size / stride).map { info in
            var comm = info.kp_proc.p_comm
            let name = withUnsafeBytes(of: &comm) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            return Entry(pid: info.kp_proc.p_pid, parent: info.kp_eproc.e_ppid, name: name)
        }
    }

    /// The shells in `shells` that have a process named `name` below them (child, grandchild…).
    public static func shells(running name: String, among shells: Set<Int32>, in processes: [Entry]) -> Set<Int32> {
        guard !shells.isEmpty else { return [] }
        var parentOf: [Int32: Int32] = [:]
        for entry in processes { parentOf[entry.pid] = entry.parent }
        var found: Set<Int32> = []
        for entry in processes where entry.name == name {
            var pid = entry.parent
            var depth = 0
            while pid > 1, depth < ProcessAncestry.maxDepth {
                if shells.contains(pid) { found.insert(pid); break }
                guard let next = parentOf[pid] else { break }
                pid = next
                depth += 1
            }
        }
        return found
    }
}
