import Foundation

/// Which install a build belongs to (ADR-075, `technical.md` TT21.5). The release bundles made by `scripts/bundle.sh`
/// carry `SwitchStationChannel = stable` in their Info.plist and keep the folders every installed app has used since
/// RB-09. Anything else (`swift run`, a bundle without the key, a contributor's build) is `dev`: its own data folder,
/// sockets, preferences, log and Keychain entries, so it never reads or replaces what the installed apps own.
public enum SwitchStationChannel: String, Sendable, CaseIterable {
    case stable
    case dev

    /// Explicit override for one process (`SWITCHSTATION_CHANNEL=stable|dev`). Unknown values are ignored.
    public static let environmentKey = "SWITCHSTATION_CHANNEL"
    /// Info.plist key written by the bundle scripts (release bundles: `stable`). Never in the source Info.plist.
    public static let infoPlistKey = "SwitchStationChannel"

    /// Environment first, then the bundle's Info.plist, else `dev`: stable is always a deliberate choice.
    public static func resolve(environment: [String: String], infoDictionary: [String: Any]?) -> SwitchStationChannel {
        if let value = environment[environmentKey].flatMap(SwitchStationChannel.init(rawValue:)) { return value }
        if let value = (infoDictionary?[infoPlistKey] as? String).flatMap(SwitchStationChannel.init(rawValue:)) { return value }
        return .dev
    }

    /// This process's channel, decided once at first use.
    public static let current = resolve(environment: ProcessInfo.processInfo.environment,
                                        infoDictionary: Bundle.main.infoDictionary)

    public var isDevelopment: Bool { self == .dev }

    /// `SwitchStation` (stable, unchanged since RB-09) · `SwitchStationDev`.
    public var folderName: String { self == .stable ? "SwitchStation" : "SwitchStationDev" }

    /// Keychain service for this channel: stable keeps the name it always had, dev adds `.dev`.
    public func keychainService(_ base: String) -> String { self == .stable ? base : base + ".dev" }

    /// UserDefaults suite for an app on this channel: nil = the app's standard domain (stable, unchanged), dev =
    /// `com.sssflow.switchstation.<app>.dev`, so a dev build never writes the installed app's preferences.
    public func defaultsSuiteName(app: String) -> String? { self == .stable ? nil : "com.sssflow.switchstation.\(app).dev" }

    /// Environment for launching the other app (Rail ⇄ Workspace): a dev process hands its channel on, so the
    /// app it starts joins the dev sockets instead of the installed apps' ones. Stable adds nothing.
    public func launchEnvironment(_ base: [String: String]) -> [String: String] {
        var env = base
        if self == .dev { env[Self.environmentKey] = rawValue }
        return env
    }

    /// Settings › ABOUT line of a dev build (`delivery.md` T.45.2a); nil for stable.
    public var aboutLine: String? { self == .dev ? "Development build · data in \(folderName)" : nil }
}

/// The one data folder both apps share (RB-09): `~/Library/Application Support/SwitchStation`. Before RB-09 it
/// was `…/Sidepulse`; `SupportMigration` copies that over once. Dev builds use `…/SwitchStationDev` (ADR-075).
public enum SwitchStationPaths {
    public static var channel: SwitchStationChannel { .current }
    public static var folderName: String { channel.folderName }
    public static let legacyFolderName = "Sidepulse"

    public static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    public static var supportDirectory: URL { supportDirectory(for: channel) }
    public static func supportDirectory(for channel: SwitchStationChannel) -> URL {
        applicationSupport.appendingPathComponent(channel.folderName, isDirectory: true)
    }
    public static var legacySupportDirectory: URL { applicationSupport.appendingPathComponent(legacyFolderName, isDirectory: true) }

    /// `~/Library/Logs/SwitchStation` · `~/Library/Logs/SwitchStationDev`.
    public static var logDirectory: URL { logDirectory(for: channel) }
    public static func logDirectory(for channel: SwitchStationChannel) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/\(channel.folderName)", isDirectory: true)
    }

    /// Keychain service for this process's channel.
    public static func keychainService(_ base: String) -> String { channel.keychainService(base) }

    /// Preferences of `app` (`rail`, `workspace`) on this process's channel.
    public static func defaults(app: String) -> UserDefaults {
        channel.defaultsSuiteName(app: app).flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }
}

/// One-time carry-over of the data folder after a rename (RB-09, like ADR-014 Am. 1). Copies, never moves:
/// the old folder stays as it was until the owner removes it. Live sockets are not copied. Both apps call it
/// first thing at launch; whichever runs first copies, the other finds the folder there.
public enum SupportMigration {
    public enum Result: Equatable, Sendable {
        case copied
        case nothingToMigrate
        case alreadyPresent
        case failed(String)
    }

    /// Socket files and the IPC folder belong to the running apps, never copied.
    public static let skippedNames: Set<String> = ["runtime.sock", "ipc"]

    @discardableResult
    public static func run(fileManager fm: FileManager = .default) -> Result {
        // A dev build starts empty: it never copies the installed apps' old data into its own folder (ADR-075).
        guard SwitchStationPaths.channel == .stable else { return .nothingToMigrate }
        return copyIfMissing(from: SwitchStationPaths.legacySupportDirectory, to: SwitchStationPaths.supportDirectory, fileManager: fm)
    }

    /// Copies `legacy` to `current` when `current` does not exist yet, through a staging folder: a partial copy
    /// is removed, so the next launch retries instead of taking half a folder for a finished one.
    public static func copyIfMissing(from legacy: URL, to current: URL, skipping: Set<String> = skippedNames,
                                     fileManager fm: FileManager = .default) -> Result {
        if fm.fileExists(atPath: current.path) { return .alreadyPresent }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: legacy.path, isDirectory: &isDir), isDir.boolValue else { return .nothingToMigrate }
        let staging = current.deletingLastPathComponent()
            .appendingPathComponent(".\(current.lastPathComponent).migrating-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for name in try fm.contentsOfDirectory(atPath: legacy.path) where !skipping.contains(name) {
                try fm.copyItem(at: legacy.appendingPathComponent(name), to: staging.appendingPathComponent(name))
            }
            try fm.moveItem(at: staging, to: current)
            return .copied
        } catch {
            try? fm.removeItem(at: staging)
            // The other app finished first: its copy stands.
            return fm.fileExists(atPath: current.path) ? .alreadyPresent : .failed("\((error as NSError).domain) \((error as NSError).code)")  // logged: no path (it holds the user name)
        }
    }
}
