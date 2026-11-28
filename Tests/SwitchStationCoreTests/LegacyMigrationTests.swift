import Foundation
import Testing
@testable import SwitchStationCore

/// BRAND-12 (ADR-014 Am. 1) on temporary directories and a throwaway defaults suite - the real
/// `Application Support` and preference domains are never touched.
@Suite("LegacyMigration")
struct LegacyMigrationTests {
    let root: URL
    var legacy: URL { root.appendingPathComponent("AttentionRail", isDirectory: true) }
    var current: URL { root.appendingPathComponent("Sidepulse", isDirectory: true) }
    let fm = FileManager.default

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("sp-mig-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func seedLegacy() throws {
        try fm.createDirectory(at: legacy.appendingPathComponent("icons"), withIntermediateDirectories: true)
        try Data("{\"tier\":\"pro\"}".utf8).write(to: legacy.appendingPathComponent("license.json"))
        try Data([1, 2, 3]).write(to: legacy.appendingPathComponent("icons/abc.png"))
        try Data().write(to: legacy.appendingPathComponent("runtime.sock"))
    }

    @Test func nothingToMigrateWithoutLegacyDirectory() {
        #expect(LegacyMigration.migrateSupportDirectory(from: legacy, to: current) == .nothingToMigrate)
        #expect(!fm.fileExists(atPath: current.path))
    }

    @Test func copiesLegacyDirectoryAndKeepsTheOriginal() throws {
        try seedLegacy()
        #expect(LegacyMigration.migrateSupportDirectory(from: legacy, to: current) == .copied)
        #expect(try Data(contentsOf: current.appendingPathComponent("license.json")) == Data("{\"tier\":\"pro\"}".utf8))
        #expect(try Data(contentsOf: current.appendingPathComponent("icons/abc.png")) == Data([1, 2, 3]))
        #expect(!fm.fileExists(atPath: current.appendingPathComponent("runtime.sock").path))
        #expect(fm.fileExists(atPath: legacy.appendingPathComponent("license.json").path))
        // No staging directory left behind.
        #expect(try fm.contentsOfDirectory(atPath: root.path).sorted() == ["AttentionRail", "Sidepulse"])
    }

    @Test func existingCurrentDirectoryIsNeverOverwritten() throws {
        try seedLegacy()
        try fm.createDirectory(at: current, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: current.appendingPathComponent("license.json"))
        #expect(LegacyMigration.migrateSupportDirectory(from: legacy, to: current) == .alreadyPresent)
        #expect(try Data(contentsOf: current.appendingPathComponent("license.json")) == Data("new".utf8))
        #expect(!fm.fileExists(atPath: current.appendingPathComponent("icons").path))
    }

    @Test func secondRunIsANoOp() throws {
        try seedLegacy()
        #expect(LegacyMigration.migrateSupportDirectory(from: legacy, to: current) == .copied)
        try Data("changed".utf8).write(to: current.appendingPathComponent("license.json"))
        #expect(LegacyMigration.migrateSupportDirectory(from: legacy, to: current) == .alreadyPresent)
        #expect(try Data(contentsOf: current.appendingPathComponent("license.json")) == Data("changed".utf8))
    }

    // MARK: defaults

    @Test func defaultsImportKeepsNewValuesAndSetsMarker() throws {
        let values = try #require(LegacyMigration.defaultsToImport(
            legacy: ["railVisible": false, "displayMode": "project"], current: ["displayMode": "state"]))
        #expect(values["railVisible"] as? Bool == false)
        #expect(values["displayMode"] == nil)
        #expect(values[LegacyMigration.importedMarkerKey] as? Bool == true)
        #expect(LegacyMigration.defaultsToImport(legacy: nil, current: [:])?.count == 1)  // marker only
        #expect(LegacyMigration.defaultsToImport(legacy: ["a": 1], current: [LegacyMigration.importedMarkerKey: true]) == nil)
    }

    @Test func importDefaultsRunsOnce() throws {
        let legacyName = "sp-test-legacy-\(UUID().uuidString)"
        let suiteName = "sp-test-current-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            defaults.removePersistentDomain(forName: legacyName)
        }
        defaults.setPersistentDomain(["railTopFraction": 0.25, "voiceEnabled": true], forName: legacyName)
        defaults.set(false, forKey: "voiceEnabled")

        #expect(LegacyMigration.importDefaults(into: defaults, legacyDomain: legacyName) == 1)
        #expect(defaults.double(forKey: "railTopFraction") == 0.25)
        #expect(defaults.bool(forKey: "voiceEnabled") == false)

        defaults.set(0.5, forKey: "railTopFraction")
        #expect(LegacyMigration.importDefaults(into: defaults, legacyDomain: legacyName) == nil)
        #expect(defaults.double(forKey: "railTopFraction") == 0.5)
    }
}
