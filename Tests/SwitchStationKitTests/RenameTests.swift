import Foundation
import Testing
@testable import SwitchStationKit

@Suite("RB-09 / RB-11 rename")
struct RenameTests {
    @Test func oldHostNameStillDecodes() throws {
        let old = try JSONDecoder().decode([PreferredHost].self, from: Data(#"["sidepulseTerminal","cursor"]"#.utf8))
        #expect(old == [.workspace, .cursor])
        let written = String(decoding: try JSONEncoder().encode([PreferredHost.workspace]), as: UTF8.self)
        #expect(written == #"["workspace"]"#)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([PreferredHost].self, from: Data(#"["nope"]"#.utf8)) }
    }

    @Test func supportFolderIsCopiedOnceWithoutSockets() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("mig-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let old = base.appendingPathComponent("Sidepulse"), new = base.appendingPathComponent("SwitchStation")
        try fm.createDirectory(at: old.appendingPathComponent("ipc"), withIntermediateDirectories: true)
        try fm.createDirectory(at: old.appendingPathComponent("Prompts"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: old.appendingPathComponent("projects.json"))
        try Data().write(to: old.appendingPathComponent("runtime.sock"))
        #expect(SupportMigration.copyIfMissing(from: old, to: new) == .copied)
        #expect(fm.fileExists(atPath: new.appendingPathComponent("projects.json").path))
        #expect(fm.fileExists(atPath: new.appendingPathComponent("Prompts").path))
        #expect(!fm.fileExists(atPath: new.appendingPathComponent("ipc").path))
        #expect(!fm.fileExists(atPath: new.appendingPathComponent("runtime.sock").path))
        #expect(fm.fileExists(atPath: old.appendingPathComponent("projects.json").path))  // copied, not moved
        #expect(SupportMigration.copyIfMissing(from: old, to: new) == .alreadyPresent)
        #expect(SupportMigration.copyIfMissing(from: base.appendingPathComponent("none"), to: base.appendingPathComponent("x")) == .nothingToMigrate)
    }
}
