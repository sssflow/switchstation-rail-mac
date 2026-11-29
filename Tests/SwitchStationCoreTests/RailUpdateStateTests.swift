import Foundation
import Testing
import SwitchStationKit
@testable import SwitchStationCore

@Suite("Rail update via Workspace (ADR-085, U05 / U10 / U02 §4upd)")
struct RailUpdateStateTests {
    @Test func nothingWithoutAnOffer() {
        let state = RailUpdateState()
        #expect(state.menuItem == nil)
        #expect(!state.showsDot)
        #expect(state.offerVersion == nil)
        #expect(state.failureReason == nil)
        #expect(state.aboutOffer == nil)
        #expect(state.banner(railVersion: "1.0.1") == nil)
    }

    @Test func availableShowsDotMenuItemAndAboutOffer() {
        let state = RailUpdateState(status: RailUpdateStatus(version: "1.0.2"))
        #expect(state.menuItem == .offer(version: "1.0.2"))
        #expect(state.showsDot)
        #expect(state.offerVersion == "1.0.2")
        #expect(state.aboutOffer == "1.0.2")
        #expect(state.failureReason == nil)
        #expect(state.banner(railVersion: "1.0.1") == nil)
    }

    @Test func installingDisablesTheItemAndHidesTheDot() {
        let state = RailUpdateState(status: RailUpdateStatus(version: "1.0.2", phase: .installing))
        #expect(state.menuItem == .installing)
        #expect(!state.showsDot)
        #expect(state.offerVersion == nil)
        #expect(state.aboutOffer == nil)
    }

    @Test func failedOffersAgainWithOneLineReason() {
        let state = RailUpdateState(status: RailUpdateStatus(version: "1.0.2", phase: .failed,
                                                             message: "The download could not be verified.\nDetails"))
        #expect(state.menuItem == .offer(version: "1.0.2"))
        #expect(state.showsDot)
        #expect(state.failureReason == "The download could not be verified.")
        #expect(state.aboutOffer == "1.0.2")
    }

    @Test func failedWithoutMessageUsesDefaultReason() {
        let blank = RailUpdateState(status: RailUpdateStatus(version: "1.0.2", phase: .failed, message: "  "))
        #expect(blank.failureReason == RailUpdateState.defaultFailureReason)
        let none = RailUpdateState(status: RailUpdateStatus(version: "1.0.2", phase: .failed))
        #expect(none.failureReason == RailUpdateState.defaultFailureReason)
    }

    @Test func requiredShowsBannerWithWorkspaceVersion() {
        let state = RailUpdateState(status: RailUpdateStatus(version: "1.0.2", required: true), workspaceVersion: "1.0.3")
        let banner = state.banner(railVersion: "1.0.1")
        #expect(banner?.title == "Update Rail to keep it working")
        #expect(banner?.detail == "Rail 1.0.1 no longer works with Workspace 1.0.3.")
        #expect(banner?.canInstall == true)
    }

    @Test func requiredBannerWithoutHandshakeAndWhileInstalling() {
        var state = RailUpdateState(status: RailUpdateStatus(version: "1.0.2", required: true))
        #expect(state.banner(railVersion: "1.0.1")?.detail == "Rail 1.0.1 no longer works with this Workspace.")
        state.receive(RailUpdateStatus(version: "1.0.2", phase: .installing, required: true))
        #expect(state.banner(railVersion: "1.0.1")?.canInstall == false)
    }

    @Test func emptyVersionCountsAsNoOffer() {
        let state = RailUpdateState(status: RailUpdateStatus(version: " "))
        #expect(state.status == nil)
        #expect(state.menuItem == nil)
    }

    @Test func nilFromWorkspaceClearsTheOffer() {
        var state = RailUpdateState(status: RailUpdateStatus(version: "1.0.2"), workspaceVersion: "1.0.3")
        state.receive(nil)
        #expect(state.menuItem == nil)
        #expect(state.workspaceVersion == "1.0.3")
    }

    @Test func workspaceGoneClearsEverything() {
        var state = RailUpdateState(status: RailUpdateStatus(version: "1.0.2", required: true), workspaceVersion: "1.0.3")
        state.workspaceGone()
        #expect(state == RailUpdateState())
        #expect(!state.showsDot)
        #expect(state.banner(railVersion: "1.0.1") == nil)
    }

    @Test func statusSurvivesTheWireAndOldMessagesDecode() throws {
        let message = TerminalToCore.railUpdate(RailUpdateStatus(version: "1.0.2", phase: .failed, required: true, message: "x"))
        let decoded = try JSONDecoder().decode(TerminalToCore.self, from: JSONEncoder().encode(message))
        guard case .railUpdate(let status) = decoded else { Issue.record("wrong case"); return }
        let state = RailUpdateState(status: status)
        #expect(state.menuItem == .offer(version: "1.0.2"))
        #expect(state.banner(railVersion: "1.0.1") != nil)
    }
}
