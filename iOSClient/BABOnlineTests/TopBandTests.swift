import XCTest
@testable import BAB_Online

/// Where a screen's top controls go (`TopBand`). The screens: HeaderRulesUITests.
@MainActor
final class TopBandTests: XCTestCase {
    func testTheOpenDuoUsesTheStripBesideTheClock() {
        XCTAssertEqual(TopBand.of(height: 82, clock: 144, pills: true, wide: true, device: .phone), TopBand(mode: .strip, height: 82, clock: 144))
    }

    func testTheIPadsStatusBarSpansTheWidth() {
        // a windowed iPad app may report a corner: still a row of its own
        for clock in [nil, 0, 60] as [CGFloat?] {
            XCTAssertEqual(TopBand.of(height: 32, clock: clock, pills: true, wide: true, device: .pad), TopBand(mode: .row, height: 32))
        }
    }

    func testIPhonesHaveARowOverOneColumn() {
        // whatever corner and inset a phone reports: only the open Duo's strip is beside a clock
        for (height, clock) in [(62, nil), (47, 0), (62, 120), (82, 144)] as [(CGFloat, CGFloat?)] {
            XCTAssertEqual(TopBand.of(height: height, clock: clock, pills: true, wide: false, device: .phone),
                           TopBand(mode: .row, height: height, stacked: true))
        }
        // a large phone in landscape: its chat beside the list, no strip
        XCTAssertEqual(TopBand.of(height: 0, clock: 144, pills: true, wide: true, device: .phone), TopBand(mode: .row))
        XCTAssertEqual(TopBand.of(height: 50, clock: 144, pills: true, wide: true, device: .phone).mode, .row, "a strip too low for a pill")
        // a narrow iPad window
        XCTAssertEqual(TopBand.of(height: 32, clock: 0, pills: true, wide: false, device: .pad), TopBand(mode: .row, height: 32, stacked: true))
    }

    func testAColumnOfControlsNeedsNoPills() {
        XCTAssertEqual(TopBand.of(height: 82, clock: 144, pills: false, wide: false, device: .phone), TopBand(), "the closed Duo's bar")
        XCTAssertEqual(TopBand.of(height: 32, clock: 0, pills: false, wide: true, device: .pad), TopBand(), "the iPad's own column")
        XCTAssertEqual(TopBand.of(height: 82, clock: 144, pills: true, wide: true, device: .mac), TopBand())
    }
}
