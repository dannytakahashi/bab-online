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
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "\u{7f}", "the destructive choice is never Return: Cmd-Delete")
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

    /// Keyboard-only play (2026-12-04): Return never exits; Cmd-Delete (the HIG's key for a
    /// dialog's destructive button, owner 2026-12-04) answers `.confirm` through the button itself,
    /// as a click does; Cmd-D no longer does anything.
    func testCmdDeleteExitsAndReturnDoesNot() throws {
        let p = presenter()
        var answers: [LeaveAlertPresenter.Answer] = []
        XCTAssertTrue(p.present(message: "A bot takes your seat.") { answers.append($0) })
        settle()
        XCTAssertTrue(p.guardsKeys, "the held-press guard is up with the alert")
        let sheet = try XCTUnwrap(p.openAlert?.window)
        func key(_ chars: String, code: UInt16, _ mods: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                                           windowNumber: sheet.windowNumber, context: nil, characters: chars,
                                           charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code))
        }
        XCTAssertFalse(sheet.performKeyEquivalent(with: try key("\r", code: 36, [])), "Return is no one's")
        XCTAssertFalse(sheet.performKeyEquivalent(with: try key("\u{7f}", code: 51, [])), "a bare Delete is not the key")
        XCTAssertFalse(sheet.performKeyEquivalent(with: try key("d", code: 2, .command)), "Cmd-D is not the key any more")
        settle()
        XCTAssertTrue(p.isUp)
        XCTAssertTrue(sheet.performKeyEquivalent(with: try key("\u{7f}", code: 51, .command)),
                      "Cmd-Delete is the Exit button's")
        settle()
        XCTAssertEqual(answers, [.confirm])
        XCTAssertFalse(p.isUp)
        XCTAssertFalse(p.guardsKeys, "the guard goes with the alert")
    }

    /// Cmd-Delete is also Leave Game…'s key: the alert holds back an auto-repeat of a held
    /// Cmd-Delete and a second press within `armDelay` of opening, so one held or doubled press
    /// never opens and confirms it. A fresh press after that goes through; other keys always do.
    func testAHeldOrDoubledCmdDeleteNeverConfirms() throws {
        let at: TimeInterval = 1000
        func key(_ chars: String, code: UInt16, _ mods: NSEvent.ModifierFlags, after: TimeInterval,
                 repeats: Bool = false, type: NSEvent.EventType = .keyDown) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: mods, timestamp: at + after,
                                           windowNumber: 0, context: nil, characters: chars,
                                           charactersIgnoringModifiers: chars, isARepeat: repeats, keyCode: code))
        }
        let held = LeaveAlertPresenter.holdsBack
        XCTAssertTrue(held(try key("\u{7f}", code: 51, .command, after: 2, repeats: true), at), "an auto-repeat")
        XCTAssertTrue(held(try key("\u{7f}", code: 51, .command, after: 0.1), at), "a doubled press")
        XCTAssertTrue(held(try key("\u{7f}", code: 51, .command, after: -0.2), at), "the opening press itself")
        XCTAssertFalse(held(try key("\u{7f}", code: 51, .command, after: LeaveAlertPresenter.armDelay), at),
                       "a fresh press once armed")
        XCTAssertFalse(held(try key("\u{1b}", code: 53, [], after: 0), at), "Escape always keeps")
        XCTAssertFalse(held(try key("\u{7f}", code: 51, [], after: 0, repeats: true), at), "a bare Delete is not ours")
        XCTAssertFalse(held(try key("\u{7f}", code: 51, .command, after: 0, type: .keyUp), at), "a key-up goes on")

        // the guard follows the alert through close and discard too
        let p = presenter()
        XCTAssertTrue(p.present(message: "m") { _ in })
        XCTAssertTrue(p.guardsKeys)
        XCTAssertEqual(p.presentedAt, ProcessInfo.processInfo.systemUptime, accuracy: 5)
        p.discard()
        XCTAssertFalse(p.guardsKeys)
        XCTAssertTrue(p.present(message: "m") { _ in })
        settle()
        var closed = false
        p.close { closed = true }
        XCTAssertFalse(p.guardsKeys)
        settle()
        XCTAssertTrue(closed)
    }

    /// No window to present on: nothing opens, and the caller is told.
    func testNoWindowPresentsNothing() {
        let p = LeaveAlertPresenter(host: { nil })
        XCTAssertFalse(p.present(message: "m") { _ in XCTFail("no answer") })
        XCTAssertFalse(p.isUp)
    }
}
#endif
