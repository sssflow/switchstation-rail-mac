import SwitchStationCore
import Foundation

/// Local debug log: ~/Library/Logs/SwitchStation/switchstation.log (Tech Spec §30).
/// Logs lifecycle, event type + session tag, binding / switch outcomes. Never prompt or response text.
/// cwd is only written in DEBUG builds.
enum AppLog {
    private static let queue = DispatchQueue(label: "switchstation.log")
    private static let url = RuntimePaths.logDirectory.appendingPathComponent("switchstation.log")

    /// An error for the log: its domain and code only. Messages can carry file names or paths (release audit 2026-11-27).
    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter.withMillis.string(from: Date())) \(message)\n"
        queue.async {
            try? FileManager.default.createDirectory(at: RuntimePaths.logDirectory, withIntermediateDirectories: true)
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    /// Keeps the log small (REL-02): at launch, a file over 1 MB becomes `switchstation.log.1`
    /// (replacing the previous one) and a fresh log starts.
    static let maxBytes = 1_048_576

    static func rotateIfNeeded() {
        queue.sync {
            let fm = FileManager.default
            guard let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes else { return }
            let old = url.appendingPathExtension("1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
    }

    /// Verbose UI traces (rail expand/collapse, frames) - DEBUG builds only (REL-02).
    static func debug(_ message: @autoclosure () -> String) {
        #if DEBUG
        write(message())
        #endif
    }

    static func cwdForLog(_ cwd: String?) -> String {
        #if DEBUG
        return cwd ?? "-"
        #else
        return "<redacted>"
        #endif
    }
}

extension ISO8601DateFormatter {
    nonisolated(unsafe) static let withMillis: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}
