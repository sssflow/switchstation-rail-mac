import Darwin

/// Parent-process chain of the hook bridge (WIN-02 host detection). The hook sends it so the app can
/// tell which GUI app hosts the agent (VS Code, Cursor, Terminal…) even when another app is in front
/// - e.g. a prompt that arrives from a Discord channel while Discord is focused.
/// Only process IDs travel; no names, arguments or environment.
public enum ProcessAncestry {
    public static let maxDepth = 24

    /// `start` and its ancestors, nearest first, stopping before launchd (pid 1).
    public static func chain(from start: Int32, parent: (Int32) -> Int32? = parentPID) -> [Int32] {
        var result: [Int32] = []
        var pid = start
        while pid > 1, result.count < maxDepth, !result.contains(pid) {
            result.append(pid)
            guard let next = parent(pid) else { break }
            pid = next
        }
        return result
    }

    /// First pid in `chain` that `isHost` accepts (the nearest GUI app).
    public static func host(in chain: [Int32], isHost: (Int32) -> Bool) -> Int32? {
        chain.first(where: isHost)
    }

    /// `kinfo_proc.kp_eproc.e_ppid` via sysctl - public, no entitlement needed.
    public static func parentPID(_ pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let ppid = info.kp_eproc.e_ppid
        return ppid > 0 ? ppid : nil
    }
}
