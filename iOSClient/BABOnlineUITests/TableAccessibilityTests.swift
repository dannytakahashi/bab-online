import XCTest

/// VoiceOver at the table (1.2.0 (3) polish): the scene's drawing nodes (pip
/// dots, the pips' box and bore outline, the trick piles' slots, icons and
/// borders) are not in the accessibility tree at all, no element reads as a
/// raw node name (cards read "Queen of Clubs", seats their name, bubbles their
/// words), the SwiftUI pips
/// elements speak the counts, and the score bar's bid icon is part of a "Bid
/// 2/4" element instead of its own "Target With Concentric Rings" element.
///
/// Note: on iOS 27 the XCUITest tree also lists the children of a combined
/// element and images marked accessibilityHidden (e.g. the Leave button's
/// symbol under "Leave game", the lobby's "trophy.fill"); VoiceOver does not
/// visit them. So these checks look at structure: which element an icon sits in.
final class TableAccessibilityTests: XCTestCase {
    override func setUpWithError() throws {
        try MacUIGuard.require(.table)
    }

    override func setUp() {
        continueAfterFailure = true
    }

    /// Every element's (identifier, label) in the app's tree.
    private func elements(_ app: XCUIApplication) -> [(id: String, label: String)] {
        app.descendants(matching: .any).allElementsBoundByIndex.map { ($0.identifier, $0.label) }
    }

    /// A SpriteKit drawing node's name that must not reach the accessibility tree.
    static func isDrawingNode(_ s: String) -> Bool {
        let patterns = [#"^pip\.\d+$"#, #"^pips$"#, #"^pips\.(box|bore)$"#, #"^history\.(team|opp)\.slot\.\d+$"#,
                        #"^history\.(team|opp)\.border$"#, #"^history\.(team|opp)\.\d+$"#, #"^history$"#]
        return patterns.contains { s.range(of: $0, options: .regularExpression) != nil }
    }

    /// The fixture's own probes: their label is their identifier.
    static let probes: Set<String> = ["ui.pose", "ui.keyboard", "table.layoutCheck", "table.state", "table.extras", "table.badges", "table.shoulderBadge", "table.zoom", "table.seatRow", "table.deal", "table.bidClock", "table.assist", "table.assistAsk", "table.tutorial", "table.logFaults", "table.shoulder", "table.voice", "table.spectatorsSpeaking", "table.seats", "fixture.sent", "mainRoom.gate"]
    /// The scene's layer names (one word, so the dotted rule below misses them).
    static let layerNames: Set<String> = ["background", "opponents", "bids", "transient", "trick", "hand", "history", "pips"]

    /// A label that is a raw node name, any node: SpriteKit reads a node without an accessibility
    /// label by its name ("hand.card.Q_clubs", "trick.4.6_clubs", "seat.left", "avatar.image",
    /// "glow.turn", "chat.2", "effect.bore"), and the layers by theirs. A spoken label has words.
    static func isRawNodeLabel(id: String, label: String) -> Bool {
        if probes.contains(label) && label == id { return false }
        if layerNames.contains(label) || isDrawingNode(label) { return true }
        return label.range(of: #"^[A-Za-z][A-Za-z0-9]*([._][A-Za-z0-9]+)+$"#, options: .regularExpression) != nil
    }

    private func check(_ app: XCUIApplication, _ tag: String) {
        let all = elements(app)
        let dump = all.map { "\($0.id) | \($0.label)" }.joined(separator: "\n")
        let a = XCTAttachment(string: dump)
        a.name = "a11y-\(tag)"
        a.lifetime = .keepAlways
        add(a)
        let raw = all.filter { Self.isDrawingNode($0.id) || Self.isRawNodeLabel(id: $0.id, label: $0.label) }
        XCTAssertEqual(raw.count, 0, "\(tag): raw node elements \(raw.prefix(12).map { $0.id.isEmpty ? $0.label : $0.id })")
        // "pips.mine" / "pips.<n>" are only the SwiftUI elements, each speaking a count
        // (the scene's own "pips.mine" node made the identifier ambiguous)
        for e in all where e.id == "pips.mine" || e.label == "pips.mine" || e.id.range(of: #"^pips\.\d$"#, options: .regularExpression) != nil {
            XCTAssertTrue(e.label.contains("trick") || e.label.contains("bore"), "\(tag): \(e.id) reads \"\(e.label)\"")
        }
        // the bid icon: every "target" image sits inside a "Bid ..." element (VoiceOver reads that one)
        let bids = app.otherElements.matching(Fixture.predicate("label BEGINSWITH 'Bid '"))
        let inBids = bids.allElementsBoundByIndex.reduce(0) { $0 + $1.images.matching(identifier: "target").count }
        XCTAssertEqual(app.images.matching(identifier: "target").count, inBids, "\(tag): a bid icon outside its Bid element")
        // the Exit icon sits inside the one "Exit game" button (seat and spectator alike)
        let leave = app.buttons["leave"]
        XCTAssertEqual(leave.label, "Exit game", "\(tag)")
        XCTAssertEqual(app.images.matching(identifier: "rectangle.portrait.and.arrow.right").count,
                       leave.images.matching(identifier: "rectangle.portrait.and.arrow.right").count, "\(tag): the Leave icon outside its button")
    }

    func testSeatedTableHasNoRawNodeElements() {
        let app = Fixture.launch("trick-mid-lead3")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        check(app, "trick-mid-lead3")
        // the seats' pips labels (every seat bid 1+), singular for one trick
        XCTAssertTrue(app.otherElements["pips.mine"].label.hasPrefix("Your tricks: "))
        XCTAssertEqual(app.otherElements["pips.2"].label, "kim: 0 of 1 trick")
        XCTAssertEqual(app.otherElements["pips.3"].label, "hal: 0 of 4 tricks")
        // the bid totals read "Bid ..."
        XCTAssertEqual(app.otherElements.matching(Fixture.predicate("label BEGINSWITH 'Bid '")).count, 2)
        XCTAssertTrue(app.otherElements["Bid 2/4"].exists)
        XCTAssertEqual(app.buttons["leave"].label, "Exit game")
        // the scene's cards and seats read as what they are
        let labels = Set(elements(app).map(\.label))
        for spoken in ["Queen of Clubs", "High Joker", "6 of Clubs", "4 of Clubs", "kim", "jon", "hal"] {
            XCTAssertTrue(labels.contains(spoken), "no \"\(spoken)\" element")
        }
        app.terminate()
    }

    /// The chat bubbles and the effects read their words, not "chat.2" / "effect.bore".
    func testChatAndEffectsHaveNoRawNodeElements() {
        let app = Fixture.launch("trick-mid-lead3", extra: ["-uiChat", "lou|go go;2|nice one partner", "-uiEffect", "all"])
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        let bubble = app.descendants(matching: .any)["nice one partner"]
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), "the seat's chat bubble")
        check(app, "trick-mid-lead3-chat-effects")
        let labels = Set(elements(app).map(\.label))
        for spoken in ["lou: go go", "Rainbow", "Triple bore", "Over trump"] {
            XCTAssertTrue(labels.contains(spoken), "no \"\(spoken)\" element")
        }
        app.terminate()
    }

    func testSpectatorTableHasNoRawNodeElements() {
        let app = Fixture.launch("spectator-mid-hand")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        check(app, "spectator-mid-hand")
        XCTAssertEqual(app.buttons["leave"].label, "Exit game")
        XCTAssertEqual(app.otherElements["pips.1"].label, "ivy: 0 of 2 tricks")
        // the score bar names both teams (seats 1/3, 2/4; no longer the initials "i & h")
        XCTAssertEqual(app.staticTexts["scoreBar.teamNames"].label, "ivy and hal")
        XCTAssertEqual(app.staticTexts["scoreBar.oppNames"].label, "kim and jon")
        app.terminate()
    }

    /// A team's bore level sits by its own score (owner 2026-11-17: never "T1: B | T2: 2B"):
    /// bidding-mid, seat 4 (ned, partner max) whose team bid B, so the left side's level,
    /// read with that side's names; the other team has none.
    func testABoreLevelSitsByItsTeamsScore() {
        let app = Fixture.launch("bidding-mid")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        let mult = app.staticTexts["scoreBar.teamMult"]
        XCTAssertTrue(mult.waitForExistence(timeout: 5), "my team's bore level")
        XCTAssertEqual(mult.label, "ned and max, bore B")
        XCTAssertFalse(app.staticTexts["scoreBar.oppMult"].exists, "the other team has not bored")
        let names = app.staticTexts["scoreBar.teamNames"].frame, opp = app.staticTexts["scoreBar.oppNames"].frame
        XCTAssertLessThan(mult.frame.maxX, opp.minX, "on my (left) side: \(mult.frame) \(opp)")
        XCTAssertGreaterThan(mult.frame.minY, names.maxY - 1, "under the names, by the score: \(mult.frame) \(names)")
        // after the score, never on it (an overlay drew the "B" over the "0")
        let score = app.staticTexts["scoreBar.teamScore"].frame
        XCTAssertGreaterThanOrEqual(mult.frame.minX, score.maxX, "after my score: \(mult.frame) \(score)")
        XCTAssertLessThanOrEqual(abs(score.midX - names.midX), 1, "my score stays centred under the names: \(score) \(names)")
        let teamNumbers = app.descendants(matching: .any).matching(Fixture.predicate("label CONTAINS 'T1:' OR label CONTAINS 'T2:'"))
        XCTAssertEqual(teamNumbers.count, 0, "the old centre line")
        app.terminate()
    }

    /// Every button that exits the game: the corner / vertical-bar Leave ("leave") and any Exit / Leave.
    private func exitButtons(_ app: XCUIApplication) -> [String] {
        let q = app.buttons.matching(Fixture.predicate("identifier == 'leave' OR label CONTAINS[c] 'exit' OR label CONTAINS[c] 'leave'"))
        return q.allElementsBoundByIndex.map { "\($0.identifier) | \($0.label)" }
    }

    /// Spectating mid-hand: one Exit (the corner / bar one, where a player's Leave is);
    /// the bottom pill only says "Spectating" (it had a second Exit).
    func testSpectatorHasExactlyOneExit() {
        let app = Fixture.launch("spectator-mid-hand")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        let exits = exitButtons(app)
        XCTAssertEqual(exits.count, 1, "exit controls: \(exits)")
        XCTAssertEqual(app.buttons["leave"].label, "Exit game")
        XCTAssertTrue(app.staticTexts["Spectating"].exists, "the spectating indicator")
        app.terminate()
    }

    /// A lazy watcher keeps the seat's own Exit (confirmed); the pill under the hand has the line
    /// and its "Take back control" button (TakeBackUITests), never a "type /active" hint.
    func testLazyWatcherKeepsLeaveAndTheTakeBackButton() {
        let app = Fixture.launch("lazy-at-seat")
        XCTAssertTrue(app.buttons["leave"].waitForExistence(timeout: 20))
        _ = Fixture.settledState(app)
        let exits = exitButtons(app)
        XCTAssertEqual(exits.count, 1, "exit controls: \(exits)")
        XCTAssertEqual(app.buttons["leave"].label, "Exit game")  // one word since #235
        XCTAssertTrue(app.staticTexts["A bot is playing for you."].exists, "the lazy pill")
        XCTAssertEqual(app.buttons["takeBack"].label, "Take back control")
        app.terminate()
    }
}
