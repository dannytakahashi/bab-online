import XCTest
@testable import BAB_Online

/// Where a screen's top controls go at regular width (`TopBand`). The screens: HeaderRulesUITests.
@MainActor
final class TopBandTests: XCTestCase {
    func testTheOpenDuoUsesTheStripBesideTheClock() {
        XCTAssertEqual(TopBand.of(height: 82, clock: 144, wide: true, device: .phone), TopBand(mode: .strip, height: 82, clock: 144))
    }

    func testTheIPadsStatusBarSpansTheWidth() {
        // a windowed iPad app may report a corner: still a row of its own
        for clock in [nil, 0, 60] as [CGFloat?] {
            XCTAssertEqual(TopBand.of(height: 32, clock: clock, wide: true, device: .pad).mode, .row)
        }
    }

    func testEverythingElseKeepsItsHeader() {
        XCTAssertEqual(TopBand.of(height: 82, clock: 144, wide: false, device: .phone).mode, .header, "compact, or a bar beside it")
        XCTAssertEqual(TopBand.of(height: 32, clock: 0, wide: false, device: .pad).mode, .header, "the iPad's own column")
        XCTAssertEqual(TopBand.of(height: 82, clock: nil, wide: true, device: .phone).mode, .header, "before iOS 26")
        XCTAssertEqual(TopBand.of(height: 0, clock: 144, wide: true, device: .phone).mode, .header, "a large phone in landscape: no strip")
        XCTAssertEqual(TopBand.of(height: 50, clock: 144, wide: true, device: .phone).mode, .header, "a strip too low for a pill")
        XCTAssertEqual(TopBand.of(height: 82, clock: 144, wide: true, device: .mac).mode, .header)
    }
}
