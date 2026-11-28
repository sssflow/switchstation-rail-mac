import CoreGraphics
import Testing
@testable import SwitchStationCore

@Suite("Rail tooltip (R-APP-012, U06 §4k)")
struct RailTooltipTests {
    @Test func showsAfterTheDelayAndHidesAfterLeaving() {
        var t = RailTooltip()
        #expect(t.hoverBegan("alpha") == .schedule(RailTooltip.showDelay))
        #expect(t.timerFired() == .show("alpha"))
        #expect(t.hoverEnded("alpha") == .schedule(RailTooltip.hideDelay))
        #expect(t.timerFired() == .hide)
        #expect(t.shown == nil)
    }

    @Test func passingOverIconsShowsNothing() {
        var t = RailTooltip()
        _ = t.hoverBegan("a")
        #expect(t.hoverEnded("a") == .schedule(0))
        _ = t.hoverBegan("b")
        _ = t.hoverEnded("b")
        #expect(t.timerFired() == .none)
        #expect(t.shown == nil)
    }

    @Test func nextIconSwitchesAtOnceInEitherEventOrder() {
        var t = RailTooltip()
        _ = t.hoverBegan("a"); _ = t.timerFired()
        // Leave first, then enter.
        #expect(t.hoverEnded("a") == .schedule(RailTooltip.hideDelay))
        #expect(t.hoverBegan("b") == .show("b"))
        #expect(t.timerFired() == .none)
        // Enter first, then the old icon reports leaving.
        #expect(t.hoverBegan("c") == .show("c"))
        #expect(t.hoverEnded("b") == .none)
        #expect(t.shown == "c")
    }

    @Test func pressHidesAndStaysQuietUntilThePointerLeaves() {
        var t = RailTooltip()
        _ = t.hoverBegan("a"); _ = t.timerFired()
        #expect(t.suppress() == .hide)
        #expect(t.timerFired() == .none)
        _ = t.hoverEnded("a")
        #expect(t.hoverBegan("a") == .schedule(RailTooltip.showDelay))
        #expect(t.timerFired() == .show("a"))
    }

    @Test func pressBeforeTheDelayCancelsTheTooltip() {
        var t = RailTooltip()
        _ = t.hoverBegan("a")
        #expect(t.suppress() == .schedule(0))
        #expect(t.timerFired() == .none)
    }

    @Test func placementFollowsTheRailEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 108, height: 19)
        // Right edge: left of the icon cell, 8 pt gap, centred.
        let right = RailTooltip.origin(icon: CGRect(x: 1396, y: 500, width: 44, height: 40), size: size, screen: screen)
        #expect(right == CGPoint(x: 1396 - 8 - 108, y: 511))
        // Left edge: right of the cell.
        let left = RailTooltip.origin(icon: CGRect(x: 0, y: 500, width: 44, height: 40), size: size, screen: screen)
        #expect(left == CGPoint(x: 52, y: 511))
    }

    @Test func placementStaysOnScreen() {
        let screen = CGRect(x: 0, y: 25, width: 1440, height: 850)
        let low = RailTooltip.origin(icon: CGRect(x: 1396, y: 0, width: 44, height: 30),
                                     size: CGSize(width: 100, height: 19), screen: screen)
        #expect(low.y == 25)
        let wide = RailTooltip.origin(icon: CGRect(x: 1396, y: 400, width: 44, height: 40),
                                      size: CGSize(width: 1500, height: 19), screen: screen)
        #expect(wide.x == screen.maxX - 1500)
    }
}
