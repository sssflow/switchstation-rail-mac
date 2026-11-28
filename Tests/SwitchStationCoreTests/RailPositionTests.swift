import CoreGraphics
import Foundation
import Testing
@testable import SwitchStationCore

/// ADR-011 (MOVE-01..04): vertical Rail placement, clamping, drag threshold, persistence.
@Suite("RailPosition")
struct RailPositionTests {
    /// 1000 pt tall usable area starting at y = 50 (Dock below), top at 1050.
    let usable = CGRect(x: 0, y: 50, width: 1440, height: 1000)

    @Test func defaultMatchesLegacyAnchor() {
        // Same as the pre-ADR-011 rule: top at 33% of the usable height.
        #expect(abs(RailPosition.top(fraction: nil, height: 100, usable: usable) - (1050 - 330)) < 1e-9)
    }

    @Test func storedFractionPlacesTop() {
        #expect(RailPosition.top(fraction: 0.5, height: 100, usable: usable) == 550)
        #expect(RailPosition.top(fraction: 0, height: 100, usable: usable) == 1050)
    }

    @Test func clampsAtBottom() {
        // Fraction near 1 would push the Rail below the usable area → its bottom sits on minY.
        #expect(RailPosition.top(fraction: 0.98, height: 200, usable: usable) == 250)
        // Expanded Rail taller than the space below the anchor is pushed up, as before ADR-011.
        #expect(RailPosition.top(fraction: 0.33, height: 520, usable: usable) == 720)
        #expect(RailPosition.top(fraction: 0.8, height: 520, usable: usable) == 570)
    }

    @Test func clampsAtTopAndOutOfRangeFractions() {
        #expect(RailPosition.clampTop(2000, height: 100, usable: usable) == 1050)
        #expect(RailPosition.top(fraction: -0.5, height: 100, usable: usable) == 1050)
        #expect(RailPosition.top(fraction: 7, height: 100, usable: usable) == 150)
    }

    /// ADR-017 (RAIL-04): 80% of the usable height, floor 520, never taller than the usable area.
    @Test func maxHeightIsEightyPercentWithFloor() {
        #expect(RailPosition.maxHeight(usableHeight: 945) == 756)
        #expect(RailPosition.maxHeight(usableHeight: 1400) == 1120)
        #expect(RailPosition.maxHeight(usableHeight: 650) == 520)
        #expect(RailPosition.maxHeight(usableHeight: 615) == 520)
        #expect(RailPosition.maxHeight(usableHeight: 400) == 400)
        #expect(RailPosition.maxHeight(usableHeight: -10) == 0)
    }

    @Test func tallestRailStillFitsUsableArea() {
        // A Rail at its cap is pushed up from a low saved top but stays inside the usable area.
        let height = RailPosition.maxHeight(usableHeight: usable.height)
        let top = RailPosition.top(fraction: 0.6, height: height, usable: usable)
        #expect(top - height >= usable.minY)
        #expect(top <= usable.maxY)
    }

    @Test func railTallerThanUsableHangsFromTop() {
        let small = CGRect(x: 0, y: 0, width: 800, height: 300)
        #expect(RailPosition.top(fraction: 0.5, height: 520, usable: small) == 300)
    }

    @Test func fractionRoundTrip() {
        for f in [0.0, 0.1, 0.33, 0.6] {
            let top = RailPosition.top(fraction: f, height: 80, usable: usable)
            #expect(abs(RailPosition.fraction(forTop: top, usable: usable) - f) < 1e-9)
        }
        #expect(RailPosition.fraction(forTop: 5000, usable: usable) == 0)
        #expect(RailPosition.fraction(forTop: -5000, usable: usable) == 1)
        #expect(RailPosition.fraction(forTop: 10, usable: .zero) == RailPosition.defaultFraction)
    }

    @Test func survivesResolutionChange() {
        let top = RailPosition.top(fraction: 0.5, height: 80, usable: usable)
        let f = RailPosition.fraction(forTop: top, usable: usable)
        let smaller = CGRect(x: 0, y: 0, width: 1280, height: 700)
        #expect(RailPosition.top(fraction: f, height: 80, usable: smaller) == 350)
    }

    @Test func dragThresholdIsVerticalOnly() {
        let start = CGPoint(x: 100, y: 100)
        #expect(!RailPosition.isDrag(from: start, to: CGPoint(x: 100, y: 103)))
        #expect(!RailPosition.isDrag(from: start, to: CGPoint(x: 140, y: 101)))
        #expect(RailPosition.isDrag(from: start, to: CGPoint(x: 100, y: 96)))
        #expect(RailPosition.isDrag(from: start, to: CGPoint(x: 100, y: 104)))
    }

    @Test func isDefault() {
        #expect(RailPosition.isDefault(nil))
        #expect(RailPosition.isDefault(0.33))
        #expect(!RailPosition.isDefault(0.4))
    }

    @Test func preferencePersistsAndResets() {
        let name = "ar-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let p = AppPreferences(defaults: d)
        #expect(p.railTopFraction == nil)
        p.railTopFraction = 0.62
        #expect(AppPreferences(defaults: d).railTopFraction == 0.62)
        p.railTopFraction = nil
        #expect(AppPreferences(defaults: d).railTopFraction == nil)
    }
}
