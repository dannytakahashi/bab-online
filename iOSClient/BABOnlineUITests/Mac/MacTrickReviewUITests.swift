#if os(macOS)
import XCTest

/// The Mac's trick review (SpriteKit/GameSKScene+TrickReview+macOS.swift): hovering a won-trick
/// icon shows that trick's four cards in a popover, with who played each, the lead and the winner
/// marked; a seat sees only its own team's tricks, a pure spectator every pile, a watcher over the
/// shoulder the watched seat's team's; moving off closes it, as does a new trick won; it covers
/// neither my hand nor the cards in play, never takes the keys or a click; Game > Review Won
/// Tricks (Cmd-T) opens it by the keys, and each reviewable icon is a VoiceOver element.
///
/// The table: `trick-mid-lead3 -uiTrickReview YES` (UIFixture+TrickReview): ivy (me, seat 1) won
/// trick 1, jon trick 2, hal trick 3; my card is answered by kim's 2 of Clubs and the trick to me.
/// The probe "table.review" gives the icons' centres and the popover's frame in screen points
/// (XCUITest's), where the pointer is moved (`hover`).
final class MacTrickReviewUITests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require()
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiTrickReview", "YES", "-cardActivation", "clickPlays"] + extra)
        XCTAssertTrue(Fixture.readyElement(app, "trick-mid-lead3").waitForExistence(timeout: 20), "the table is up")
        _ = Fixture.settledState(app)
        let review = waitReview(app) { !icons($0).isEmpty }
        print("MacTrickReview: at launch \(review)")
        return app
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func field(_ probe: String, _ name: String) -> String {
        probe.split(separator: " ").first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) } ?? "<no \(name)>"
    }

    /// "icons=team.0:x,y;team.1:x,y;opp.0:x,y" -> ["team.0": (x, y), ...]
    private func icons(_ probe: String) -> [String: CGPoint] {
        var out: [String: CGPoint] = [:]
        for item in field(probe, "icons").split(separator: ";") {
            let kv = item.split(separator: ":")
            guard kv.count == 2 else { continue }
            let xy = kv[1].split(separator: ",").compactMap { Double($0) }
            if xy.count == 2 { out[String(kv[0])] = CGPoint(x: xy[0], y: xy[1]) }
        }
        return out
    }

    /// "x,y,w,h" -> a rect ("-": nil).
    private func rect(_ text: String) -> CGRect? {
        let v = text.split(separator: ",").compactMap { Double($0) }
        return v.count == 4 ? CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) : nil
    }

    @discardableResult
    private func waitReview(_ app: XCUIApplication, timeout: TimeInterval = 5, _ ok: (String) -> Bool) -> String {
        var value = Fixture.probe(app, "table.review")
        let deadline = Date().addingTimeInterval(timeout)
        while !ok(value) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            value = Fixture.probe(app, "table.review")
        }
        return value
    }

    /// Moves the pointer to a screen point (XCUITest's coordinates: the main screen's top left).
    private func hover(_ app: XCUIApplication, _ p: CGPoint) {
        let window = Fixture.mainWindow(app)
        let origin = window.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: p.x - window.frame.minX, dy: p.y - window.frame.minY)).hover()
    }

    private func hoverIcon(_ app: XCUIApplication, _ key: String) throws {
        let p = try XCTUnwrap(icons(Fixture.probe(app, "table.review"))[key], "icon \(key): \(Fixture.probe(app, "table.review"))")
        hover(app, p)
    }

    private func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// The open review: shown, on the table's keys, click-through, clear of my hand and the
    /// trick (by the probe and by the popover's own frame against the probe's).
    private func assertShown(_ app: XCUIApplication, _ key: String, number: Int, _ what: String) {
        let r = waitReview(app) { field($0, "open") == key && field($0, "shown") == "1" }
        XCTAssertEqual(field(r, "open"), key, "\(what): \(r)")
        XCTAssertEqual(field(r, "n"), String(number), "\(what): \(r)")
        XCTAssertEqual(field(r, "shown"), "1", "\(what): the popover shows: \(r)")
        XCTAssertEqual(field(r, "key"), "table", "\(what): the table keeps the keys: \(r)")
        XCTAssertEqual(field(r, "mouse"), "0", "\(what): clicks go through: \(r)")
        XCTAssertEqual(field(r, "clear"), "ok", "\(what): clear of my hand and the trick: \(r)")
        let card = any(app, "trickReview")
        XCTAssertTrue(card.waitForExistence(timeout: 5), "\(what): the popover's content")
        var keep: [CGRect] = field(r, "trick").split(separator: ";").compactMap { rect(String($0)) }
        if let hand = rect(field(r, "hand")) { keep.append(hand) }
        for k in keep {
            XCTAssertFalse(card.frame.insetBy(dx: 1, dy: 1).intersects(k), "\(what): the popover \(card.frame) over \(k)")
        }
    }

    private func label(_ app: XCUIApplication, _ id: String) -> String {
        let e = any(app, id)
        return e.waitForExistence(timeout: 5) ? e.label : "<no \(id)>"
    }

    private func cardLabels(_ app: XCUIApplication) -> [String] {
        (0..<4).map { label(app, "trickReview.card.\($0)") }
    }

    private func waitClosed(_ app: XCUIApplication, _ what: String) {
        let r = waitReview(app) { field($0, "open") == "-" && field($0, "shown") == "0" }
        XCTAssertEqual(field(r, "open"), "-", "\(what): \(r)")
        XCTAssertEqual(field(r, "shown"), "0", "\(what): \(r)")
        XCTAssertTrue(any(app, "trickReview").waitForNonExistence(timeout: 5), "\(what): the popover is gone")
    }

    // MARK: - A seat

    /// My team's icons show their tricks (names, play order, the lead and the winner); along the
    /// row the one popover moves on (never closed on the way); the opponents' icon shows nothing;
    /// moving off closes it.
    func testHoveringMyTeamsTrickShowsItsCardsAndTheOpponentsShowNothing() throws {
        let app = launch()
        let start = Fixture.probe(app, "table.review")
        XCTAssertEqual(field(start, "reviewable"), "team.0,team.1", start)
        XCTAssertEqual(Set(icons(start).keys), ["team.0", "team.1", "opp.0"], start)
        shot("trick-review-table")

        try hoverIcon(app, "team.0")
        assertShown(app, "team.0", number: 1, "my first trick")
        XCTAssertEqual(label(app, "trickReview.title"), "Trick 1, won by ivy")
        XCTAssertEqual(cardLabels(app), ["kim: 5 of Diamonds, led", "hal: 7 of Diamonds", "jon: 6 of Diamonds",
                                         "ivy: 9 of Diamonds, won the trick"])
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Team")).firstMatch.exists,
                       "player names, never team numbers")
        shot("trick-review-own-trick-1")

        // halfway to the next icon, then on it: the one popover, open all the way (no popover
        // opened on the way: `made` counts the NSPopovers opened)
        let first = Fixture.probe(app, "table.review")
        let ic = icons(first)
        let a = try XCTUnwrap(ic["team.0"]), b = try XCTUnwrap(ic["team.1"])
        hover(app, CGPoint(x: (a.x + b.x) / 2, y: a.y))
        let mid = Fixture.probe(app, "table.review")
        XCTAssertTrue(["team.0", "team.1"].contains(field(mid, "open")), "between two icons it stays open: \(mid)")
        XCTAssertEqual(field(mid, "shown"), "1", mid)
        hover(app, b)
        assertShown(app, "team.1", number: 3, "my team's second trick")
        let along = Fixture.probe(app, "table.review")
        if field(along, "edge") == field(first, "edge") {
            XCTAssertEqual(field(along, "made"), field(first, "made"), "the same popover along the row, never reopened: \(first) -> \(along)")
        }
        XCTAssertEqual(cardLabels(app), ["jon: 2 of Diamonds, led", "ivy: 4 of Diamonds", "kim: 10 of Diamonds",
                                         "hal: Jack of Diamonds, won the trick"])
        shot("trick-review-own-trick-3")

        // the opponents' trick: nothing for a seat
        try hoverIcon(app, "opp.0")
        waitClosed(app, "the opponents' icon as a seat")
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(field(Fixture.probe(app, "table.review"), "open"), "-", "still nothing on their icon")
        shot("trick-review-opponents-icon")

        // back on mine, then off onto the felt
        try hoverIcon(app, "team.0")
        assertShown(app, "team.0", number: 1, "back on my first trick")
        let window = Fixture.mainWindow(app)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).hover()
        waitClosed(app, "moving off the icons")
        app.terminate()
    }

    /// Open over my trick, I play a card by the keys; the trick is won and the history changes:
    /// the popover closes (the hand under the pointer stays played normally), and the new trick
    /// is reviewable at once.
    func testANewTrickWonClosesTheReview() throws {
        let app = launch()
        try hoverIcon(app, "team.1")
        assertShown(app, "team.1", number: 3, "open before the play")
        // the hand's keys: the first arrow reaches my first playable card, Return plays it
        app.typeKey(.rightArrow, modifierFlags: [])
        Thread.sleep(forTimeInterval: 0.4)
        app.typeKey(.return, modifierFlags: [])
        let sent = Fixture.probe(app, "fixture.sent")
        XCTAssertTrue(sent.contains("playCard:"), "my card went: \(sent)")
        let r = waitReview(app, timeout: 8) { field($0, "reviewable").contains("team.2") }
        XCTAssertTrue(field(r, "reviewable").contains("team.2"), "the trick I won: \(r)")
        waitClosed(app, "the history changed under the popover")
        shot("trick-review-closed-by-new-trick")
        try hoverIcon(app, "team.2")
        assertShown(app, "team.2", number: 4, "the new trick")
        XCTAssertEqual(label(app, "trickReview.title"), "Trick 4, won by ivy")
        XCTAssertEqual(label(app, "trickReview.card.0"), "hal: 4 of Clubs, led")
        XCTAssertEqual(label(app, "trickReview.card.3"), "kim: 2 of Clubs")
        shot("trick-review-new-trick")
        app.terminate()
    }

    // MARK: - Spectators

    func testAPureSpectatorSeesEveryPile() throws {
        let app = launch(["-uiAsSpectator", "YES"])
        let start = Fixture.probe(app, "table.review")
        XCTAssertEqual(field(start, "reviewable"), "team.0,opp.0,team.1", start)
        try hoverIcon(app, "opp.0")
        assertShown(app, "opp.0", number: 2, "jon's trick, to a spectator")
        XCTAssertEqual(label(app, "trickReview.title"), "Trick 2, won by jon")
        XCTAssertEqual(cardLabels(app), ["ivy: 5 of Spades, led", "kim: 6 of Spades", "hal: 3 of Spades",
                                         "jon: Ace of Spades, won the trick"])
        shot("trick-review-spectator-opponents")
        try hoverIcon(app, "team.0")
        assertShown(app, "team.0", number: 1, "ivy's trick, to a spectator")
        XCTAssertTrue(any(app, "history.review.opp.0").exists, "a spectator's VoiceOver element on every pile")
        app.terminate()
    }

    /// A watcher over ivy's shoulder looks as ivy would: her team's tricks only.
    func testAWatcherOverTheShoulderSeesTheWatchedSeatsTeam() throws {
        let app = launch(["-uiAsSpectator", "YES", "-uiShoulder", "1"])
        let r = waitReview(app) { field($0, "reviewable") == "team.0,team.1" }
        XCTAssertEqual(field(r, "reviewable"), "team.0,team.1", "ivy's team only: \(r)")
        try hoverIcon(app, "opp.0")
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(field(Fixture.probe(app, "table.review"), "open"), "-", "jon's trick stays face down")
        try hoverIcon(app, "team.1")
        assertShown(app, "team.1", number: 3, "hal's trick over ivy's shoulder")
        shot("trick-review-shoulder")
        app.terminate()
    }

    // MARK: - Keys and VoiceOver

    /// Game > Review Won Tricks (Cmd-T) opens the latest of my tricks; Left / Right step, Escape
    /// closes, Cmd-T again closes; the icons are VoiceOver elements with the trick's words.
    func testTheKeysAndTheVoiceOverElements() throws {
        let app = launch()
        let game = app.menuBars.menuBarItems["Game"]
        XCTAssertTrue(game.waitForExistence(timeout: 5))
        game.click()
        let item = app.menuBars.menuItems["Review Won Tricks"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Game > Review Won Tricks")
        XCTAssertTrue(item.isEnabled)
        shot("trick-review-menu")
        app.typeKey(.escape, modifierFlags: [])

        app.typeKey("t", modifierFlags: .command)
        var r = waitReview(app) { field($0, "src") == "keys" && field($0, "shown") == "1" }
        XCTAssertEqual(field(r, "open"), "team.1", "the latest of my tricks: \(r)")
        assertShown(app, "team.1", number: 3, "Cmd-T")
        app.typeKey(.leftArrow, modifierFlags: [])
        r = waitReview(app) { field($0, "n") == "1" }
        XCTAssertEqual(field(r, "open"), "team.0", "Left: the one before: \(r)")
        XCTAssertEqual(label(app, "trickReview.title"), "Trick 1, won by ivy")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "-", "the arrows moved the review, not my hand")
        shot("trick-review-keys")
        app.typeKey(.rightArrow, modifierFlags: [])
        r = waitReview(app) { field($0, "n") == "3" }
        XCTAssertEqual(field(r, "open"), "team.1", r)
        app.typeKey(.escape, modifierFlags: [])
        waitClosed(app, "Escape")
        app.typeKey("t", modifierFlags: .command)
        _ = waitReview(app) { field($0, "shown") == "1" }
        app.typeKey("t", modifierFlags: .command)
        waitClosed(app, "Cmd-T again")

        // a click outside it (the felt) closes it, as a native popover's
        app.typeKey("t", modifierFlags: .command)
        _ = waitReview(app) { field($0, "src") == "keys" && field($0, "shown") == "1" }
        Fixture.mainWindow(app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).click()
        waitClosed(app, "a click on the felt")
        XCTAssertEqual(Fixture.probe(app, "fixture.sent"), "-", "the click on the felt played nothing")

        // VoiceOver: one element per trick I may look at, none on the opponents'
        let first = any(app, "history.review.team.0")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "Trick 1, won by ivy")
        XCTAssertEqual(first.value as? String, "kim: 5 of Diamonds, hal: 7 of Diamonds, jon: 6 of Diamonds, ivy: 9 of Diamonds")
        XCTAssertEqual(any(app, "history.review.team.1").label, "Trick 3, won by hal")
        XCTAssertFalse(any(app, "history.review.opp.0").exists, "no element on the opponents' trick for a seat")
        app.terminate()
    }
}
#endif
