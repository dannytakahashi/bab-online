#if os(macOS)
import XCTest
@testable import BAB_Online

/// Game > Show / Hide Game Log (Cmd-L) on the Mac (MacGameLogCommand; keyboard-only play,
/// 2026-12-04): "Show Game Log" shows the Log segment, never the chat, and "Hide" only once it does.
final class MacGameLogCommandTests: XCTestCase {
    func testTheLogShowsOnlyOnTheLogSegmentOfAnOpenInspector() {
        XCTAssertTrue(MacGameLogCommand.isShown(inspectorOpen: true, segment: .log))
        XCTAssertFalse(MacGameLogCommand.isShown(inspectorOpen: true, segment: .chat), "the chat is not the log")
        XCTAssertFalse(MacGameLogCommand.isShown(inspectorOpen: false, segment: .log))
        XCTAssertFalse(MacGameLogCommand.isShown(inspectorOpen: false, segment: .chat))
    }

    func testEachStateGoesToTheLogOrHidesIt() {
        XCTAssertEqual(MacGameLogCommand.step(inspectorOpen: false, segment: .chat), .showLog(openInspector: true),
                       "closed on Chat: open it on Log")
        XCTAssertEqual(MacGameLogCommand.step(inspectorOpen: false, segment: .log), .showLog(openInspector: true))
        XCTAssertEqual(MacGameLogCommand.step(inspectorOpen: true, segment: .chat), .showLog(openInspector: false),
                       "open on Chat: switch to Log, keep it open")
        XCTAssertEqual(MacGameLogCommand.step(inspectorOpen: true, segment: .log), .hideInspector)
    }
}
#endif
