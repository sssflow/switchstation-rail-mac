import Testing
@testable import SwitchStationKit

/// Batch 12b R-REL-1: which launch places ask to move to Applications.
@Suite struct AppLocationTests {
    let home = "/home/me"

    @Test func placesThatAskToMove() {
        #expect(AppLocation.of(bundlePath: "/Volumes/SwitchStation Rail/SwitchStation Rail.app", home: home) == .diskImage)
        #expect(AppLocation.of(bundlePath: "/private/var/folders/qr/T/AppTranslocation/1A2B/d/SwitchStation Rail.app", home: home) == .translocated)
        #expect(AppLocation.of(bundlePath: "/home/me/Downloads/SwitchStation Workspace.app", home: home) == .downloads)
        #expect([AppLocation.diskImage, .translocated, .downloads].allSatisfy { $0.needsMove })
        #expect(AppLocation.downloads.runningFrom == "Downloads")
        #expect(AppLocation.translocated.runningFrom == "the disk image")
    }

    @Test func placesLeftAlone() {
        #expect(AppLocation.of(bundlePath: "/Applications/SwitchStation Rail.app", home: home) == .installed)
        #expect(AppLocation.of(bundlePath: "/home/me/Applications/SwitchStation Rail.app", home: home) == .installed)
        #expect(AppLocation.of(bundlePath: "/home/me/src/rail/dist/SwitchStation Rail.app", home: home) == .elsewhere)
        #expect(AppLocation.of(bundlePath: "/home/me/dev/.build/arm64-apple-macosx/debug", home: home) == .notBundled)
        #expect(AppLocation.of(bundlePath: "/home/me/Downloads/../Applications/A.app", home: home) == .installed)
        #expect(![AppLocation.installed, .elsewhere, .notBundled].contains { $0.needsMove })
    }
}
