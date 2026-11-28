import CoreGraphics
import Foundation
import Testing
@testable import SwitchStationCore

/// ADR-023 + Am. 1/2 (FIT-02, U17 R1–R3, R6, R6a): band 4 pt left of the collapsed Rail; every window's right
/// edge goes to the band - shrink, grow, move or skip; toast text.
@Suite("WindowFitter")
struct WindowFitterTests {
    /// 1440 × 875 usable area under a 25 pt menu bar (AX space: y grows down).
    let usable = CGRect(x: 0, y: 25, width: 1440, height: 875)
    var band: CGFloat { WindowFitter.bandMinX(usable: usable, collapsedRailWidth: 34) }

    func window(_ x: CGFloat, _ width: CGFloat, y: CGFloat = 100, height: CGFloat = 600) -> WindowFitter.Window {
        .init(frame: CGRect(x: x, y: y, width: width, height: height))
    }

    @Test func bandIsCollapsedRailMinusGap() {
        #expect(band == CGFloat(1402))  // 1440 − 34 − 4
        // Project mode: the dock is the collapsed Rail (44 pt).
        #expect(WindowFitter.bandMinX(usable: usable, collapsedRailWidth: 44) == 1392)
    }

    @Test func everyWindowNotOnTheBandNeedsFit() {
        #expect(WindowFitter.needsFit(window(100, 1340), usable: usable, bandMinX: band))   // runs into the band
        #expect(WindowFitter.needsFit(window(100, 600), usable: usable, bandMinX: band))    // stops short (Am. 2)
        #expect(!WindowFitter.needsFit(window(100, 1302), usable: usable, bandMinX: band))  // right edge on the band
        #expect(!WindowFitter.needsFit(window(100, 1303), usable: usable, bandMinX: band))  // within tolerance
    }

    @Test func otherScreensMinimizedAndFullScreenAreLeftAlone() {
        #expect(!WindowFitter.needsFit(window(1500, 800), usable: usable, bandMinX: band))
        #expect(!WindowFitter.needsFit(window(900, 800, y: -700, height: 600), usable: usable, bandMinX: band))
        var w = window(100, 600)
        w.isMinimized = true
        #expect(!WindowFitter.needsFit(w, usable: usable, bandMinX: band))
        w.isMinimized = false
        w.isFullScreen = true
        #expect(!WindowFitter.needsFit(w, usable: usable, bandMinX: band))
    }

    @Test func shrinksOrGrowsInPlace() {
        #expect(WindowFitter.firstStep(for: window(100, 1340), usable: usable, bandMinX: band) == .resize(width: 1302))
        // Exactly the minimum width is still a shrink.
        #expect(WindowFitter.firstStep(for: window(922, 500), usable: usable, bandMinX: band) == .resize(width: 480))
        // A window short of the band grows, keeping x.
        #expect(WindowFitter.firstStep(for: window(100, 600), usable: usable, bandMinX: band) == .resize(width: 1302))
        // Growing a small window is fine even when the result is under the shrink minimum.
        #expect(WindowFitter.firstStep(for: window(1000, 300), usable: usable, bandMinX: band) == .resize(width: 402))
    }

    @Test func movesWhenShrinkingWouldGoBelowMinimum() {
        // Starts at 1000 with 600: shrinking leaves 402 pt → move left at the same width.
        #expect(WindowFitter.firstStep(for: window(1000, 600), usable: usable, bandMinX: band) == .move(x: 802))
        // Entirely inside the band.
        #expect(WindowFitter.firstStep(for: window(1410, 300), usable: usable, bandMinX: band) == .move(x: 1102))
    }

    @Test func movesWhenNotResizable() {
        var w = window(10, 1420)
        w.canResize = false
        #expect(WindowFitter.firstStep(for: w, usable: usable, bandMinX: band) == .skip(.noRoom))
        w = window(100, 1340)
        w.canResize = false
        #expect(WindowFitter.firstStep(for: w, usable: usable, bandMinX: band) == .move(x: 62))
        // Short of the band and not resizable: slides right.
        w = window(100, 600)
        w.canResize = false
        #expect(WindowFitter.firstStep(for: w, usable: usable, bandMinX: band) == .move(x: 802))
    }

    @Test func skipsWithReason() {
        var w = window(1000, 600)
        w.canMove = false
        #expect(WindowFitter.firstStep(for: w, usable: usable, bandMinX: band) == .skip(.tooNarrow))
        w.canResize = false
        #expect(WindowFitter.firstStep(for: w, usable: usable, bandMinX: band) == .skip(.notSettable))
        #expect(WindowFitter.firstStep(for: window(1000, 1420), usable: usable, bandMinX: band) == .skip(.noRoom))
    }

    @Test func fallbackMovesAtTheWidthTheAppKept() {
        // Asked for 1302, the app kept 1320 (its min width): move left at 1320.
        let wide = CGRect(x: 100, y: 100, width: 1320, height: 600)
        #expect(WindowFitter.fallbackStep(actual: wide, canMove: true, usable: usable, bandMinX: band) == .move(x: 82))
        #expect(WindowFitter.fallbackStep(actual: wide, canMove: false, usable: usable, bandMinX: band) == .skip(.refused))
        // Asked to grow to 1302, the app stopped at 800 (its max width): slide right.
        let capped = CGRect(x: 100, y: 100, width: 800, height: 600)
        #expect(WindowFitter.fallbackStep(actual: capped, canMove: true, usable: usable, bandMinX: band) == .move(x: 602))
        let tooWide = CGRect(x: 100, y: 100, width: 1430, height: 600)
        #expect(WindowFitter.fallbackStep(actual: tooWide, canMove: true, usable: usable, bandMinX: band) == .skip(.noRoom))
        #expect(WindowFitter.isFitted(CGRect(x: 100, y: 0, width: 1302, height: 10), bandMinX: band))
        #expect(!WindowFitter.isFitted(wide, bandMinX: band))
    }

    @Test func toastText() {
        #expect(FitResult().isAllClear)
        #expect(FitResult().title == "All windows already beside the Rail")
        #expect(FitResult().detail == nil)
        #expect(FitResult(fitted: 3).title == "Fitted 3 windows")
        #expect(FitResult(fitted: 1).title == "Fitted 1 window")
        let mixed = FitResult(fitted: 2, moved: 1, skipped: [.noRoom])
        #expect(mixed.title == "Fitted 2 windows")
        #expect(mixed.detail == "· 1 skipped")
        #expect(FitResult(skipped: [.refused, .refused]).title == "Fitted 0 windows")
    }

    @Test func frontWindowToastText() {
        #expect(FrontFitResult.fitted.title == "Front window fitted")
        #expect(FrontFitResult.alreadyClear.title == "Front window already beside the Rail")
        #expect(FrontFitResult.couldNotFit.title == "Couldn't fit the front window")
    }

    @Test func logLineHasCountsAndReasonCodesOnly() {
        let r = FitResult(fitted: 2, moved: 1, skipped: [.noRoom, .refused, .noRoom])
        #expect(r.logLine == "fit windows: fitted=2 moved=1 skipped=3 (noRoom=2 refused=1)")
    }
}
