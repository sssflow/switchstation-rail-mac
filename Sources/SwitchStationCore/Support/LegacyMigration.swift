import Foundation

/// One-time carry-over from the pre-rebrand "Attention Rail" app (ADR-014 + Am. 1, BRAND-12).
/// Copies, never moves: the old app keeps working and its data stays until the owner removes it.
/// Runs at launch before anything reads or writes the support directory or preferences.
public enum LegacyMigration {
    public static let legacyDefaultsDomain = "com.sss.attentionrail"
    /// Rail's preferences before RB-09 (bundle id `com.sssflow.sidepulse`).
    public static let sidepulseDefaultsDomain = "com.sssflow.sidepulse"
    /// Set in the new domain once the legacy domain has been imported (even if it was empty).
    public static let importedMarkerKey = "importedLegacyDefaults"
    public static let importedSidepulseMarkerKey = "importedSidepulseDefaults"
    /// Live IPC endpoint of a running old app - never copied.
    static let skippedNames: Set<String> = ["runtime.sock"]

    public static var legacySupportDirectory: URL {
        RuntimePaths.home.appendingPathComponent("Library/Application Support/AttentionRail", isDirectory: true)
    }

    public enum SupportResult: Equatable, Sendable {
        case copied
        case nothingToMigrate
        case alreadyPresent
        case failed(String)
    }

    /// Copies `legacy` to `current` when `current` does not exist yet. A partial copy is removed so the
    /// next launch retries instead of treating a half-copied directory as already migrated.
    public static func migrateSupportDirectory(from legacy: URL = legacySupportDirectory,
                                               to current: URL = RuntimePaths.supportDirectory,
                                               fileManager fm: FileManager = .default) -> SupportResult {
        if fm.fileExists(atPath: current.path) { return .alreadyPresent }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: legacy.path, isDirectory: &isDir), isDir.boolValue else { return .nothingToMigrate }
        let staging = current.deletingLastPathComponent()
            .appendingPathComponent(".\(current.lastPathComponent).migrating-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for name in try fm.contentsOfDirectory(atPath: legacy.path) where !skippedNames.contains(name) {
                try fm.copyItem(at: legacy.appendingPathComponent(name), to: staging.appendingPathComponent(name))
            }
            try fm.moveItem(at: staging, to: current)
            return .copied
        } catch {
            try? fm.removeItem(at: staging)
            return .failed("\((error as NSError).domain) \((error as NSError).code)")  // logged: no path (it holds the user name)
        }
    }

    /// Values to write into the new domain: legacy keys the new domain does not have yet (new data wins),
    /// plus the marker. `nil` when the import already happened.
    public static func defaultsToImport(legacy: [String: Any]?, current: [String: Any],
                                        marker: String = importedMarkerKey) -> [String: Any]? {
        guard current[marker] == nil else { return nil }
        var result: [String: Any] = [:]
        for (key, value) in legacy ?? [:] where current[key] == nil { result[key] = value }
        result[marker] = true
        return result
    }

    /// Imports the legacy preferences domain into `defaults` once. Returns the number of keys copied
    /// (`nil` when already imported).
    @discardableResult
    public static func importDefaults(into defaults: UserDefaults = .standard,
                                      legacyDomain: String = legacyDefaultsDomain,
                                      marker: String = importedMarkerKey) -> Int? {
        let legacy = defaults.persistentDomain(forName: legacyDomain)
        let current = defaults.dictionaryRepresentation()
        guard let values = defaultsToImport(legacy: legacy, current: current, marker: marker) else { return nil }
        for (key, value) in values { defaults.set(value, forKey: key) }
        return values.count - 1
    }
}
