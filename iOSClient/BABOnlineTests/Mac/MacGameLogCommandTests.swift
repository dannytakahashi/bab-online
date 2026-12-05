#if os(macOS)
import XCTest
@testable import BAB_Online

/// Game > Show / Hide Game Log (Cmd-L) on the Mac (MacGameLogCommand; keyboard-only play,
/// 2026-12-04): with the inspector one stream, the log shows exactly while it is open.
final class MacGameLogCommandTests: XCTestCase {
    func testTheLogShowsWhileTheInspectorIsOpen() {
        XCTAssertTrue(MacGameLogCommand.isShown(inspectorOpen: true))
        XCTAssertFalse(MacGameLogCommand.isShown(inspectorOpen: false))
    }

    func testTheItemOpensOrClosesTheInspector() {
        XCTAssertEqual(MacGameLogCommand.step(inspectorOpen: false), .showLog)
        XCTAssertEqual(MacGameLogCommand.step(inspectorOpen: true), .hideInspector)
    }
}
#endif
