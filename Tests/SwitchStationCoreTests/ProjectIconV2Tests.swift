import Foundation
import Testing
@testable import SwitchStationCore

/// ICON-01 (ADR-006): glyph + background, and v1.0.0 overrides survive the upgrade (U09 R8-6).
@Suite("ProjectIcon v2")
struct ProjectIconV2Tests {
    private func decode(_ json: String) throws -> [String: ProjectIconOverride] {
        try JSONDecoder().decode([String: ProjectIconOverride].self, from: Data(json.utf8))
    }

    @Test func decodesV1Overrides() throws {
        let v1 = #"{"/p/a":{"emoji":{"_0":"🚀"}},"/p/b":{"image":{"fileName":"abc.png"}}}"#
        let map = try decode(v1)
        #expect(map["/p/a"] == .emoji("🚀"))
        #expect(map["/p/b"] == .image(fileName: "abc.png"))
        #expect(map["/p/b"]?.imageFileName == "abc.png")
    }

    @Test func v2RoundTrips() throws {
        let map: [String: ProjectIconOverride] = [
            "/p/a": .emoji("🧪", background: .palette(5)),
            "/p/b": .symbol("terminal", background: .neutral),
            "/p/c": ProjectIconOverride(glyph: .automatic, background: .palette(7)),
            "/p/d": .image(fileName: "d.png"),
        ]
        let data = try JSONEncoder().encode(map)
        #expect(try JSONDecoder().decode([String: ProjectIconOverride].self, from: data) == map)
    }

    @Test func resolvesBackgrounds() {
        let key = "/p/x", color = ProjectMonogram.colorIndex(for: key)
        func resolve(_ o: ProjectIconOverride?) -> ProjectIconSource {
            ProjectIconResolution.resolve(key: key, name: "x", override: o, overrideImagePath: { _ in nil },
                                          detectedLogo: nil)
        }
        #expect(resolve(.emoji("🚀")) == .emoji("🚀", colorIndex: 0))
        #expect(resolve(.emoji("🚀", background: .palette(3))) == .emoji("🚀", colorIndex: 3))
        #expect(resolve(.symbol("terminal")) == .symbol("terminal", colorIndex: color))
        #expect(resolve(.symbol("terminal", background: .neutral)) == .symbol("terminal", colorIndex: 0))
        #expect(resolve(ProjectIconOverride(glyph: .automatic, background: .palette(7)))
                == .monogram(letters: ProjectMonogram.letters(for: "x"), colorIndex: 7))
        #expect(resolve(nil) == .monogram(letters: ProjectMonogram.letters(for: "x"), colorIndex: color))
    }

    // MARK: ICON-03 text (ADR-006 Am. 2)

    @Test func textIsTrimmedToTwoCharacters() {
        #expect(ProjectMonogram.sanitizedText("  abc ") == "ab")
        #expect(ProjectMonogram.sanitizedText("🚀x!") == "🚀x")
        #expect(ProjectMonogram.sanitizedText(" ") == "")
        #expect(ProjectIconOverride.text("ÁRx").glyph == .text("ÁR"))
    }

    @Test func textRoundTripsAndResolvesLikeAMonogram() throws {
        let o = ProjectIconOverride.text("AR", background: .palette(3))
        let decoded = try JSONDecoder().decode(ProjectIconOverride.self, from: JSONEncoder().encode(o))
        #expect(decoded == o)
        #expect(ProjectIconResolution.resolve(key: "/p/x", name: "x", override: o, overrideImagePath: { _ in nil },
                                            detectedLogo: "/p/x/logo.png") == .monogram(letters: "AR", colorIndex: 3))
        let plain = ProjectIconOverride.text("ok")
        #expect(ProjectIconResolution.resolve(key: "/p/x", name: "x", override: plain, overrideImagePath: { _ in nil },
                                            detectedLogo: nil)
                == .monogram(letters: "ok", colorIndex: ProjectMonogram.colorIndex(for: "/p/x")))
        // Empty text falls back to the automatic icon.
        let empty = ProjectIconOverride(glyph: .text(""))
        #expect(ProjectIconResolution.resolve(key: "/p/x", name: "x", override: empty, overrideImagePath: { _ in nil },
                                            detectedLogo: "/p/x/logo.png") == .image(path: "/p/x/logo.png"))
    }

    @Test func detectedLogoIgnoresBackground() {
        let src = ProjectIconResolution.resolve(key: "/p/x", name: "x",
                                                override: ProjectIconOverride(glyph: .automatic, background: .palette(2)),
                                                overrideImagePath: { _ in nil }, detectedLogo: "/p/x/logo.png")
        #expect(src == .image(path: "/p/x/logo.png"))
    }
}
