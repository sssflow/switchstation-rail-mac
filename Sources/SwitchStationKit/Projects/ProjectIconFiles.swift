import Foundation

/// Custom icon images (U09 "Image…"): copied into `Application Support/Sidepulse/icons/` so the original can
/// move or disappear. Shared by the Rail and Sidepulse Terminal (ADR-021 Am. 1).
public enum ProjectIconFiles {
    public static var directory: URL {
        ProjectRegistryStore.defaultURL.deletingLastPathComponent().appendingPathComponent("icons", isDirectory: true)
    }

    /// Absolute path of a stored image, if it is still there.
    public static func path(_ fileName: String) -> String? {
        let path = directory.appendingPathComponent(fileName).path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// Copies `url` in under a name derived from the project key; returns the file name to store.
    public static func copy(_ url: URL, forKey key: String) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 { hash ^= UInt64(byte); hash = hash &* 0x0000_0100_0000_01B3 }
        let name = String(format: "%08x-%d.%@", UInt32(truncatingIfNeeded: hash), Int(Date().timeIntervalSince1970), ext)
        try fm.copyItem(at: url, to: directory.appendingPathComponent(name))
        return name
    }

    public static func remove(_ fileName: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
    }
}
