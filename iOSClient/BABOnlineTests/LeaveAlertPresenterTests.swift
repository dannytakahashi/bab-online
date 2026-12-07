#if os(iOS)
import XCTest
import UIKit
@testable import BAB_Online

/// The UIKit confirmation alert (LeaveAlertPresenter), generalised for the tournament lobby: the
/// in-game Leave's words are unchanged; any words, button identifiers, a message changed in place,
/// and a discard with no answer.
@MainActor
final class LeaveAlertPresenterTests: XCTestCase {
    /// The in-game "Exit game?" alert's words, exactly as before.
    func testTheInGameLeaveKeepsItsWords() {
        let w = LeaveAlertPresenter.Words.exitGame(message: "A bot takes your seat.")
        XCTAssertEqual(w.title, "Exit game?")
        XCTAssertEqual(LeaveAlertPresenter.title, "Exit game?")
        XCTAssertEqual(w.message, "A bot takes your seat.")
        XCTAssertEqual(w.confirm, "Exit Game")
        XCTAssertEqual(w.keep, "Cancel")
        XCTAssertNil(w.confirmIdentifier)
        XCTAssertNil(w.keepIdentifier)
    }

    /// No alert leaks into the next test, even from a test that failed halfway (a leftover alert
    /// would be the presenter's host there, or what `topAlert` reads).
    override func tearDown() {
        if let a = topAlert() { a.presentingViewController?.dismiss(animated: false) }
        settle(until: settledGone)
        super.tearDown()
    }

    private func presented(_ p: LeaveAlertPresenter) throws -> UIAlertController {
        try XCTUnwrap(topAlert(), "the alert is on top\n\(windowState())")
    }

    /// The window the presenter presents on: the key window, else the scene's first (as
    /// `LeaveAlertPresenter.topController`; a test host whose window is not key yet still counts).
    private func hostWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.first { $0.isKeyWindow } ?? windows.first
    }

    /// The alert on top of the host window, or nil (never a test failure: a predicate reads it).
    private func topAlert() -> UIAlertController? {
        var top = hostWindow()?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top as? UIAlertController
    }

    /// Runs the main run loop until `done` holds (UIKit's present / dismiss transitions), up to
    /// `timeout`. A fixed wait (0.6 s until 2026-12-02) failed these tests under a loaded Mac
    /// (load ~24: the transition had not finished), so each step waits on the state it needs.
    /// A timeout prints the windows' presentation chains, so a failure says what UIKit held.
    @discardableResult
    private func settle(until done: () -> Bool, timeout: TimeInterval = 10) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        if !done() { print("LeaveAlertPresenterTests: \(name) timed out after \(timeout) s\n\(windowState())") }
        return done()
    }

    /// Every window and its presentation chain (each controller's transition state).
    private func windowState() -> String {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var out = "windows: \(windows.count)"
        for w in windows {
            out += "\n  \(type(of: w)) key=\(w.isKeyWindow) hidden=\(w.isHidden)"
            var c = w.rootViewController
            while let v = c {
                out += "\n    \(v is UIAlertController ? "UIAlertController" : "\(type(of: v))".prefix(40))"
                    + " presenting=\(v.isBeingPresented) dismissing=\(v.isBeingDismissed)"
                c = v.presentedViewController
            }
        }
        return out
    }

    /// The alert is on top and its presentation has finished (so a dismiss is not dropped).
    private func settledUp() -> Bool {
        guard let a = topAlert() else { return false }
        return a.presentingViewController != nil && !a.isBeingPresented
    }

    /// No alert is left on top (each test ends so: its alert never leaks into the next).
    private func settledGone() -> Bool {
        topAlert() == nil
    }

    /// The tournament lobby's words and identifiers on the alert's own controller; a new message
    /// changes that controller's text (never a second alert); a discard closes it with no answer.
    func testAnyWordsThenAMessageInPlaceThenADiscard() throws {
        let p = LeaveAlertPresenter()
        var answers: [LeaveAlertPresenter.Answer] = []
        let words = LeaveAlertPresenter.Words(title: "End tournament?", message: "first", confirm: "End Tournament",
                                              keep: "Keep Tournament", confirmIdentifier: "tournament.confirm",
                                              keepIdentifier: "tournament.keep")
        guard p.present(words, answered: { answers.append($0) }) else {
            throw XCTSkip("the test host has no window to present on")
        }
        XCTAssertTrue(settle(until: settledUp), "the alert came up")
        XCTAssertTrue(p.isUp)
        let a = try presented(p)
        XCTAssertEqual(a.preferredStyle, .alert, "a centred alert, never a popover")
        XCTAssertEqual(a.title, "End tournament?")
        XCTAssertEqual(a.message, "first")
        XCTAssertEqual(a.actions.map(\.title), ["End Tournament", "Keep Tournament"])
        XCTAssertEqual(a.actions.map(\.style), [.destructive, .cancel])
        XCTAssertEqual(a.actions.map(\.accessibilityIdentifier), ["tournament.confirm", "tournament.keep"])
        // a second present while one is up does nothing
        XCTAssertFalse(p.present(words, answered: { answers.append($0) }))

        XCTAssertTrue(p.isPresented)
        XCTAssertEqual(p.confirmEnabled, true)
        // the destructive button waits in place (the lobby's End Tournament during a reconnect)
        p.setConfirmEnabled(false)
        XCTAssertEqual(a.actions.map(\.isEnabled), [false, true], "the keep button stays")
        XCTAssertTrue(try presented(p) === a)
        p.setConfirmEnabled(true)
        XCTAssertEqual(a.actions.map(\.isEnabled), [true, true])

        p.update(message: "second")
        XCTAssertEqual(p.message, "second")
        XCTAssertTrue(try presented(p) === a, "the same alert, its text changed in place")
        XCTAssertEqual(a.message, "second")

        p.discard()
        XCTAssertTrue(settle(until: { a.presentingViewController == nil }), "the discard dismissed it")
        XCTAssertFalse(p.isUp)
        XCTAssertNil(p.message)
        XCTAssertNil(a.presentingViewController, "gone")
        XCTAssertEqual(answers, [], "a discard answers nothing")
        p.update(message: "third")  // nothing open: nothing changes
        XCTAssertEqual(a.message, "second")
        p.setConfirmEnabled(false)  // nothing open: nothing changes
        XCTAssertNil(p.confirmEnabled)
        XCTAssertTrue(a.actions[0].isEnabled)
    }

    /// An alert something else dismissed (review of PR #437) reads as not presented the moment it
    /// is gone, and a discard frees the presenter for the next one: the tournament lobby's entry
    /// point never locks on a lost alert.
    func testAnAlertDismissedFromOutsideIsNotPresented() throws {
        let p = LeaveAlertPresenter()
        let words = LeaveAlertPresenter.Words(title: "Leave tournament?", message: "m", confirm: "Leave Tournament",
                                              keep: "Stay")
        guard p.present(words, answered: { _ in XCTFail("no answer for a lost alert") }) else {
            throw XCTSkip("the test host has no window to present on")
        }
        XCTAssertTrue(p.isPresented, "presented as soon as present returns")
        XCTAssertTrue(settle(until: settledUp), "the alert came up")
        try presented(p).presentingViewController?.dismiss(animated: false)
        XCTAssertTrue(settle(until: { !p.isPresented }), "dismissed from outside")
        XCTAssertFalse(p.isPresented)
        p.discard()
        XCTAssertFalse(p.isUp)
        XCTAssertTrue(settle(until: settledGone))
        XCTAssertTrue(p.present(words, answered: { _ in }), "the next alert opens")
        XCTAssertTrue(settle(until: settledUp), "the next alert came up")
        XCTAssertTrue(p.isPresented)
        p.discard()
        XCTAssertTrue(settle(until: settledGone))
    }

    /// The in-game form presents "Exit game?" with Exit Game / Cancel, as before.
    func testTheInGameFormPresentsAsBefore() throws {
        let p = LeaveAlertPresenter()
        guard p.present(message: "m", answered: { _ in }) else { throw XCTSkip("no window") }
        XCTAssertTrue(settle(until: settledUp), "the alert came up")
        let a = try presented(p)
        XCTAssertEqual(a.title, "Exit game?")
        XCTAssertEqual(a.actions.map(\.title), ["Exit Game", "Cancel"])
        XCTAssertEqual(a.actions.map(\.style), [.destructive, .cancel])
        var closed = false
        p.close { closed = true }
        settle(until: { closed })
        XCTAssertTrue(closed, "close reports UIKit's dismissal")
        XCTAssertFalse(p.isUp)
    }

    /// LeaveAlertFlow may close the alert before UIKit has finished presenting it (a fast reopen):
    /// UIKit queues that dismissal behind the presentation, so `done` still runs and nothing is
    /// left on screen (no wait in the presenter needed; measured on iOS 27.2, 2026-12-07).
    func testACloseWhileItComesUpStillReportsTheDismissal() throws {
        let p = LeaveAlertPresenter()
        guard p.present(message: "m", answered: { _ in }) else { throw XCTSkip("no window") }
        var closed = false
        p.close { closed = true }  // no settle: the presentation is still running
        XCTAssertTrue(settle(until: { closed }), "close reports UIKit's dismissal")
        XCTAssertFalse(p.isUp)
        XCTAssertTrue(settle(until: settledGone), "nothing left on screen")
    }

    /// The same for a discard (the table or the lobby went away just after the alert was asked).
    func testADiscardWhileItComesUpLeavesNothingUp() throws {
        let p = LeaveAlertPresenter()
        guard p.present(message: "m", answered: { _ in XCTFail("a discard answers nothing") }) else {
            throw XCTSkip("no window")
        }
        p.discard()  // no settle: the presentation is still running
        XCTAssertFalse(p.isUp)
        XCTAssertTrue(settle(until: settledGone), "nothing left on screen")
        XCTAssertTrue(p.present(message: "m", answered: { _ in }), "the next alert opens")
        XCTAssertTrue(settle(until: settledUp), "the next alert came up")
        p.discard()
        XCTAssertTrue(settle(until: settledGone))
    }
}
#endif
