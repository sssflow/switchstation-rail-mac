import Foundation
import SwitchStationKit

/// Fixed local paths (Tech Spec §18, §30). Everything lives under the user's home; nothing is shared.
public enum RuntimePaths {
    public static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    public static var supportDirectory: URL { SwitchStationPaths.supportDirectory }

    public static var socketPath: String { socketPath(for: SwitchStationPaths.channel) }

    /// `…/SwitchStation/runtime.sock` · `…/SwitchStationDev/runtime.sock` (ADR-075): the hook picks it from its
    /// own `--channel` mark, the app from its build.
    public static func socketPath(for channel: SwitchStationChannel) -> String {
        SwitchStationPaths.supportDirectory(for: channel).appendingPathComponent("runtime.sock").path
    }

    public static var logDirectory: URL { SwitchStationPaths.logDirectory }
}

/// Short, stable, non-reversible tag for a session id in logs (Tech Spec §30: "session hash").
public enum SessionTag {
    public static func short(_ id: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325  // FNV-1a 64
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16).prefix(8).description
    }
}
