import XCTest
@testable import BAB_Online

/// The card activation default per platform (owner 2026-12-02, Q1): a click plays at once on
/// the Mac; iOS keeps lift then confirm (the first tap lifts, a second tap plays).
final class ActivationPolicyDefaultTests: XCTestCase {
    func testThePlatformDefault() {
        #if os(macOS)
        XCTAssertEqual(HandNode.ActivationPolicy.platformDefault, .clickPlays)
        #else
        XCTAssertEqual(HandNode.ActivationPolicy.platformDefault, .liftThenConfirm, "iOS unchanged")
        #endif
    }
}
