import CoreGraphics
import Foundation
import Testing
@testable import SwitchStationKit

/// T-UX-04 (U14 R-UX-4): zoom frame beside the Rail; the `rail` message survives the codec.
@Suite("RailBand")
struct RailBandTests {
    let visible = CGRect(x: 0, y: 70, width: 1512, height: 870)

    @Test func railOnMainScreenLeavesItsBandAndGap() {
        let frame = RailBand.zoomFrame(visibleFrame: visible, isMainScreen: true, rail: RailBand(visible: true, collapsedWidth: 34))
        #expect(frame == CGRect(x: 0, y: 70, width: 1474, height: 870))  // 1512 − 34 − 4
        // Project mode: the dock is the collapsed Rail.
        let dock = RailBand.zoomFrame(visibleFrame: visible, isMainScreen: true, rail: RailBand(visible: true, collapsedWidth: 44))
        #expect(dock.width == CGFloat(1464))  // 1512 − 44 − 4
    }

    @Test func fullScreenWidthWhenRailOffUnknownOrOnAnotherScreen() {
        #expect(RailBand.zoomFrame(visibleFrame: visible, isMainScreen: true, rail: RailBand(visible: false, collapsedWidth: 34)) == visible)
        #expect(RailBand.zoomFrame(visibleFrame: visible, isMainScreen: true, rail: nil) == visible)
        #expect(RailBand.zoomFrame(visibleFrame: visible, isMainScreen: false, rail: RailBand(visible: true, collapsedWidth: 34)) == visible)
    }

    @Test func railMessageRoundTrips() throws {
        let message = CoreToTerminal.rail(RailBand(visible: true, collapsedWidth: 44))
        #expect(try IPCCodec.decode(CoreToTerminal.self, from: IPCCodec.encode(message).dropLast()) == message)
    }
}
