#if os(macOS)
import XCTest
import AppKit
@testable import BAB_Online

/// The macOS LeaveAlertPresenter (an NSAlert sheet, plan §2.13) on a hidden window of the test's
/// own (TestWindow: off every screen, never key): a button answers once for its own alert; a
/// close (LeaveAlertFlow's reopen), a reopen, a discard and a sheet ended with `.abort` never
/// answer. The Cmd-W / Cmd-Q flow (SeatedLeave) relies on exactly this.
@MainActor
final class LeaveAlertPresenterMacTests: XCTestCase {
    private var window: TestWindow!

    override func setUp() async throws {
        window = TestWindow(size: CGSize(width: 800, height: 600))
        window.show()
    }

    override func tearDown() async throws {
        window.hide()
        window = nil
    }

    private func presenter() -> LeaveAlertPresenter {
        let host = window.window
        return LeaveAlertPresenter(host: { host })
    }

    private func settle(_ seconds: TimeInterval = 0.3) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// The sheet's button: ends the sheet as a click on it does.
    private func click(_ p: LeaveAlertPresenter, _ index: Int) throws {
        let alert = try XCTUnwrap(p.openAlert, "an alert is open")
        let sheet = alert.window
        let parent = try XCTUnwrap(sheet.sheetParent, "the alert is a sheet on the window")
        parent.endSheet(sheet, returnCode: index == 0 ? .alertFirstButtonReturn : .alertSecondButtonReturn)
    }

    /// The in-game words on a sheet of the given window; Exit answers `.confirm` once, Cancel `.keep`.
    func testTheButtonsAnswerOnceForTheirAlert() throws {
        let p = presenter()
        var answers: [LeaveAlertPresenter.Answer] = []
        XCTAssertTrue(p.present(message: "A bot takes your seat.") { answers.append($0) })
        settle()
        XCTAssertTrue(p.isUp)
        XCTAssertTrue(p.isPresented)
        let alert = try XCTUnwrap(p.openAlert)
        XCTAssertEqual(alert.messageText, "Exit game?")
        XCTAssertEqual(alert.informativeText, "A bot takes your seat.")
        XCTAssertEqual(alert.buttons.map(\.title), ["Exit Game", "Cancel"])
        XCTAssertTrue(alert.buttons[0].hasDestructiveAction)
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "d", "the destructive choice is never Return: Cmd-D")
        XCTAssertEqual(alert.buttons[0].keyEquivalentModifierMask, .command)
        XCTAssertEqual(alert.buttons[1].keyEquivalent, "\u{1b}", "Escape keeps")
        XCTAssertIdentical(alert.window.sheetParent, window.window)
        XCTAssertFalse(p.present(message: "again") { answers.append($0) }, "one at a time")
        try click(p, 1)
        settle()
        XCTAssertEqual(answers, [.keep])
        XCTAssertFalse(p.isUp)

        XCTAssertTrue(p.present(message: "A bot takes your seat.") { answers.append($0) })
        settle()
        try click(p, 0)
        settle()
        XCTAssertEqual(answers, [.keep, .confirm])
    }

    /// LeaveAlertFlow's close and reopen: the closed alert never answers, `done` runs once the
    /// sheet is gone, and the reopened alert answers for itself only.
    func testCloseAndReopenNeverAnswerTheClosedAlert() throws {
        let p = presenter()
        var first: [LeaveAlertPresenter.Answer] = []
        var second: [LeaveAlertPresenter.Answer] = []
        XCTAssertTrue(p.present(message: "hedged") { first.append($0) })
        settle()
        let closed = try XCTUnwrap(p.openAlert)
        var done = 0
        p.close {
            done += 1
            XCTAssertNil(closed.window.sheetParent, "done runs once the sheet is gone")
            XCTAssertTrue(p.present(message: "settled") { second.append($0) }, "the reopen goes on the window")
        }
        XCTAssertFalse(p.isUp, "a closing alert is no longer up")
        settle()
        XCTAssertEqual(done, 1)
        XCTAssertTrue(p.isUp)
        XCTAssertEqual(p.message, "settled")
        XCTAssertFalse(p.openAlert === closed)
        try click(p, 0)
        settle()
        XCTAssertEqual(first, [], "the closed alert never answers")
        XCTAssertEqual(second, [.confirm])
    }

    /// A sheet ended some other way (`.abort`: the window closing, AppKit) answers nothing.
    func testAnAbortIsIgnored() throws {
        let p = presenter()
        var answers: [LeaveAlertPresenter.Answer] = []
        XCTAssertTrue(p.present(message: "m") { answers.append($0) })
        settle()
        let alert = try XCTUnwrap(p.openAlert)
        window.window.endSheet(alert.window, returnCode: .abort)
        settle()
        XCTAssertEqual(answers, [], "an aborted sheet is no answer (Cancel would keep the window, Exit would leave)")
        XCTAssertFalse(p.isUp)
        // the next Leave opens again
        XCTAssertTrue(p.present(message: "m") { answers.append($0) })
        settle()
        try click(p, 1)
        settle()
        XCTAssertEqual(answers, [.keep])
    }

    /// The table went away: the alert is dropped with no answer.
    func testADiscardAnswersNothing() throws {
        let p = presenter()
        var answers: [LeaveAlertPresenter.Answer] = []
        XCTAssertTrue(p.present(message: "m") { answers.append($0) })
        settle()
        let alert = try XCTUnwrap(p.openAlert)
        p.discard()
        settle()
        XCTAssertNil(alert.window.sheetParent)
        XCTAssertEqual(answers, [])
        XCTAssertFalse(p.isUp)
    }

    /// Keyboard-only play (2026-12-04): Return never exits; Cmd-D (the destructive button's key)
    /// answers `.confirm` through the button itself, as a click does.
    func testCmdDExitsAndReturnDoesNot() throws {
        let p = presenter()
        var answers: [LeaveAlertPresenter.Answer] = []
        XCTAssertTrue(p.present(message: "A bot takes your seat.") { answers.append($0) })
        settle()
        let sheet = try XCTUnwrap(p.openAlert?.window)
        func key(_ chars: String, code: UInt16, _ mods: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                                           windowNumber: sheet.windowNumber, context: nil, characters: chars,
                                           charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code))
        }
        XCTAssertFalse(sheet.performKeyEquivalent(with: try key("\r", code: 36, [])), "Return is no one's")
        XCTAssertFalse(sheet.performKeyEquivalent(with: try key("d", code: 2, [])), "a bare D is not the key")
        settle()
        XCTAssertTrue(p.isUp)
        XCTAssertTrue(sheet.performKeyEquivalent(with: try key("d", code: 2, .command)), "Cmd-D is the Exit button's")
        settle()
        XCTAssertEqual(answers, [.confirm])
        XCTAssertFalse(p.isUp)
    }

    /// No window to present on: nothing opens, and the caller is told.
    func testNoWindowPresentsNothing() {
        let p = LeaveAlertPresenter(host: { nil })
        XCTAssertFalse(p.present(message: "m") { _ in XCTFail("no answer") })
        XCTAssertFalse(p.isUp)
    }
}
#endif
